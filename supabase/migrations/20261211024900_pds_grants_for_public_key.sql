-- 과제6(로그인 없음): 공개 키(anon)가 쓸 수 있는 동작만 열어 줌. DELETE는 열지 않음.
grant usage on schema public to anon, authenticated;
grant select, insert, update on public.pds_plans, public.pds_tasks to anon, authenticated;
grant select, insert on public.pds_runs, public.pds_reviews to anon, authenticated;
grant select on public.pds_plan_revisions, public.pds_completions to anon, authenticated;
grant select, insert, update on public.pds_daily_notes, public.pds_goal_checks, public.pds_settings to anon, authenticated;
