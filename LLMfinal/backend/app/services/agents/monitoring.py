"""Automatic official-source monitoring: the daily plan, Korea-time slots, the emergency stop and the admin overview.

It reuses what exists: ``agent_schedules`` (durable schedules), ``agent_tasks`` (durable work, claimed by the API's worker
with SKIP LOCKED, re-queued after a restart), ``discovery_sources`` / ``discovered_items`` (sources, review candidates),
``app_runtime_flags`` (admin switches, migration 0018) and the protected scheduler hook. Nothing here fetches a page
itself and nothing here publishes anything: a check only creates review candidates.

When does a check run? Only if ALL of these hold:
  1. ``AGENT_SCHEDULES_ENABLED=true`` on the API (server switch);
  2. the emergency stop is off (``MONITORING_STOP`` and the admin switch);
  3. an administrator enabled that desk's schedule, and the desk is not paused;
  4. its Korea-time slot has come (``next_run_at``) and the external scheduler called the Hub.
A free Render instance sleeps without traffic, so the scheduler (GitHub Actions) keeps calling ``tick`` while checks are
queued or running; a slot missed while the Hub was asleep or down runs once at the next call, never several times.

Which desks crawl? Only the seven monitoring desks below. The language desks (Hana, Minji, Alex, Sari, Minh, Mei) answer
from approved knowledge and announcements, Sumin hands requests to people; none of them fetches official sites.
"""
from __future__ import annotations

import logging
from datetime import UTC, datetime, timedelta, timezone
from typing import TYPE_CHECKING, Any

from app.core.errors import InvalidState, ValidationFailed
from app.repositories.base import Query

if TYPE_CHECKING:
    from app.security.auth import AuthUser
    from app.services.container import Services

log = logging.getLogger("app.monitoring")
KST = timezone(timedelta(hours=9))
DAY = 1440
STOP_FLAG = "monitoring_stop"
TICK_FLAG = "monitoring_last_tick"
#: intervals a Korea-time schedule may have: daily, every 2 / 3 days, weekly
SLOT_INTERVALS = (1440, 2880, 4320, 10080)
LATE_MINUTES = 30          # a run more than this after its slot counts as late (shown to admins)

#: the daily plan (Asia/Seoul). Robo reads the general university boards first, so a notice it found is not raised again
#: by a specialist desk (items are deduplicated by URL and by title + date); then the specialist desks, 10 minutes apart.
PLAN: tuple[tuple[str, str, str], ...] = (
    ("announcement", "announcement_discovery", "05:00"),   # Robo: general university announcements
    ("scholarship", "opportunity_discovery", "05:10"),     # Leo: scholarships and opportunities
    ("career", "opportunity_discovery", "05:20"),          # Daniel: careers and internships
    ("events", "event_discovery", "05:30"),                # Mia: university and campus events
    ("immigration", "guidance_discovery", "05:40"),        # Yuna: immigration and visa updates
    ("academic", "guidance_discovery", "05:50"),           # Joon: academic notices
    ("topik", "guidance_discovery", "06:00"),              # Seo: TOPIK notices
)
PLAN_PARAMS = dict(max_items_per_source=10, max_sources=10, notify_admins=True, summarize_new=False, review="admin")
#: desks that never crawl, and what they do instead (shown on the overview)
REUSE = (("reception", "reuses"), ("supporter-ko", "reuses"), ("supporter-en", "reuses"), ("supporter-id", "reuses"),
         ("supporter-vi", "reuses"), ("supporter-zh", "reuses"), ("support-coordinator", "escalates"))


def parse_hhmm(v: str) -> tuple[int, int]:
    try:
        hh, mm = (int(x) for x in str(v).strip().split(":"))
    except ValueError as exc:
        raise ValidationFailed("time_kst must be HH:MM (Korea time).") from exc
    if not (0 <= hh < 24 and 0 <= mm < 60):
        raise ValidationFailed("time_kst must be HH:MM (Korea time).")
    return hh, mm


def window(spec: str) -> tuple[int, int]:
    """'05:00-08:00' -> (300, 480) minutes after midnight, Korea time. An invalid setting falls back to 05:00-08:00."""
    try:
        a, b = spec.split("-")
        (h1, m1), (h2, m2) = parse_hhmm(a), parse_hhmm(b)
        lo, hi = h1 * 60 + m1, h2 * 60 + m2
        if lo < hi:
            return lo, hi
    except (ValueError, ValidationFailed):
        pass
    return 300, 480


def check_time(time_kst: str, spec: str) -> str:
    hh, mm = parse_hhmm(time_kst)
    lo, hi = window(spec)
    if not lo <= hh * 60 + mm < hi:
        raise ValidationFailed(f"Automatic checks run while the external scheduler calls the Hub ({spec} Korea time); "
                               "choose a time inside that window.", code="outside_window")
    return f"{hh:02d}:{mm:02d}"


def next_slot(time_kst: str, after: datetime) -> datetime:
    """The first time_kst (Korea time) strictly after ``after``."""
    hh, mm = parse_hhmm(time_kst)
    local = after.astimezone(KST)
    slot = local.replace(hour=hh, minute=mm, second=0, microsecond=0)
    while slot <= local:
        slot += timedelta(days=1)
    return slot.astimezone(UTC)


def advance(planned: datetime, interval_minutes: int, now: datetime) -> tuple[datetime, int]:
    """Fixed cadence: the slot after ``planned`` that lies in the future, and how many slots were skipped on the way
    (missed while the Hub was asleep or down). A late run never runs twice and never drifts off its Korea-time slot."""
    step = timedelta(minutes=interval_minutes)
    nxt, missed = planned + step, 0
    while nxt <= now:
        nxt += step
        missed += 1
    return nxt, missed


class MonitoringControl:
    """The emergency stop and the scheduler's last call, both in ``app_runtime_flags`` (migration 0018). Without that
    table the stop reads as off, the admin switch is unavailable and ``MONITORING_STOP=true`` on Render still works."""

    def __init__(self, settings: Any, flags: Any):
        self.settings, self.flags = settings, flags

    def stop_state(self) -> dict[str, Any]:
        v = self.flags.get(STOP_FLAG) if self.flags is not None else None
        v = v if isinstance(v, dict) else {"stopped": bool(v)} if v is not None else {}
        return dict(stopped=bool(self.settings.monitoring_stop or v.get("stopped")),
                    from_env=bool(self.settings.monitoring_stop), switch_available=getattr(self.flags, "available", None),
                    note=v.get("note"), changed_at=v.get("at"))

    def stopped(self) -> bool:
        return self.stop_state()["stopped"]

    def set_stop(self, admin: AuthUser, stopped: bool, note: str | None, store: Any) -> dict[str, Any]:
        if self.flags is None:
            raise InvalidState("The emergency-stop switch needs migration 0018; set MONITORING_STOP on Render instead.",
                               code="migration_missing")
        try:
            self.flags.set(STOP_FLAG, dict(stopped=stopped, note=note, at=datetime.now(UTC).isoformat()), admin.id)
        except Exception as exc:  # noqa: BLE001 - table missing
            raise InvalidState("The emergency-stop switch needs migration 0018; set MONITORING_STOP on Render instead.",
                               code="migration_missing") from exc
        store.insert("audit_log", dict(action="monitoring.stop" if stopped else "monitoring.resume", entity_type="agent",
                                       entity_id=None, actor_id=admin.id, details=dict(note=note)))
        return self.stop_state()

    def record_tick(self) -> None:
        if self.flags is None or self.flags.available is False:
            return
        try:
            self.flags.set(TICK_FLAG, dict(at=datetime.now(UTC).isoformat()), None)
        except Exception:  # noqa: BLE001 - recording the call must never break it
            log.debug("could not record the scheduler call")

    def last_tick(self) -> str | None:
        v = self.flags.get(TICK_FLAG) if self.flags is not None else None
        return v.get("at") if isinstance(v, dict) else None


class MonitoringOverview:
    """Admin → Agents → Monitoring and the scheduler hook ``tick``."""

    def __init__(self, svc: Services):
        self.svc = svc
        self.store = svc.store
        self.settings = svc.settings

    @property
    def control(self) -> MonitoringControl:
        return self.svc.agents.monitoring

    # ------------------------------------------------------------------ scheduler hook
    def tick(self) -> dict[str, Any]:
        """Queue the monitoring checks whose slot has come and say whether the scheduler should keep calling. Counts
        only: GitHub Actions logs of a public repository are public."""
        self.control.record_tick()
        due = self.svc.agents.run_due_schedules(monitoring_only=True)
        self.svc.jobs.kick()
        active = self._active_checks()
        nxt = self._next_due()
        now = datetime.now(UTC)
        return dict(enabled=due.get("enabled", False), stopped=due.get("stopped", False), queued=due.get("queued", 0),
                    postponed=due.get("postponed", 0), active=active,
                    next_due_in_minutes=None if nxt is None else max(0, int((nxt - now).total_seconds() // 60)))

    def _active_checks(self) -> int:
        from app.services.agents.tasks import ADMIN_TASKS

        _r, n = self.store.select("agent_tasks", Query(in_={"task_type": sorted(ADMIN_TASKS), "status": ["queued", "running"]},
                                                       cols="id", limit=1), count=True)
        return n or 0

    def _next_due(self) -> datetime | None:
        from app.services.agents.tasks import ADMIN_TASKS

        if not self.settings.agent_schedules_enabled or self.control.stopped():
            return None
        paused = self.svc.agents.paused_agents()
        times = [datetime.fromisoformat(s["next_run_at"]) for s in self.svc.agents._schedules()
                 if s["enabled"] and s["task_type"] in ADMIN_TASKS and s["agent_id"] not in paused and s.get("next_run_at")]
        return min(times) if times else None

    # ------------------------------------------------------------------ admin overview
    def overview(self) -> dict[str, Any]:
        from app.services.agents.registry import AGENTS
        from app.services.agents.tasks import ADMIN_TASKS, DISCOVERY_AGENTS

        now = datetime.now(UTC)
        week = (now - timedelta(days=7)).isoformat()
        agents = self.svc.agents
        paused = agents.paused_agents()
        stop = self.control.stop_state()
        scheds = [s for s in agents._schedules() if s["task_type"] in ADMIN_TASKS]
        sources = self.svc.discovery.list_sources()
        tasks, _ = self.store.select("agent_tasks", Query(in_={"task_type": sorted(ADMIN_TASKS)}, gte={"created_at": week},
                                                          order=[("created_at", True)], limit=300,
                                                          cols="id,agent_id,task_type,status,stage,created_at,started_at,"
                                                               "completed_at,error_code,error_message,progress,output,"
                                                               "requested_by,schedule_id,attempts,max_attempts"))
        src_ids = {s["id"]: s["agent_id"] for s in sources}
        items, _ = self.store.select("discovered_items", Query(gte={"last_changed_at": week}, is_null={"duplicate_of": True},
                                                               cols="id,source_id,status,change,first_seen_at", limit=2000))
        waiting, _ = self.store.select("discovered_items", Query(eq={"status": "candidate"}, is_null={"duplicate_of": True},
                                                                 cols="id,source_id", limit=2000))
        desks = []
        for agent_id in DISCOVERY_AGENTS:
            a = AGENTS[agent_id]
            mine = [s for s in sources if s["agent_id"] == agent_id]
            sched = next((s for s in scheds if s["agent_id"] == agent_id), None)
            my_tasks = [t for t in tasks if t["agent_id"] == agent_id]
            running = next((t for t in my_tasks if t["status"] in ("queued", "running")), None)
            last = next((t for t in my_tasks if t["status"] in ("completed", "failed", "cancelled")), None)
            failing = [s for s in mine if s.get("consecutive_failures")]
            last_fail = max(failing, key=lambda s: s.get("last_checked_at") or "", default=None)
            new_7d = sum(1 for i in items if src_ids.get(i["source_id"]) == agent_id and i["first_seen_at"] >= week)
            changed_7d = sum(1 for i in items if src_ids.get(i["source_id"]) == agent_id and i["change"] == "updated")
            desks.append(dict(
                agent_id=agent_id, name=a.name, title=a.title, character_id=a.character_id, paused=agent_id in paused,
                schedule=self._schedule(sched, paused, stop["stopped"]) if sched else None,
                sources=dict(total=len(mine), enabled=sum(1 for s in mine if s["enabled"]), failing=len(failing),
                             blocked=sum(1 for s in mine if s.get("last_status") == "blocked"),
                             last_checked_at=max((s["last_checked_at"] for s in mine if s.get("last_checked_at")), default=None),
                             last_success_at=max((s["last_success_at"] for s in mine if s.get("last_success_at")), default=None),
                             last_failure=None if last_fail is None else dict(
                                 at=last_fail.get("last_checked_at"), source=last_fail["name"], error=last_fail.get("last_error"),
                                 failures=last_fail.get("consecutive_failures", 0))),
                items=dict(new_7d=new_7d, changed_7d=changed_7d,
                           awaiting_review=sum(1 for i in waiting if src_ids.get(i["source_id"]) == agent_id)),
                running=None if running is None else dict(
                    task_id=running["id"], status=running["status"], stage=running.get("stage"),
                    started_at=running.get("started_at"), scheduled=running.get("requested_by") is None,
                    progress={k: v for k, v in (running.get("progress") or {}).items()
                              if k in ("sources_total", "sources_done", "items_found", "new", "updated", "current")}),
                last_check=None if last is None else dict(
                    task_id=last["id"], status=last["status"], completed_at=last.get("completed_at"),
                    scheduled=last.get("requested_by") is None, error_code=last.get("error_code"),
                    error_message=(last.get("error_message") or "")[:300] or None,
                    new_count=(last.get("output") or {}).get("new_count"),
                    updated_count=(last.get("output") or {}).get("updated_count"),
                    skipped=[dict(name=x.get("name"), reason=x.get("reason")) for x in (last.get("output") or {}).get("skipped") or []][:10])))
        reuse = [dict(agent_id=k, name=AGENTS[k].name, title=AGENTS[k].title, mode=m) for k, m in REUSE if k in AGENTS]
        return dict(
            checked_at=now.isoformat(), timezone="Asia/Seoul", window_kst=self.settings.monitoring_window_kst,
            server_switch=self.settings.agent_schedules_enabled, scheduler_configured=bool(self.settings.cron_secret),
            scheduler_last_call_at=self.control.last_tick(), stop=stop, ai=self._ai(),
            source_min_interval_hours=self.settings.discovery_source_min_interval_hours,
            plan=[dict(agent_id=x, task_type=t, time_kst=h) for x, t, h in PLAN], desks=desks, reuse=reuse)

    def _schedule(self, s: dict[str, Any], paused: set[str], stopped: bool) -> dict[str, Any]:
        on = s["enabled"] and self.settings.agent_schedules_enabled
        state = ("disabled" if not s["enabled"] else "off_on_server" if not self.settings.agent_schedules_enabled
                 else "stopped" if stopped else "paused" if s["agent_id"] in paused else "active")
        st = s.get("state") or {}
        p = s.get("params") or {}
        return dict(id=s["id"], task_type=s["task_type"], enabled=s["enabled"], state=state,
                    time_kst=p.get("time_kst"), interval_minutes=s["interval_minutes"],
                    next_run_at=s.get("next_run_at") if on else None, last_run_at=s.get("last_run_at"),
                    last_success_at=s.get("last_success_at"), last_error=s.get("last_error"),
                    late_minutes=st.get("late_minutes"), missed_slots=st.get("missed_slots"), params=p)

    def _ai(self) -> dict[str, Any]:
        """Today's AI summaries of discovered items (they are off unless a schedule enables them)."""
        from app.services.llm.usage import kst_day, usage

        out: dict[str, Any] = dict(summaries_enabled=sorted(
            s["agent_id"] for s in self.svc.agents._schedules() if (s.get("params") or {}).get("summarize_new")))
        try:
            rows, _ = self.store.select("llm_usage_daily", Query(eq={"day": kst_day(), "purpose": "discovery_summary"},
                                                                 cols="attempts,est_cost_usd"))
            out.update(calls_today=sum(int(r.get("attempts") or 0) for r in rows),
                       estimated_cost_today_usd=round(sum(float(r.get("est_cost_usd") or 0) for r in rows), 6))
        except Exception:  # noqa: BLE001 - migration 0018 not applied: this process's own count
            c = usage.by_purpose.get("background:discovery_summary") or {}
            out.update(calls_today=int(c.get("attempts", 0)), estimated_cost_today_usd=None)
        from app.services.llm.controls import STOP_FLAG as AI_STOP

        flags = getattr(self.svc, "runtime_flags", None)
        out["background_ai_stopped"] = bool(self.settings.ai_background_stop or (flags is not None and flags.get(AI_STOP)))
        return out
