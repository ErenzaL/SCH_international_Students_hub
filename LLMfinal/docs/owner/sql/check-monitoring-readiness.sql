-- READ-ONLY: is the database ready for automatic official-source monitoring (docs/owner/MONITORING.md)?
-- Each query runs in a READ ONLY transaction that is rolled back: nothing can be written. Run in Supabase -> SQL Editor.
--   Query 1: one row per check. "needed" rows must say ok = true before automatic checks are switched on;
--            "optional" rows only enable an extra (the admin emergency-stop switch, pausing a desk, Yuna/Joon/Seo sources).
--   Query 2: what each monitoring desk has today (schedule, sources, candidates). Expected before activation:
--            every schedule disabled.

-- 1. Migrations and permissions --------------------------------------------------------------------------------------------
begin transaction read only;
select n, need, check_name, ok from (
  select 1 as n, 'needed' as need, 'table agent_schedules (0014)' as check_name, to_regclass('public.agent_schedules') is not null as ok
  union all select 2, 'needed', 'agent_schedules.state and updated_at (0014)',
         (select count(*) = 2 from information_schema.columns where table_schema = 'public' and table_name = 'agent_schedules'
            and column_name in ('state', 'updated_at'))
  union all select 3, 'needed', 'tables discovery_sources and discovered_items (0015)',
         to_regclass('public.discovery_sources') is not null and to_regclass('public.discovered_items') is not null
  union all select 4, 'needed', 'one queued/running check per desk: index agent_tasks_one_check_per_desk_uidx (0020)',
         to_regclass('public.agent_tasks_one_check_per_desk_uidx') is not null
  union all select 5, 'needed', 'seven daily monitoring schedules with a Korea-time slot (0020)',
         (select count(*) = 7 from public.agent_schedules where params ? 'time_kst'
            and task_type in ('announcement_discovery', 'opportunity_discovery', 'guidance_discovery', 'event_discovery'))
  union all select 6, 'needed', 'no desk has two checks queued or running (else 0020 cannot be applied)',
         not exists (select 1 from public.agent_tasks where status in ('queued', 'running')
                       and task_type in ('announcement_discovery', 'opportunity_discovery', 'guidance_discovery', 'event_discovery')
                     group by agent_id having count(*) > 1)
  union all select 7, 'needed', 'browser roles cannot read schedules or discovery tables (RLS, no grants)',
         not has_table_privilege('anon', 'public.agent_schedules', 'select')
         and not has_table_privilege('authenticated', 'public.agent_schedules', 'select')
         and not has_table_privilege('anon', 'public.discovery_sources', 'select')
         and not has_table_privilege('authenticated', 'public.discovered_items', 'select')
  union all select 8, 'needed', 'row level security on agent_schedules, discovery_sources, discovered_items',
         (select bool_and(relrowsecurity) from pg_class where oid in (to_regclass('public.agent_schedules'),
            to_regclass('public.discovery_sources'), to_regclass('public.discovered_items')))
  union all select 9, 'optional', 'Yuna, Joon and Seo may have sources (0017 desk constraint)',
         coalesce((select position('immigration' in pg_get_constraintdef(oid)) > 0 from pg_constraint
                    where conname = 'discovery_sources_agent_id_check'), false)
  union all select 10, 'optional', 'pause a desk: table agent_controls (0017)', to_regclass('public.agent_controls') is not null
  union all select 11, 'optional', 'admin emergency-stop switch and the scheduler''s last call: app_runtime_flags (0018)',
         to_regclass('public.app_runtime_flags') is not null
  union all select 12, 'optional', 'AI summary usage per day: llm_usage_daily (0018)', to_regclass('public.llm_usage_daily') is not null
) checks order by n;
rollback;

-- 2. The monitoring desks today (run after query 1 says 0020 is present) -------------------------------------------------
begin transaction read only;
select s.agent_id, s.task_type, s.enabled, s.params->>'time_kst' as time_kst, s.interval_minutes, s.next_run_at, s.last_run_at,
       s.last_success_at, left(s.last_error, 120) as last_error,
       (select count(*) from public.discovery_sources d where d.agent_id = s.agent_id) as sources,
       (select count(*) from public.discovery_sources d where d.agent_id = s.agent_id and d.enabled) as sources_on,
       (select count(*) from public.discovery_sources d where d.agent_id = s.agent_id and d.consecutive_failures > 0) as failing,
       (select count(*) from public.discovered_items i join public.discovery_sources d on d.id = i.source_id
         where d.agent_id = s.agent_id and i.status = 'candidate' and i.duplicate_of is null) as waiting_for_review
  from public.agent_schedules s
 where s.task_type in ('announcement_discovery', 'opportunity_discovery', 'guidance_discovery', 'event_discovery')
 order by s.params->>'time_kst' nulls last, s.agent_id;
rollback;
