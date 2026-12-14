-- Rollback of 0020 (daily official-source monitoring). Removes the one-check-per-desk index and puts the untouched,
-- disabled monitoring schedules back to weekly (as after 0019). Schedules an administrator changed or enabled, sources,
-- tasks and discovered items are left exactly as they are. The application works with or without 0020.
-- Before running it: set AGENT_SCHEDULES_ENABLED=false (or the emergency stop) so no check starts meanwhile.

drop index if exists public.agent_tasks_one_check_per_desk_uidx;

update public.agent_schedules s set
  interval_minutes = 10080,
  next_run_at = null,
  params = s.params - 'time_kst'
where s.task_type in ('announcement_discovery', 'opportunity_discovery', 'guidance_discovery', 'event_discovery')
  and s.updated_by is null and not s.enabled and s.params ? 'time_kst';
