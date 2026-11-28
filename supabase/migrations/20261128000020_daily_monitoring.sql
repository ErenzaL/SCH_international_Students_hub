-- =============================================================================
-- 0020  Daily official-source monitoring. ADDITIVE; nothing is enabled.
--   * the seven monitoring desks get a DAILY Korea-time slot (params.time_kst), 10 minutes apart from 05:00, and check
--     all their enabled sources (max_sources 10). Only schedules that no administrator has changed (updated_by is
--     null) and that are still disabled are touched; a missing row is added, disabled.
--       Robo 05:00 · Leo 05:10 · Daniel 05:20 · Mia 05:30 · Yuna 05:40 · Joon 05:50 · Seo 06:00
--   * at most ONE queued or running official-source check per desk (unique index): two scheduler calls at the same
--     moment, a double click, or "Check now" during a scheduled check can never start a second check of the same sites.
-- Independent of 0016-0019. Sources of Yuna, Joon and Seo need 0017 (allowed desks); the admin emergency-stop switch
-- needs 0018 (app_runtime_flags); without it MONITORING_STOP=true on the API service stops automatic checks.
-- Nothing runs until AGENT_SCHEDULES_ENABLED=true AND an administrator enables a desk's schedule.
-- Rollback: supabase/rollback/20261128000020_daily_monitoring_down.sql
-- =============================================================================

do $$
begin
  if exists (select 1 from public.agent_tasks
              where status in ('queued', 'running')
                and task_type in ('announcement_discovery', 'opportunity_discovery', 'guidance_discovery', 'event_discovery')
              group by agent_id having count(*) > 1) then
    raise exception '0020: a desk has two official-source checks queued or running. Wait for them to finish (or cancel one in Admin -> Agents -> Tasks), then apply 0020 again.';
  end if;
end;
$$;

insert into public.agent_schedules (agent_id, task_type, interval_minutes, params) values
  ('announcement', 'announcement_discovery', 1440, '{"review": "admin"}'),
  ('scholarship',  'opportunity_discovery',  1440, '{"review": "admin"}'),
  ('career',       'opportunity_discovery',  1440, '{"review": "admin"}'),
  ('events',       'event_discovery',        1440, '{"review": "admin"}'),
  ('immigration',  'guidance_discovery',     1440, '{"review": "admin"}'),
  ('academic',     'guidance_discovery',     1440, '{"review": "admin"}'),
  ('topik',        'guidance_discovery',     1440, '{"review": "admin"}')
on conflict (agent_id, task_type) do nothing;

update public.agent_schedules s set
  interval_minutes = 1440,
  next_run_at = null,
  params = (coalesce(s.params, '{}'::jsonb) - 'stagger_minutes') || jsonb_build_object(
    'time_kst', v.time_kst, 'max_sources', 10, 'max_items_per_source', 10, 'notify_admins', true,
    'summarize_new', false, 'review', 'admin')
from (values
  ('announcement', 'announcement_discovery', '05:00'),
  ('scholarship',  'opportunity_discovery',  '05:10'),
  ('career',       'opportunity_discovery',  '05:20'),
  ('events',       'event_discovery',        '05:30'),
  ('immigration',  'guidance_discovery',     '05:40'),
  ('academic',     'guidance_discovery',     '05:50'),
  ('topik',        'guidance_discovery',     '06:00')
) as v (agent_id, task_type, time_kst)
where s.agent_id = v.agent_id and s.task_type = v.task_type and s.updated_by is null and not s.enabled;

create unique index if not exists agent_tasks_one_check_per_desk_uidx
  on public.agent_tasks (agent_id)
  where status in ('queued', 'running')
    and task_type in ('announcement_discovery', 'opportunity_discovery', 'guidance_discovery', 'event_discovery');
