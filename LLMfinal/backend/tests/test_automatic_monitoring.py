"""Automatic official-source monitoring: daily Korea-time schedules, the scheduler hook, missed runs, duplicates,
restarts, the emergency stop, per-source intervals, overlapping sources, site restrictions, AI cost control, review
and permissions. Every website is a mock (tests/conftest.py Env.page); nothing is fetched from the internet."""
from __future__ import annotations

from datetime import UTC, date, datetime, timedelta, timezone
from typing import Any

import httpx
import pytest

from app.repositories.base import Query
from app.services.agents.monitoring import PLAN, advance, check_time, next_slot
from app.services.llm.base import LLMError, LLMResult
from tests.test_discovery import NOTICES, admin_source, board

KST = timezone(timedelta(hours=9))
SECRET = "s3cret-value"
BOARD_URL = "https://sgee.sch.ac.kr/notice/notice01.php?table_name=noti_fore&loc_mnu=3"


def tick(env) -> dict[str, Any]:  # type: ignore[no-untyped-def]
    r = env.client.post("/api/v1/internal/monitoring/tick", headers={"X-Cron-Secret": SECRET})
    assert r.status_code == 202, r.text
    return r.json()


def schedule(env, agent_id: str) -> dict[str, Any]:  # type: ignore[no-untyped-def]
    return next(s for s in env.app.state.services.agents._schedules()
                if s["agent_id"] == agent_id and s["task_type"].endswith("_discovery"))


def enable(env, agent_id: str, *, due_minutes_ago: int | None = 1) -> dict[str, Any]:  # type: ignore[no-untyped-def]
    s = schedule(env, agent_id)
    r = env.client.patch(f"/api/v1/admin/agent-schedules/{s['id']}", json={"enabled": True}, headers=env.auth("admin"))
    assert r.status_code == 200, r.text
    if due_minutes_ago is not None:      # the Korea-time slot has come
        env.store.update("agent_schedules", {"next_run_at": (datetime.now(UTC) - timedelta(minutes=due_minutes_ago)).isoformat()},
                         {"id": s["id"]})
    return schedule(env, agent_id)


def tasks_of(env, agent_id: str) -> list[dict[str, Any]]:  # type: ignore[no-untyped-def]
    return [t for t in env.store.select("agent_tasks")[0] if t["agent_id"] == agent_id and t["task_type"].endswith("_discovery")]


def notes(env, kind: str) -> list[dict[str, Any]]:  # type: ignore[no-untyped-def]
    return [n for n in env.store.select("admin_notifications")[0] if n["kind"] == kind]


@pytest.fixture
def mon(env):  # type: ignore[no-untyped-def]
    env.settings.cron_secret = SECRET
    env.settings.discovery_retry_seconds = 0
    board(env, NOTICES)
    admin_source(env)
    return env


# ======================================================================== plan and Korea-time slots
def test_the_daily_plan_covers_the_seven_monitoring_desks_staggered_in_korea_time(env):
    rows = {(s["agent_id"], s["task_type"]): s for s in env.app.state.services.agents._schedules()}
    assert [a for a, _t, _h in PLAN] == ["announcement", "scholarship", "career", "events", "immigration", "academic", "topik"]
    times = []
    for agent_id, task_type, time_kst in PLAN:
        s = rows[(agent_id, task_type)]
        assert s["enabled"] is False and s["interval_minutes"] == 1440            # daily, and off until an admin turns it on
        assert s["params"]["time_kst"] == time_kst and s["params"]["review"] == "admin" and s["params"]["max_sources"] == 10
        times.append(time_kst)
    assert times == sorted(times) and len(set(times)) == 7                        # 15 minutes apart from 05:00
    # desks that must never crawl: the language desks reuse approved knowledge, Sumin escalates to people
    from app.services.agents.registry import AGENTS
    from app.services.agents.tasks import ADMIN_TASKS
    for agent_id in ("reception", "supporter-ko", "supporter-en", "supporter-id", "supporter-vi", "supporter-zh",
                     "support-coordinator"):
        assert not set(AGENTS[agent_id].task_types) & ADMIN_TASKS
        assert not any(s["agent_id"] == agent_id for s in rows.values())
    assert len(AGENTS) == 14


def test_slot_math_keeps_the_korea_time_slot_and_counts_missed_runs():
    now = datetime(2026, 11, 28, 22, 0, tzinfo=UTC)                     # 07:00 KST on 29 Nov
    assert next_slot("05:15", now).astimezone(KST) == datetime(2026, 11, 30, 5, 15, tzinfo=KST)
    assert next_slot("07:30", now).astimezone(KST) == datetime(2026, 11, 29, 7, 30, tzinfo=KST)
    planned = datetime(2026, 11, 26, 5, 0, tzinfo=KST).astimezone(UTC)  # three days ago
    nxt, missed = advance(planned, 1440, now)
    assert nxt.astimezone(KST) == datetime(2026, 11, 30, 5, 0, tzinfo=KST) and missed == 3   # 27, 28 and 29 Nov
    assert check_time("6:05", "05:00-08:00") == "06:05"
    with pytest.raises(Exception, match="window"):
        check_time("13:00", "05:00-08:00")


def test_admins_edit_the_time_and_interval_inside_the_scheduler_window(mon):
    s = schedule(mon, "scholarship")
    url = f"/api/v1/admin/agent-schedules/{s['id']}"
    assert mon.client.patch(url, json={"time_kst": "14:00"}, headers=mon.auth("admin")).status_code == 422
    assert mon.client.patch(url, json={"time_kst": "25:00"}, headers=mon.auth("admin")).status_code == 422
    assert mon.client.patch(url, json={"interval_minutes": 720}, headers=mon.auth("admin")).status_code == 422  # not a day
    assert mon.client.patch(url, json={"time_kst": "06:45"}, headers=mon.auth("student")).status_code == 403
    r = mon.client.patch(url, json={"enabled": True, "time_kst": "06:45", "interval_minutes": 2880}, headers=mon.auth("admin"))
    assert r.status_code == 200 and r.json()["time_kst"] == "06:45" and r.json()["interval_minutes"] == 2880
    first = datetime.fromisoformat(r.json()["next_run_at"]).astimezone(KST)
    assert (first.hour, first.minute) == (6, 45) and first > datetime.now(UTC)
    # moving an enabled schedule moves its next run to the new slot
    r = mon.client.patch(url, json={"time_kst": "05:05"}, headers=mon.auth("admin"))
    moved = datetime.fromisoformat(r.json()["next_run_at"]).astimezone(KST)
    assert (moved.hour, moved.minute) == (5, 5)
    audit = [a for a in mon.store.select("audit_log")[0] if a["action"] == "agent_schedule.update"]
    assert len(audit) == 2


# ======================================================================== switches
def test_global_switch_and_per_desk_schedules_decide_what_runs(mon):
    assert tick(mon) == dict(enabled=False, stopped=False, queued=0, postponed=0, active=0, next_due_in_minutes=None)
    enable(mon, "announcement")
    assert tick(mon)["queued"] == 0 and tasks_of(mon, "announcement") == []     # server switch still off
    mon.settings.agent_schedules_enabled = True
    out = tick(mon)
    assert out["enabled"] is True and out["queued"] == 1
    t = tasks_of(mon, "announcement")[0]
    assert t["status"] == "completed" and t["requested_by"] is None and t["output"]["new_count"] == 3
    # a desk whose schedule is off is never queued, even when due
    s = schedule(mon, "scholarship")
    mon.store.update("agent_schedules", {"next_run_at": (datetime.now(UTC) - timedelta(hours=1)).isoformat()}, {"id": s["id"]})
    assert tick(mon)["queued"] == 0 and tasks_of(mon, "scholarship") == []
    # switching a desk off stops its next runs
    a = schedule(mon, "announcement")
    mon.client.patch(f"/api/v1/admin/agent-schedules/{a['id']}", json={"enabled": False}, headers=mon.auth("admin"))
    mon.store.update("agent_schedules", {"next_run_at": (datetime.now(UTC) - timedelta(hours=1)).isoformat()}, {"id": a["id"]})
    assert tick(mon)["queued"] == 0 and len(tasks_of(mon, "announcement")) == 1


def test_the_automatic_daily_trigger_runs_once_per_slot_and_moves_to_the_next_day(mon):
    mon.settings.agent_schedules_enabled = True
    enable(mon, "announcement")
    assert tick(mon)["queued"] == 1
    s = schedule(mon, "announcement")
    nxt = datetime.fromisoformat(s["next_run_at"]).astimezone(KST)
    assert (nxt.hour, nxt.minute) == (5, 0) and timedelta(0) < nxt - datetime.now(UTC) <= timedelta(days=1)
    assert s["last_run_at"] and s["last_success_at"] and s["last_error"] is None
    for _ in range(3):                                                    # the scheduler keeps calling: nothing more
        assert tick(mon)["queued"] == 0
    assert len(tasks_of(mon, "announcement")) == 1
    candidates = notes(mon, "discovery_candidates")
    assert len(candidates) == 1 and "3 new" in candidates[0]["title"] and "Nothing is published" in candidates[0]["message"]


def test_several_due_desks_are_queued_in_their_korea_time_order(mon):
    mon.settings.agent_schedules_enabled = True
    mon.settings.job_execution = "worker"                     # stay queued: the order is what is tested
    mon.app.state.services.jobs.kick = lambda: None
    for agent_id, minutes in (("topik", 5), ("announcement", 90), ("career", 60)):
        enable(mon, agent_id, due_minutes_ago=minutes)
    assert tick(mon)["queued"] == 3
    order = [t["agent_id"] for t in sorted(mon.store.select("agent_tasks")[0], key=lambda t: t["created_at"])]
    assert order == ["announcement", "career", "topik"]
    assert tick(mon)["active"] == 3                               # the scheduler keeps the instance awake meanwhile


def test_a_missed_slot_runs_once_after_downtime_and_stays_on_its_slot(mon):
    mon.settings.agent_schedules_enabled = True
    s = enable(mon, "announcement", due_minutes_ago=None)
    planned = (datetime.now(UTC) - timedelta(days=3, hours=2)).astimezone(KST).replace(hour=5, minute=0, second=0, microsecond=0)
    mon.store.update("agent_schedules", {"next_run_at": planned.astimezone(UTC).isoformat()}, {"id": s["id"]})
    assert tick(mon)["queued"] == 1
    s = schedule(mon, "announcement")
    assert s["state"]["missed_slots"] >= 2 and s["state"]["late_minutes"] >= 3 * 24 * 60
    nxt = datetime.fromisoformat(s["next_run_at"]).astimezone(KST)
    assert (nxt.hour, nxt.minute) == (5, 0) and nxt > datetime.now(UTC)
    assert tick(mon)["queued"] == 0 and len(tasks_of(mon, "announcement")) == 1     # never caught up twice
    view = mon.client.get("/api/v1/admin/monitoring", headers=mon.auth("admin")).json()
    robo = next(d for d in view["desks"] if d["agent_id"] == "announcement")
    assert robo["schedule"]["missed_slots"] >= 2 and robo["schedule"]["late_minutes"] >= 4320


# ======================================================================== duplicates, restarts
def test_duplicate_scheduler_calls_never_start_a_second_check(mon):
    svc = mon.app.state.services
    mon.settings.agent_schedules_enabled = True
    mon.settings.job_execution = "worker"
    svc.jobs.kick = lambda: None
    s = enable(mon, "announcement")
    stale = dict(s)                                               # what a second, simultaneous call had read
    assert svc.agents.run_due_schedules()["queued"] == 1
    # the second call claims with the row it read: the compare-and-set on updated_at fails, nothing is queued
    svc.agents._schedules = lambda: [stale]                       # type: ignore[method-assign]
    assert svc.agents.run_due_schedules()["queued"] == 0
    del svc.agents._schedules
    # and if it got through anyway, the desk's one-check index (migration 0020) refuses a second queued check
    mon.store.update("agent_schedules", {"next_run_at": (datetime.now(UTC) - timedelta(minutes=1)).isoformat()}, {"id": s["id"]})
    svc.agents.run_due_schedules()
    assert len(tasks_of(mon, "announcement")) == 1
    r = mon.client.post("/api/v1/agents/announcement/tasks", json=dict(task_type="announcement_discovery"), headers=mon.auth("admin"))
    assert r.status_code == 409 and r.json()["error"]["code"] == "check_running"


def test_a_restart_during_a_scheduled_check_resumes_it_without_duplicates(mon):
    svc = mon.app.state.services
    mon.settings.agent_schedules_enabled = True
    mon.settings.job_execution = "worker"
    svc.jobs.kick = lambda: None
    enable(mon, "announcement")
    svc.agents.run_due_schedules()
    t = svc.agents.claim("worker-before-restart", 300)
    assert t is not None
    # the old process had already stored the notices when Render restarted it (no heartbeat since)
    svc.discovery.check_sources("announcement", scheduled=True)
    old = (datetime.now(UTC) - timedelta(minutes=20)).isoformat()
    mon.store.update("agent_tasks", dict(heartbeat_at=old, started_at=old), {"id": t["id"]})
    mon.store.update("discovery_sources", {"last_success_at": None}, {})        # due again for the retry
    assert svc.jobs.run_agent_task_once() is True                                # the new process re-queues and runs it
    done = next(x for x in tasks_of(mon, "announcement") if x["id"] == t["id"])
    assert done["status"] == "completed" and done["attempts"] == 2
    assert len(mon.store.select("discovered_items")[0]) == 3                     # one row per notice
    msg = notes(mon, "discovery_candidates")
    assert len(msg) == 1 and "3 new" in msg[0]["title"]                           # the admins still hear about them


# ======================================================================== emergency stop, pause
def test_the_emergency_stop_halts_automatic_checks_but_not_manual_ones(mon):
    svc = mon.app.state.services
    mon.settings.agent_schedules_enabled = True
    mon.settings.job_execution = "worker"
    svc.jobs.kick = lambda: None
    enable(mon, "announcement")
    svc.agents.run_due_schedules()                                # a scheduled check waits in the queue
    url = "/api/v1/admin/monitoring/stop"
    assert mon.client.put(url, json={"stopped": True}, headers=mon.auth("student")).status_code == 403
    r = mon.client.put(url, json={"stopped": True, "note": "site asked us to pause"}, headers=mon.auth("admin"))
    assert r.status_code == 200 and r.json()["stopped"] is True
    svc.runtime_flags._cache.clear()
    assert svc.jobs.run_agent_task_once() is True
    t = tasks_of(mon, "announcement")[0]
    assert t["status"] == "cancelled" and t["error_code"] == "monitoring_stopped" and mon.store.select("discovered_items")[0] == []
    enable(mon, "scholarship")
    out = tick(mon)
    assert out["stopped"] is True and out["queued"] == 0 and out["next_due_in_minutes"] is None
    # an administrator can still check by hand
    mon.settings.job_execution = "inline"
    r = mon.client.post("/api/v1/agents/announcement/tasks", json=dict(task_type="announcement_discovery"), headers=mon.auth("admin"))
    assert r.status_code == 201
    assert any(a["action"] == "monitoring.stop" for a in mon.store.select("audit_log")[0])
    mon.client.put(url, json={"stopped": False}, headers=mon.auth("admin"))
    svc.runtime_flags._cache.clear()
    assert tick(mon)["stopped"] is False
    # the environment switch works without the admin switch (and the admin cannot override it)
    mon.settings.monitoring_stop = True
    view = mon.client.get("/api/v1/admin/monitoring", headers=mon.auth("admin")).json()
    assert view["stop"]["stopped"] is True and view["stop"]["from_env"] is True
    assert all(d["schedule"]["state"] in ("stopped", "disabled") for d in view["desks"])


def test_a_paused_desk_is_skipped_and_shown_as_paused(mon):
    mon.settings.agent_schedules_enabled = True
    enable(mon, "announcement")
    mon.client.put("/api/v1/admin/agent-operations/agents/announcement", json={"paused": True}, headers=mon.auth("admin"))
    assert tick(mon)["queued"] == 0
    view = mon.client.get("/api/v1/admin/monitoring", headers=mon.auth("admin")).json()
    robo = next(d for d in view["desks"] if d["agent_id"] == "announcement")
    assert robo["paused"] is True and robo["schedule"]["state"] == "paused"
    mon.client.put("/api/v1/admin/agent-operations/agents/announcement", json={"paused": False}, headers=mon.auth("admin"))
    assert tick(mon)["queued"] == 1


# ======================================================================== source behaviour
def test_manual_check_now_and_an_unchanged_source(mon):
    r = mon.client.post("/api/v1/agents/announcement/tasks", json=dict(task_type="announcement_discovery"), headers=mon.auth("admin"))
    assert r.status_code == 201
    first = mon.client.get(f"/api/v1/agent-tasks/{r.json()['id']}", headers=mon.auth("admin")).json()
    assert first["status"] == "completed" and first["output"]["new_count"] == 3
    assert notes(mon, "discovery_candidates") == []               # manual checks show their result in the office
    # the next day: the same notices -> unchanged, no candidates, no notification
    mon.settings.agent_schedules_enabled = True
    mon.store.update("discovery_sources", {"last_success_at": (datetime.now(UTC) - timedelta(hours=25)).isoformat(),
                                           "last_checked_at": (datetime.now(UTC) - timedelta(hours=25)).isoformat()}, {})
    enable(mon, "announcement")
    tick(mon)
    t = next(x for x in tasks_of(mon, "announcement") if x["requested_by"] is None)
    assert t["output"]["new_count"] == 0 and t["output"]["updated_count"] == 0
    assert {i["change"] for i in mon.store.select("discovered_items")[0]} == {"unchanged"}
    assert notes(mon, "discovery_candidates") == []


def test_a_source_checked_recently_is_not_fetched_again_and_the_interval_is_per_source(mon):
    svc = mon.app.state.services.discovery
    src = svc.list_sources("announcement")[0]
    svc.check_sources("announcement", scheduled=True)
    before = len(mon.requests)
    out = svc.check_sources("announcement", scheduled=True)              # a catch-up run soon after: not due
    assert out["sources_total"] == 0 and out["skipped"][0]["reason"] == "not_due" and len(mon.requests) == before
    r = mon.client.patch(f"/api/v1/admin/discovery/sources/{src['id']}", json={"config": {"max_items": 3, "min_interval_hours": 2}},
                         headers=mon.auth("admin"))
    assert r.status_code == 200 and r.json()["config"]["min_interval_hours"] == 2
    bad = mon.client.patch(f"/api/v1/admin/discovery/sources/{src['id']}", json={"config": {"min_interval_hours": "x"}},
                           headers=mon.auth("admin"))
    assert bad.status_code == 422
    mon.store.update("discovery_sources", {"last_success_at": (datetime.now(UTC) - timedelta(hours=3)).isoformat()}, {"id": src["id"]})
    assert svc.check_sources("announcement", scheduled=True)["sources_total"] == 1      # 3 h > its own 2 h


def test_new_and_changed_announcements_become_candidates_and_a_dismissed_one_comes_back(mon):
    svc = mon.app.state.services.discovery
    svc.check_sources("announcement", scheduled=True)
    items = {i["title"]: i for i in mon.store.select("discovered_items")[0]}
    assert {i["status"] for i in items.values()} == {"candidate"} and {i["change"] for i in items.values()} == {"new"}
    dorm = next(i for t, i in items.items() if "짐 보관" in t)
    mon.client.post(f"/api/v1/admin/discovery/items/{dorm['id']}/dismiss", headers=mon.auth("admin"), json={})
    # the office edits the notice (new deadline) and posts a new one
    changed = dict(NOTICES)
    t, d, _b = NOTICES[6803]
    changed[6803] = (t, d, "<p>방학 중 짐 보관 신청: 2026. 12. 20. 까지 생활관 행정실</p>")
    changed = {6804: ("[TOPIK] 제110회 한국어능력시험 접수 안내", d, "<p>접수 기간: 2026. 12. 1. ~ 2026. 12. 8.</p>"),
               **changed}                                        # boards list the newest notice first
    mon.store.update("discovery_sources", {"config": {"max_items": 4}}, {})
    board(mon, changed)
    mon.store.update("discovery_sources", {"last_success_at": None}, {})
    out = svc.check_sources("announcement", scheduled=True)
    assert out["new"] == 1 and out["updated"] == 1
    again = next(i for i in mon.store.select("discovered_items")[0] if i["id"] == dorm["id"])
    assert again["change"] == "updated" and again["status"] == "candidate" and again["previous_hash"]


def test_an_unavailable_source_is_retried_once_then_backs_off_while_the_others_continue(mon):
    svc = mon.app.state.services.discovery
    other = admin_source(mon, agent_id="announcement", name="SCH admissions", url="https://sgee.sch.ac.kr/notice/notice01.php?table_name=noti_school&loc_mnu=2")
    calls = []

    def down(req):  # type: ignore[no-untyped-def]
        calls.append(1)
        return httpx.Response(503, text="maintenance")
    mon.pages[other["url"]] = down
    out = svc.check_sources("announcement", scheduled=True)
    by = {r["name"]: r for r in out["sources"]}
    assert by["SCH admissions"]["status"] == "failed" and by["SCH admissions"]["error"] == "http_503" and len(calls) == 2
    assert by["SCH international notices"]["status"] == "ok" and by["SCH international notices"]["new"] == 3
    row = svc.get_source(other["id"])
    assert row["consecutive_failures"] == 1 and row["last_status"] == "failed"
    out = svc.check_sources("announcement", scheduled=True)              # an hour of back-off: not asked again
    assert {x["reason"] for x in out["skipped"] if x["id"] == other["id"]} == {"backing_off"} and len(calls) == 2


def test_robots_refusals_are_never_retried_automatically_and_429_only_backs_off(mon):
    svc = mon.app.state.services.discovery
    src = svc.list_sources("announcement")[0]
    mon.page("https://sgee.sch.ac.kr/robots.txt", "User-agent: *\nDisallow: /", "text/plain")
    mon.app.state.services.ingestion.fetcher._robots.clear()
    out = svc.check_sources("announcement", scheduled=True)
    assert out["sources"][0]["status"] == "blocked" and out["sources"][0]["error"] == "robots_disallowed"
    mon.store.update("discovery_sources", {"last_checked_at": (datetime.now(UTC) - timedelta(days=3)).isoformat()}, {"id": src["id"]})
    out = svc.check_sources("announcement", scheduled=True)
    assert out["sources_total"] == 0 and out["skipped"][0]["reason"] == "refused_by_site"
    alert = notes(mon, "discovery_source_failing")[-1]
    assert alert["severity"] == "error" and "not retried automatically" in alert["message"]
    # an admin resets it after the site allows access again
    del mon.pages["https://sgee.sch.ac.kr/robots.txt"]
    mon.app.state.services.ingestion.fetcher._robots.clear()
    mon.client.patch(f"/api/v1/admin/discovery/sources/{src['id']}", json={"reset_failures": True}, headers=mon.auth("admin"))
    assert svc.check_sources("announcement", scheduled=True)["sources"][0]["status"] == "ok"
    # HTTP 429 (slow down): backs off, and is tried again later
    mon.pages[src["url"]] = lambda req: httpx.Response(429, text="slow down")
    mon.store.update("discovery_sources", {"last_success_at": None}, {"id": src["id"]})
    assert svc.check_sources("announcement", scheduled=True)["sources"][0]["status"] == "blocked"
    mon.store.update("discovery_sources", {"last_checked_at": (datetime.now(UTC) - timedelta(hours=2)).isoformat()}, {"id": src["id"]})
    assert svc.check_sources("announcement", scheduled=True)["sources_total"] == 1


def test_two_desks_watching_the_same_page_fetch_it_once(mon):
    svc = mon.app.state.services.discovery
    admin_source(mon, agent_id="events", name="SCH notices (events desk)")          # the same board, Mia's desk
    svc.check_sources("announcement", scheduled=True)                                 # Robo, 05:00
    before = len(mon.requests)
    out = svc.check_sources("events", scheduled=True)                                 # Mia, 05:45
    assert out["sources_total"] == 0 and out["skipped"][0]["reason"] == "shared" and len(mon.requests) == before
    mia = svc.list_sources("events")[0]
    assert mia["last_success_at"] == svc.list_sources("announcement")[0]["last_success_at"]
    assert len(mon.store.select("discovered_items")[0]) == 3                         # one row per notice for both desks


# ======================================================================== expiry, review, permissions
def test_expiry_follows_verified_deadlines_only(mon):
    from app.services.discovery.extract import analyse, effective_open_status

    today = date.today()
    passed = (today - timedelta(days=3)).isoformat()
    f = analyse("[장학] 성적우수 장학금 신청", f"신청 마감: {passed.replace('-', '. ')}. 까지", published_on=(today - timedelta(days=20)).isoformat(),
                today=today - timedelta(days=10))
    assert f["open_status"] == "open"                                              # open when it was crawled ...
    assert effective_open_status("open", f, today) == ("closed", "deadline_passed")  # ... closed today, without a crawl
    guess = analyse("[모집] 겨울 캠프 (~1/5)", "많은 참여 바랍니다.", published_on=None, today=today)
    assert effective_open_status(guess["open_status"], guess, today)[0] == "unknown"   # never closed on a guessed year


def test_candidates_wait_for_review_and_cannot_be_published_by_students(mon):
    mon.settings.agent_schedules_enabled = True
    enable(mon, "announcement")
    tick(mon)
    item = mon.store.select("discovered_items")[0][0]
    assert item["status"] == "candidate" and mon.store.select("knowledge_sources")[0] == []
    assert mon.client.get("/api/v1/knowledge/documents").json()["total"] == 0          # nothing reached students
    for role in ("student", "supporter"):
        h = mon.auth(role)
        assert mon.client.post(f"/api/v1/admin/discovery/items/{item['id']}/send-to-review", headers=h).status_code == 403
        assert mon.client.post(f"/api/v1/admin/discovery/items/{item['id']}/dismiss", headers=h, json={}).status_code == 403
        assert mon.client.get("/api/v1/admin/monitoring", headers=h).status_code == 403
        assert mon.client.put("/api/v1/admin/monitoring/stop", headers=h, json={"stopped": True}).status_code == 403
        s = schedule(mon, "scholarship")
        assert mon.client.patch(f"/api/v1/admin/agent-schedules/{s['id']}", json={"enabled": True}, headers=h).status_code == 403
        r = mon.client.post("/api/v1/agents/announcement/tasks", json=dict(task_type="announcement_discovery"), headers=h)
        assert r.status_code == 403
    s = schedule(mon, "announcement")
    assert mon.client.patch(f"/api/v1/admin/agent-schedules/{s['id']}", json={"params": {"review": "none"}},
                            headers=mon.auth("admin")).status_code == 422
    student = mon.client.post("/api/v1/agents/scholarship/tools", json={"tool": "opportunity_search", "params": {}},
                              headers=mon.auth("student")).json()
    assert all(i.get("review_status") is None for i in student["result"]["items"])
    assert not any(i["id"] == item["id"] for i in student["result"]["items"])         # unreviewed: not shown
    assert mon.store.select("knowledge_sources")[0] == []


def test_the_scheduler_hook_needs_the_secret_and_returns_counts_only(mon):
    assert mon.client.post("/api/v1/internal/monitoring/tick").status_code == 403
    assert mon.client.post("/api/v1/internal/monitoring/tick", headers={"X-Cron-Secret": "wrong"}).status_code == 403
    mon.settings.cron_secret = ""
    assert mon.client.post("/api/v1/internal/monitoring/tick", headers={"X-Cron-Secret": SECRET}).status_code == 404
    mon.settings.cron_secret = SECRET
    mon.settings.agent_schedules_enabled = True
    enable(mon, "announcement", due_minutes_ago=None)
    out = tick(mon)
    assert set(out) == {"enabled", "stopped", "queued", "postponed", "active", "next_due_in_minutes"}
    assert all(isinstance(v, (bool, int)) or v is None for v in out.values())
    assert 0 <= out["next_due_in_minutes"] <= 24 * 60


# ======================================================================== AI cost control
class FakeLLM:
    enabled = True

    def __init__(self, error: str | None = None):
        self.error, self.calls = error, []

    def complete(self, system, prompt, **kw):  # type: ignore[no-untyped-def]
        self.calls.append(kw.get("purpose"))
        if self.error:
            raise LLMError(self.error, "quota exhausted", transient=True)
        return LLMResult(text="Summary.", provider="gemini", model="gemini-test", input_tokens=900, output_tokens=120)


def long_notices() -> dict[int, tuple[str, str, str]]:
    body = "<p>" + ("장학금 신청 자격과 제출 서류 안내입니다. " * 80) + "</p>"
    return {no: (t, d, b + body) for no, (t, d, b) in NOTICES.items()}


def test_ai_summaries_only_for_new_long_items_capped_logged_and_never_paid_twice(mon):
    svc = mon.app.state.services.discovery
    board(mon, long_notices())
    llm = svc.llm = FakeLLM()
    mon.settings.discovery_max_summaries_per_check = 2
    out = svc.check_sources("announcement", scheduled=True, summarize=True)
    assert llm.calls == ["discovery_summary", "discovery_summary"]                       # capped per check
    assert len(out["ai_calls"]) == 2 and all(c["reason"].startswith("new item") and c["model"] == "gemini-test" for c in out["ai_calls"])
    summarised = [i for i in mon.store.select("discovered_items")[0] if (i["extracted"] or {}).get("summary")]
    assert len(summarised) == 2 and summarised[0]["extracted"]["summary"]["label"] == "ai_generated"
    mon.store.update("discovery_sources", {"last_success_at": None}, {})
    svc.check_sources("announcement", scheduled=True, summarize=True)                    # unchanged pages: no AI call
    assert len(llm.calls) == 2


def test_an_exhausted_gemini_quota_does_not_stop_the_check(mon):
    mon.settings.agent_schedules_enabled = True
    svc = mon.app.state.services
    board(mon, long_notices())
    llm = svc.discovery.llm = FakeLLM(error="llm_quota")
    s = enable(mon, "announcement")
    mon.client.patch(f"/api/v1/admin/agent-schedules/{s['id']}", json={"params": {"summarize_new": True}}, headers=mon.auth("admin"))
    mon.store.update("agent_schedules", {"next_run_at": (datetime.now(UTC) - timedelta(minutes=1)).isoformat()}, {"id": s["id"]})
    tick(mon)
    t = tasks_of(mon, "announcement")[0]
    assert t["status"] == "completed" and t["output"]["new_count"] == 3
    assert len(llm.calls) == 1                                    # quota exhausted: no further attempt in this check
    assert t["output"]["ai_calls"][0]["ok"] is False and t["output"]["ai_calls"][0]["error"] == "llm_quota"
    assert all(not (i["extracted"] or {}).get("summary") for i in mon.store.select("discovered_items")[0])


# ======================================================================== admin overview
def test_the_admin_overview_shows_every_monitoring_desk(mon):
    mon.settings.agent_schedules_enabled = True
    enable(mon, "announcement")
    tick(mon)
    view = mon.client.get("/api/v1/admin/monitoring", headers=mon.auth("admin")).json()
    assert view["timezone"] == "Asia/Seoul" and view["server_switch"] is True and view["scheduler_last_call_at"]
    assert [d["agent_id"] for d in view["desks"]] == ["announcement", "scholarship", "career", "events", "immigration",
                                                      "academic", "topik"]
    robo = view["desks"][0]
    assert robo["schedule"]["state"] == "active" and robo["schedule"]["time_kst"] == "05:00" and robo["schedule"]["next_run_at"]
    assert robo["sources"]["total"] == 1 and robo["sources"]["last_success_at"]
    assert robo["items"] == dict(new_7d=3, changed_7d=0, awaiting_review=3)
    assert robo["last_check"]["status"] == "completed" and robo["last_check"]["scheduled"] is True
    assert robo["last_check"]["new_count"] == 3 and robo["running"] is None
    leo = view["desks"][1]
    assert leo["schedule"]["state"] == "disabled" and leo["sources"]["total"] == 0
    assert {r["agent_id"] for r in view["reuse"]} == {"reception", "supporter-ko", "supporter-en", "supporter-id",
                                                      "supporter-vi", "supporter-zh", "support-coordinator"}
    desk = mon.client.get("/api/v1/agents/announcement/monitoring", headers=mon.auth("admin")).json()
    assert desk["new_7d"] == 3 and desk["last_check"]["new_count"] == 3 and desk["monitoring_stop"]["stopped"] is False
    public = mon.client.get("/api/v1/agents/announcement/monitoring").json()
    assert "new_7d" not in public and "monitoring_stop" not in public
    assert next(s for s in public["schedules"] if s["task_type"] == "announcement_discovery")["time_kst"] == "05:00"
    _ = Query
