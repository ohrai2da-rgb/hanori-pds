-- 과제 7: Plan-Do-See 다이어리 회원 인증·인가
-- 인증: Supabase Auth(이메일+비밀번호, 비밀번호는 Auth가 bcrypt로 저장)
-- 인가: 모든 pds_ 표에 user_id(소유자) + RLS. 요청마다 pds_me()가
--       ① 로그인했는지(auth.uid) ② 그 토큰의 세션이 아직 살아 있는지(auth.sessions) 확인한다.
--       로그아웃·비밀번호 변경으로 세션이 지워지면 같은 토큰도 401로 거절된다.
-- 남의 자료 한 건을 읽기·고치기·지우기는 소유자 확인 함수에서 404로 거절(존재 자체를 감춤).
-- __OWNER__ 는 적용할 때 기존 기록을 옮길 본인 계정 id로 바꾼다.

begin;

-- 0. 로그인·세션 확인 -------------------------------------------------------
create or replace function public.pds_me() returns uuid
language plpgsql stable security definer set search_path = public, auth as $$
declare u uuid := auth.uid(); s uuid;
begin
  if u is null then
    raise exception '로그인이 필요합니다' using errcode = 'PT401';
  end if;
  s := nullif(auth.jwt() ->> 'session_id', '')::uuid;
  if s is null or not exists (select 1 from auth.sessions where id = s and user_id = u) then
    raise exception '로그아웃되었거나 끝난 세션입니다. 다시 로그인해 주세요' using errcode = 'PT401';
  end if;
  return u;
end $$;
revoke all on function public.pds_me() from public, anon;
grant execute on function public.pds_me() to authenticated;

-- 1. 소유자 열 + 기존 기록을 본인 계정으로 ------------------------------------
do $$
declare t text;
begin
  foreach t in array array['pds_plans','pds_plan_revisions','pds_tasks','pds_runs','pds_completions',
                           'pds_reviews','pds_daily_notes','pds_goal_checks','pds_settings'] loop
    execute format('alter table public.%I add column if not exists user_id uuid references auth.users(id) on delete cascade', t);
    execute format('update public.%I set user_id = %L where user_id is null', t, '__OWNER__');
    execute format('alter table public.%I alter column user_id set not null', t);
    execute format('alter table public.%I alter column user_id set default auth.uid()', t);
    execute format('create index if not exists %I on public.%I(user_id)', t || '_user_idx', t);
  end loop;
end $$;

-- 사람마다 따로 갖는 값은 (user_id, …)를 기본 키로
alter table public.pds_settings    drop constraint pds_settings_pkey,    add primary key (user_id, key);
alter table public.pds_daily_notes drop constraint pds_daily_notes_pkey, add primary key (user_id, day);
alter table public.pds_goal_checks drop constraint pds_goal_checks_pkey, add primary key (user_id, day, goal_index);

-- 2. 예전(로그인 없던 때) 공개 규칙과 권한 걷어내기 ---------------------------
do $$
declare r record;
begin
  for r in select tablename, policyname from pg_policies where schemaname = 'public' and tablename like 'pds\_%' loop
    execute format('drop policy %I on public.%I', r.policyname, r.tablename);
  end loop;
end $$;
revoke all on public.pds_plans, public.pds_plan_revisions, public.pds_tasks, public.pds_runs,
              public.pds_completions, public.pds_reviews, public.pds_daily_notes,
              public.pds_goal_checks, public.pds_settings from anon, authenticated;
revoke all on function public.pds_complete_task(uuid, text), public.pds_reopen_task(uuid) from public, anon;

-- 3. 로그인한 사람에게 필요한 만큼만 ---------------------------------------
-- 읽기: 모두 / 쓰기: 새로 넣기만(고치기·지우기는 아래 소유자 확인 함수로만)
grant select on public.pds_plans, public.pds_plan_revisions, public.pds_tasks, public.pds_runs,
                public.pds_completions, public.pds_reviews, public.pds_daily_notes,
                public.pds_goal_checks, public.pds_settings to authenticated;
grant insert on public.pds_plans, public.pds_tasks, public.pds_runs, public.pds_reviews,
                public.pds_daily_notes, public.pds_goal_checks, public.pds_settings to authenticated;
grant update on public.pds_daily_notes, public.pds_goal_checks, public.pds_settings to authenticated;

-- 읽기 규칙: 내 것만 (목록 응답에도 남의 줄이 섞이지 않음)
create policy pds_plans_own_read     on public.pds_plans          for select to authenticated using (user_id = (select public.pds_me()));
create policy pds_rev_own_read       on public.pds_plan_revisions for select to authenticated using (user_id = (select public.pds_me()));
create policy pds_tasks_own_read     on public.pds_tasks          for select to authenticated using (user_id = (select public.pds_me()));
create policy pds_runs_own_read      on public.pds_runs           for select to authenticated using (user_id = (select public.pds_me()));
create policy pds_comp_own_read      on public.pds_completions    for select to authenticated using (user_id = (select public.pds_me()));
create policy pds_reviews_own_read   on public.pds_reviews        for select to authenticated using (user_id = (select public.pds_me()));
create policy pds_notes_own_read     on public.pds_daily_notes    for select to authenticated using (user_id = (select public.pds_me()));
create policy pds_goals_own_read     on public.pds_goal_checks    for select to authenticated using (user_id = (select public.pds_me()));
create policy pds_settings_own_read  on public.pds_settings       for select to authenticated using (user_id = (select public.pds_me()));

-- 넣기 규칙: 내 이름으로만, 그리고 내 계획·내 할 일에만 이어 붙일 수 있음
create policy pds_plans_own_ins on public.pds_plans for insert to authenticated
  with check (user_id = (select public.pds_me())
              and (carried_review_id is null or exists (select 1 from public.pds_reviews r where r.id = carried_review_id and r.user_id = (select public.pds_me()))));
create policy pds_tasks_own_ins on public.pds_tasks for insert to authenticated
  with check (user_id = (select public.pds_me())
              and exists (select 1 from public.pds_plans p where p.id = plan_id and p.user_id = (select public.pds_me())));
create policy pds_runs_own_ins on public.pds_runs for insert to authenticated
  with check (user_id = (select public.pds_me())
              and exists (select 1 from public.pds_tasks t where t.id = task_id and t.user_id = (select public.pds_me()) and t.deleted_at is null));
create policy pds_reviews_own_ins on public.pds_reviews for insert to authenticated
  with check (user_id = (select public.pds_me())
              and exists (select 1 from public.pds_plans p where p.id = plan_id and p.user_id = (select public.pds_me())));
create policy pds_notes_own_ins    on public.pds_daily_notes for insert to authenticated with check (user_id = (select public.pds_me()));
create policy pds_notes_own_upd    on public.pds_daily_notes for update to authenticated using (user_id = (select public.pds_me())) with check (user_id = (select public.pds_me()));
create policy pds_goals_own_ins    on public.pds_goal_checks for insert to authenticated with check (user_id = (select public.pds_me()));
create policy pds_goals_own_upd    on public.pds_goal_checks for update to authenticated using (user_id = (select public.pds_me())) with check (user_id = (select public.pds_me()));
create policy pds_settings_own_ins on public.pds_settings    for insert to authenticated with check (user_id = (select public.pds_me()));
create policy pds_settings_own_upd on public.pds_settings    for update to authenticated using (user_id = (select public.pds_me())) with check (user_id = (select public.pds_me()));

-- 4. 고치기·지우기·완료: 소유자 확인 함수(없거나 남의 것이면 404) -----------
create or replace function public.pds_get_task(p_id uuid) returns public.pds_tasks
language plpgsql stable security definer set search_path = public as $$
declare me uuid := public.pds_me(); r public.pds_tasks;
begin
  select * into r from public.pds_tasks where id = p_id and user_id = me and deleted_at is null;
  if not found then raise exception '할 일을 찾을 수 없습니다' using errcode = 'PT404'; end if;
  return r;
end $$;

create or replace function public.pds_update_task(p_id uuid, p_title text, p_due_date date, p_priority text, p_tag text, p_estimated_minutes integer)
returns public.pds_tasks language plpgsql security definer set search_path = public as $$
declare me uuid := public.pds_me(); r public.pds_tasks;
begin
  update public.pds_tasks set title = p_title, due_date = p_due_date, priority = p_priority, tag = coalesce(p_tag, ''), estimated_minutes = p_estimated_minutes
   where id = p_id and user_id = me and deleted_at is null returning * into r;
  if not found then raise exception '할 일을 찾을 수 없습니다' using errcode = 'PT404'; end if;
  return r;
end $$;

create or replace function public.pds_delete_task(p_id uuid) returns public.pds_tasks
language plpgsql security definer set search_path = public as $$
declare me uuid := public.pds_me(); r public.pds_tasks;
begin
  update public.pds_tasks set deleted_at = now()
   where id = p_id and user_id = me and deleted_at is null returning * into r;
  if not found then raise exception '할 일을 찾을 수 없습니다' using errcode = 'PT404'; end if;
  return r;
end $$;

create or replace function public.pds_update_plan(p_id uuid, p_title text, p_start_date date, p_end_date date, p_priority text, p_success_criteria text, p_estimated_minutes integer)
returns public.pds_plans language plpgsql security definer set search_path = public as $$
declare me uuid := public.pds_me(); r public.pds_plans;
begin
  update public.pds_plans set title = p_title, start_date = p_start_date, end_date = p_end_date, priority = p_priority,
         success_criteria = p_success_criteria, estimated_minutes = p_estimated_minutes
   where id = p_id and user_id = me returning * into r;
  if not found then raise exception '계획을 찾을 수 없습니다' using errcode = 'PT404'; end if;
  return r;
end $$;

create or replace function public.pds_complete_task(p_task_id uuid, p_key text) returns boolean
language plpgsql security definer set search_path = public as $$
declare me uuid := public.pds_me(); inserted integer;
begin
  if not exists (select 1 from public.pds_tasks where id = p_task_id and user_id = me and deleted_at is null) then
    raise exception '할 일을 찾을 수 없습니다' using errcode = 'PT404';
  end if;
  insert into public.pds_completions(task_id, idempotency_key, user_id) values (p_task_id, p_key, me)
  on conflict do nothing;
  get diagnostics inserted = row_count;
  return inserted = 1;
end $$;

create or replace function public.pds_reopen_task(p_task_id uuid) returns boolean
language plpgsql security definer set search_path = public as $$
declare me uuid := public.pds_me(); removed integer;
begin
  if not exists (select 1 from public.pds_tasks where id = p_task_id and user_id = me and deleted_at is null) then
    raise exception '할 일을 찾을 수 없습니다' using errcode = 'PT404';
  end if;
  delete from public.pds_completions where task_id = p_task_id and user_id = me;
  get diagnostics removed = row_count;
  return removed > 0;
end $$;

-- 계획 고친 이력: 이력 줄도 계획 주인 것
create or replace function public.pds_keep_plan_revision() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if (old.title, old.start_date, old.end_date, old.priority, old.success_criteria, old.estimated_minutes)
     is distinct from
     (new.title, new.start_date, new.end_date, new.priority, new.success_criteria, new.estimated_minutes) then
    insert into public.pds_plan_revisions(plan_id, revision_no, title, start_date, end_date, priority, success_criteria, estimated_minutes, user_id)
    values (old.id,
            coalesce((select max(revision_no) from public.pds_plan_revisions where plan_id = old.id), 0) + 1,
            old.title, old.start_date, old.end_date, old.priority, old.success_criteria, old.estimated_minutes, old.user_id);
  end if;
  new.id := old.id; new.user_id := old.user_id; new.created_at := old.created_at; new.updated_at := now();
  return new;
end $$;

-- 계정 지우기: 계정이 지워지면 user_id에 걸린 on delete cascade로 내 자료도 모두 지워짐
create or replace function public.pds_delete_my_account() returns boolean
language plpgsql security definer set search_path = public, auth as $$
declare me uuid := public.pds_me();
begin
  delete from auth.users where id = me;
  return true;
end $$;

do $$
declare f text;
begin
  foreach f in array array['pds_get_task(uuid)','pds_update_task(uuid,text,date,text,text,integer)','pds_delete_task(uuid)',
                           'pds_update_plan(uuid,text,date,date,text,text,integer)','pds_complete_task(uuid,text)',
                           'pds_reopen_task(uuid)','pds_delete_my_account()'] loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated', f);
  end loop;
end $$;

commit;
