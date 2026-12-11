-- 과제6 Plan-Do-See 다이어리 (오늘도 하노리). 모든 표는 pds_ 로 시작.
-- Supabase에 실제로 적용한 마이그레이션과 같은 내용입니다. (설명: contracts/pds-schema-v2.json)
create table public.pds_plans (
  id uuid primary key default gen_random_uuid(),
  title text not null check (char_length(title) between 1 and 60),
  start_date date not null,
  end_date date not null,
  priority text not null default '보통' check (priority in ('높음','보통','낮음')),
  success_criteria text not null check (char_length(success_criteria) between 1 and 200),
  estimated_minutes integer not null check (estimated_minutes >= 0),
  carried_review_id uuid,
  carried_improvement text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (end_date >= start_date)
);

create table public.pds_plan_revisions (
  id uuid primary key default gen_random_uuid(),
  plan_id uuid not null references public.pds_plans(id) on delete cascade,
  revision_no integer not null,
  title text not null,
  start_date date not null,
  end_date date not null,
  priority text not null,
  success_criteria text not null,
  estimated_minutes integer not null,
  revised_at timestamptz not null default now(),
  unique (plan_id, revision_no)
);

create table public.pds_tasks (
  id uuid primary key default gen_random_uuid(),
  plan_id uuid not null references public.pds_plans(id) on delete cascade,
  title text not null check (char_length(title) between 1 and 60),
  due_date date not null,
  priority text not null default '보통' check (priority in ('높음','보통','낮음')),
  tag text not null default '' check (char_length(tag) <= 20),
  estimated_minutes integer not null check (estimated_minutes >= 0),
  deleted_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.pds_runs (
  id uuid primary key default gen_random_uuid(),
  task_id uuid not null references public.pds_tasks(id) on delete cascade,
  started_at timestamptz not null,
  ended_at timestamptz not null,
  actual_minutes integer generated always as ((extract(epoch from (ended_at - started_at)) / 60)::integer) stored,
  blocked_reason text not null default '' check (char_length(blocked_reason) <= 200),
  memo text not null default '' check (char_length(memo) <= 100),
  created_at timestamptz not null default now(),
  check (ended_at >= started_at),
  check (ended_at - started_at <= interval '24 hours')
);

create table public.pds_completions (
  id uuid primary key default gen_random_uuid(),
  task_id uuid not null unique references public.pds_tasks(id) on delete cascade,
  idempotency_key text not null unique,
  completed_at timestamptz not null default now()
);

create table public.pds_reviews (
  id uuid primary key default gen_random_uuid(),
  plan_id uuid not null references public.pds_plans(id) on delete cascade,
  period_label text not null default '전체',
  improvement text not null check (char_length(improvement) between 1 and 300),
  created_at timestamptz not null default now()
);

alter table public.pds_plans add constraint pds_plans_carried_review_fk
  foreign key (carried_review_id) references public.pds_reviews(id) on delete set null;

create table public.pds_daily_notes (
  day date primary key,
  note text not null default '' check (char_length(note) <= 200),
  updated_at timestamptz not null default now()
);

create table public.pds_goal_checks (
  day date not null,
  goal_index integer not null check (goal_index between 0 and 2),
  checked boolean not null default false,
  primary key (day, goal_index)
);

create table public.pds_settings (
  key text primary key check (key in ('pet','goals')),
  value jsonb not null,
  updated_at timestamptz not null default now()
);

create index on public.pds_tasks (plan_id);
create index on public.pds_runs (task_id);
create index on public.pds_plan_revisions (plan_id);
create index on public.pds_reviews (plan_id);

-- 계획을 고치면 고치기 전 값을 이력 표에 자동 보관
create or replace function public.pds_keep_plan_revision() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if (old.title, old.start_date, old.end_date, old.priority, old.success_criteria, old.estimated_minutes)
     is distinct from
     (new.title, new.start_date, new.end_date, new.priority, new.success_criteria, new.estimated_minutes) then
    insert into public.pds_plan_revisions(plan_id, revision_no, title, start_date, end_date, priority, success_criteria, estimated_minutes)
    values (old.id,
            coalesce((select max(revision_no) from public.pds_plan_revisions where plan_id = old.id), 0) + 1,
            old.title, old.start_date, old.end_date, old.priority, old.success_criteria, old.estimated_minutes);
  end if;
  new.id := old.id;
  new.created_at := old.created_at;
  new.updated_at := now();
  return new;
end $$;
create trigger pds_plans_keep_revision before update on public.pds_plans
  for each row execute function public.pds_keep_plan_revision();

create or replace function public.pds_touch() returns trigger language plpgsql set search_path = public as $$
begin new.updated_at := now(); new.id := old.id; new.created_at := old.created_at; return new; end $$;
create trigger pds_tasks_touch before update on public.pds_tasks for each row execute function public.pds_touch();

-- 완료: 같은 할 일은 한 번만 (task_id unique + idempotency_key unique)
create or replace function public.pds_complete_task(p_task_id uuid, p_key text) returns boolean
language plpgsql security definer set search_path = public as $$
declare inserted integer;
begin
  if not exists (select 1 from public.pds_tasks where id = p_task_id and deleted_at is null) then
    raise exception 'task not found';
  end if;
  insert into public.pds_completions(task_id, idempotency_key) values (p_task_id, p_key)
  on conflict do nothing;
  get diagnostics inserted = row_count;
  return inserted = 1;
end $$;

create or replace function public.pds_reopen_task(p_task_id uuid) returns boolean
language plpgsql security definer set search_path = public as $$
declare removed integer;
begin
  delete from public.pds_completions where task_id = p_task_id;
  get diagnostics removed = row_count;
  return removed > 0;
end $$;

-- 로그인이 없는 과제6: 누구나 읽고 쓸 수 있음(과제7에서 잠금). 실제 삭제는 막고 '지움 표시'만 허용.
alter table public.pds_plans enable row level security;
alter table public.pds_plan_revisions enable row level security;
alter table public.pds_tasks enable row level security;
alter table public.pds_runs enable row level security;
alter table public.pds_completions enable row level security;
alter table public.pds_reviews enable row level security;
alter table public.pds_daily_notes enable row level security;
alter table public.pds_goal_checks enable row level security;
alter table public.pds_settings enable row level security;

create policy pds_plans_read on public.pds_plans for select to anon, authenticated using (true);
create policy pds_plans_insert on public.pds_plans for insert to anon, authenticated with check (true);
create policy pds_plans_update on public.pds_plans for update to anon, authenticated using (true) with check (true);
create policy pds_rev_read on public.pds_plan_revisions for select to anon, authenticated using (true);
create policy pds_tasks_read on public.pds_tasks for select to anon, authenticated using (true);
create policy pds_tasks_insert on public.pds_tasks for insert to anon, authenticated with check (true);
create policy pds_tasks_update on public.pds_tasks for update to anon, authenticated using (true) with check (true);
create policy pds_runs_read on public.pds_runs for select to anon, authenticated using (true);
create policy pds_runs_insert on public.pds_runs for insert to anon, authenticated with check (true);
create policy pds_comp_read on public.pds_completions for select to anon, authenticated using (true);
create policy pds_reviews_read on public.pds_reviews for select to anon, authenticated using (true);
create policy pds_reviews_insert on public.pds_reviews for insert to anon, authenticated with check (true);
create policy pds_notes_all on public.pds_daily_notes for all to anon, authenticated using (true) with check (true);
create policy pds_goals_all on public.pds_goal_checks for all to anon, authenticated using (true) with check (true);
create policy pds_settings_all on public.pds_settings for all to anon, authenticated using (true) with check (true);

revoke delete on public.pds_plans, public.pds_plan_revisions, public.pds_tasks, public.pds_runs, public.pds_completions, public.pds_reviews from anon, authenticated;
revoke insert, update on public.pds_plan_revisions, public.pds_completions from anon, authenticated;
revoke all on function public.pds_keep_plan_revision() from public, anon, authenticated;
grant execute on function public.pds_complete_task(uuid, text) to anon, authenticated;
grant execute on function public.pds_reopen_task(uuid) to anon, authenticated;

insert into public.pds_settings(key, value) values
  ('pet', '{"name":"하늘이","birth":"2013-12-21"}'),
  ('goals', '["매일 20분 이상 산책","블루베리 4알 먹이기","양치 5분 시키고 치석제거 껌 주기"]');
