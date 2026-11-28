-- Migration 0020 (daily official-source monitoring): the seven monitoring desks are daily at their Korea-time slot,
-- disabled, with admin review; one queued or running check per desk; re-applying 0020 never touches a schedule an
-- administrator changed or enabled. Scratch DB only.
\set ON_ERROR_STOP on
begin;

do $$
declare n int; t text;
begin
  select count(*) into n from public.agent_schedules
   where interval_minutes = 1440 and not enabled and params->>'review' = 'admin' and (params->>'max_sources')::int = 10
     and params ? 'time_kst' and not params ? 'stagger_minutes'
     and task_type in ('announcement_discovery', 'opportunity_discovery', 'guidance_discovery', 'event_discovery');
  if n <> 7 then raise exception 'FAIL: expected 7 daily monitoring schedules, got %', n; end if;
  select string_agg(agent_id || '=' || (params->>'time_kst'), ',' order by params->>'time_kst') into t
    from public.agent_schedules where params ? 'time_kst';
  if t <> 'announcement=05:00,scholarship=05:10,career=05:20,events=05:30,immigration=05:40,academic=05:50,topik=06:00' then
    raise exception 'FAIL: unexpected plan %', t;
  end if;

  -- one queued or running official-source check per desk
  insert into public.agent_tasks (agent_id, task_type, status) values ('announcement', 'announcement_discovery', 'queued');
  begin
    insert into public.agent_tasks (agent_id, task_type, status) values ('announcement', 'announcement_discovery', 'queued');
    raise exception 'FAIL: a second queued check of the same desk was accepted';
  exception when unique_violation then null; end;
  insert into public.agent_tasks (agent_id, task_type, status) values ('scholarship', 'opportunity_discovery', 'queued');   -- another desk
  insert into public.agent_tasks (agent_id, task_type, status) values ('announcement', 'announcement_digest', 'queued');   -- not a check
  update public.agent_tasks set status = 'completed' where agent_id = 'announcement' and task_type = 'announcement_discovery';
  insert into public.agent_tasks (agent_id, task_type, status) values ('announcement', 'announcement_discovery', 'queued');  -- next day

  -- an administrator's change survives a re-run of the migration
  update public.agent_schedules set params = params || '{"time_kst": "06:20"}', enabled = true
   where agent_id = 'career' and task_type = 'opportunity_discovery';
end $$;

\i supabase/migrations/20261128000020_daily_monitoring.sql

do $$
declare n int;
begin
  select count(*) into n from public.agent_schedules where agent_id = 'career' and task_type = 'opportunity_discovery'
     and enabled and params->>'time_kst' = '06:20';
  if n <> 1 then raise exception 'FAIL: re-applying 0020 changed an enabled schedule'; end if;
  select count(*) into n from public.agent_schedules where task_type in ('announcement_discovery', 'opportunity_discovery',
     'guidance_discovery', 'event_discovery');
  if n <> 7 then raise exception 'FAIL: re-applying 0020 added schedules (% rows)', n; end if;
end $$;
rollback;
select 'behavior_test_daily_monitoring: ok';
