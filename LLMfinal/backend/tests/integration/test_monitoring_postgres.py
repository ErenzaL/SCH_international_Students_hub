"""Automatic monitoring against the REAL database (PostgREST + PostgreSQL + migrations up to 0020): the scheduler hook
queues a due desk once, the compare-and-set claim works through PostgREST, the one-check-per-desk index refuses a second
check, the emergency stop is stored in app_runtime_flags, and the admin overview reads everything. Pages come from a
mock transport (no network). Skipped unless the integration environment is configured."""
from __future__ import annotations

import uuid
from datetime import UTC, date, datetime, timedelta, timezone

import pytest

from app.core.errors import DuplicateError
from tests.integration.test_postgres_integration import IT, PSQL, REST, sql
from tests.test_phase2 import board_html, notice_html

pytestmark = pytest.mark.skipif(not (REST and PSQL), reason="set SCH_IT_REST_URL and SCH_IT_PSQL to run")
TAG = uuid.uuid4().hex[:6]
TABLE = f"noti_mon{TAG}"
LIST = f"https://sgee.sch.ac.kr/notice/notice01.php?table_name={TABLE}"
KST = timezone(timedelta(hours=9))
SECRET = "it-cron-secret-value"


def notice(no: int) -> str:
    return f"https://sgee.sch.ac.kr/notice/notice01.php?admin_mode=read&no={no}&table_name={TABLE}"


@pytest.fixture(scope="module")
def it() -> IT:
    if sql("select count(*) from pg_indexes where indexname = 'agent_tasks_one_check_per_desk_uidx'") == "0":
        pytest.skip("migration 0020 is not applied")
    it = IT()
    it.settings.board_request_delay_seconds = 0
    it.settings.cron_secret = SECRET
    it.settings.discovery_retry_seconds = 0
    it.app.state.services.discovery.connectors.delay = 0
    posted = (date.today() - timedelta(days=1)).isoformat()
    rows = [(7001, f"[장학] 성적우수 장학금 안내 {TAG}", posted, False), (7002, f"[행사] 겨울 문화체험 안내 {TAG}", posted, False)]
    it.pages[LIST] = board_html(rows).replace("table_name=noti_fore", f"table_name={TABLE}").encode()
    for no, title, _d, _p in rows:
        it.pages[notice(no)] = notice_html(title, posted.replace("-", "."), "<p>대상: 외국인 유학생</p>").encode()
    yield it
    sql("update public.agent_schedules set enabled = false, next_run_at = null where agent_id = 'announcement'")
    if sql("select count(*) from information_schema.tables where table_name = 'app_runtime_flags'") == "1":
        sql("delete from public.app_runtime_flags where key in ('monitoring_stop', 'monitoring_last_tick')")
    sql("update public.agent_tasks set status = 'cancelled' where status in ('queued', 'running') and task_type like '%_discovery'")


def robo(it: IT) -> dict:  # type: ignore[type-arg]
    return next(s for s in it.app.state.services.agents._schedules()
                if s["agent_id"] == "announcement" and s["task_type"] == "announcement_discovery")


def test_0020_plan_is_stored_daily_and_disabled(it: IT):
    out = sql("select string_agg(agent_id || '=' || (params->>'time_kst') || '/' || interval_minutes || '/' || enabled, ',' "
              "order by params->>'time_kst') from public.agent_schedules where params ? 'time_kst'")
    assert out.startswith("announcement=05:00/1440/false,scholarship=05:10/1440/false")
    assert out.count("/1440/") == 7


def test_the_scheduler_hook_runs_a_due_desk_once_and_keeps_its_korea_time_slot(it: IT):
    a = it.auth("admin")
    sql("update public.agent_tasks set status = 'cancelled' where status in ('queued', 'running') and task_type like '%_discovery'")
    r = it.client.post("/api/v1/admin/discovery/sources", headers=a, json=dict(
        agent_id="announcement", name=f"Monitoring IT {TAG}", kind="sch_board", url=LIST, config={"max_items": 2}))
    assert r.status_code == 201, r.text
    src = r.json()
    s = robo(it)
    r = it.client.patch(f"/api/v1/admin/agent-schedules/{s['id']}", headers=a,
                        json={"enabled": True, "params": {"source_ids": [src["id"]]}})
    assert r.status_code == 200, r.text
    slot = datetime.fromisoformat(r.json()["next_run_at"]).astimezone(KST)
    assert (slot.hour, slot.minute) == (5, 0)
    it.settings.agent_schedules_enabled = True
    try:
        sql(f"update public.agent_schedules set next_run_at = now() - interval '2 minutes' where id = '{s['id']}'")
        hook = lambda: it.client.post("/api/v1/internal/monitoring/tick", headers={"X-Cron-Secret": SECRET})  # noqa: E731
        out = hook()
        assert out.status_code == 202 and out.json()["queued"] == 1, out.text
        assert hook().json()["queued"] == 0                                         # the next call queues nothing
        status = sql(f"select status || ':' || (output->>'new_count') from public.agent_tasks where schedule_id = '{s['id']}' "
                     "order by created_at desc limit 1")
        assert status == "completed:2"
        row = robo(it)
        nxt = datetime.fromisoformat(row["next_run_at"]).astimezone(KST)
        assert (nxt.hour, nxt.minute) == (5, 0) and nxt > datetime.now(UTC) and row["state"]["missed_slots"] == 0
        assert sql(f"select count(*) from public.discovered_items where source_id = '{src['id']}'") == "2"
        assert sql("select count(*) from public.admin_notifications where kind = 'discovery_candidates' "
                   "and created_at > now() - interval '5 minutes'") >= "1"
        # the admin overview reads all of it from the real database
        view = it.client.get("/api/v1/admin/monitoring", headers=a).json()
        desk = next(d for d in view["desks"] if d["agent_id"] == "announcement")
        assert desk["schedule"]["state"] == "active" and desk["last_check"]["new_count"] == 2
        assert desk["items"]["awaiting_review"] >= 2
        if sql("select count(*) from information_schema.tables where table_name = 'app_runtime_flags'") == "1":
            assert view["scheduler_last_call_at"]           # recorded with migration 0018
    finally:
        it.settings.agent_schedules_enabled = False
        it.client.delete(f"/api/v1/admin/discovery/sources/{src['id']}", headers=a)


def test_compare_and_set_claim_and_one_check_per_desk_through_postgrest(it: IT):
    svc = it.app.state.services
    sql("update public.agent_tasks set status = 'cancelled' where status in ('queued', 'running') and task_type like '%_discovery'")
    it.settings.agent_schedules_enabled = True
    it.settings.job_execution = "worker"                   # stay queued
    kick, svc.jobs.kick = svc.jobs.kick, lambda: None
    try:
        sql("update public.agent_schedules set enabled = true, next_run_at = now() - interval '1 minute' "
            "where agent_id = 'announcement' and task_type = 'announcement_discovery'")
        stale = robo(it)
        assert svc.agents.run_due_schedules(monitoring_only=True)["queued"] == 1
        sql("update public.agent_schedules set next_run_at = now() - interval '1 minute' "
            "where agent_id = 'announcement' and task_type = 'announcement_discovery'")
        svc.agents._schedules = lambda: [stale]               # type: ignore[method-assign]   # a second, simultaneous call
        assert svc.agents.run_due_schedules(monitoring_only=True)["queued"] == 0
        del svc.agents._schedules
        with pytest.raises(DuplicateError):                    # the unique index of 0020 itself
            it.store.insert("agent_tasks", dict(agent_id="announcement", task_type="announcement_discovery", status="queued"))
        r = it.client.post("/api/v1/agents/announcement/tasks", json=dict(task_type="announcement_discovery"), headers=it.auth("admin"))
        assert r.status_code == 409 and r.json()["error"]["code"] == "check_running"
        assert sql("select count(*) from public.agent_tasks where agent_id = 'announcement' and status = 'queued' "
                   "and task_type = 'announcement_discovery'") == "1"
    finally:
        svc.jobs.kick = kick
        it.settings.job_execution = "inline"
        it.settings.agent_schedules_enabled = False
        sql("update public.agent_tasks set status = 'cancelled' where status in ('queued', 'running') and task_type like '%_discovery'")
        sql("update public.agent_schedules set enabled = false where agent_id = 'announcement'")


def test_the_emergency_stop_is_stored_in_runtime_flags(it: IT):
    if sql("select count(*) from information_schema.tables where table_name = 'app_runtime_flags'") == "0":
        pytest.skip("migration 0018 is not applied (MONITORING_STOP on the server is the switch then)")
    svc = it.app.state.services
    a = it.auth("admin")
    r = it.client.put("/api/v1/admin/monitoring/stop", headers=a, json={"stopped": True, "note": "integration test"})
    assert r.status_code == 200 and r.json()["stopped"] is True
    assert sql("select value->>'stopped' from public.app_runtime_flags where key = 'monitoring_stop'") == "true"
    assert sql("select count(*) from public.audit_log where action = 'monitoring.stop'") >= "1"
    svc.runtime_flags._cache.clear()
    it.settings.agent_schedules_enabled = True
    try:
        out = it.client.post("/api/v1/internal/monitoring/tick", headers={"X-Cron-Secret": SECRET}).json()
        assert out["stopped"] is True and out["queued"] == 0
    finally:
        it.settings.agent_schedules_enabled = False
        it.client.put("/api/v1/admin/monitoring/stop", headers=a, json={"stopped": False})
    assert it.client.put("/api/v1/admin/monitoring/stop", headers=it.auth("student"), json={"stopped": True}).status_code == 403


@pytest.fixture(scope="module")
def any_it() -> IT:
    it = IT()
    it.settings.cron_secret = SECRET
    return it


def test_monitoring_works_on_any_schema_without_the_optional_migrations(any_it: IT):
    """Production may still be at 0015: the overview, the desk status, the hook and the stop must not fail there."""
    it, a = any_it, any_it.auth("admin")
    view = it.client.get("/api/v1/admin/monitoring", headers=a)
    assert view.status_code == 200, view.text
    assert [d["agent_id"] for d in view.json()["desks"]][:2] == ["announcement", "scholarship"]
    assert it.client.get("/api/v1/agents/announcement/monitoring", headers=a).status_code == 200
    out = it.client.post("/api/v1/internal/monitoring/tick", headers={"X-Cron-Secret": SECRET})
    assert out.status_code == 202 and out.json()["enabled"] is False
    has_flags = sql("select count(*) from information_schema.tables where table_name = 'app_runtime_flags'") == "1"
    r = it.client.put("/api/v1/admin/monitoring/stop", headers=a, json={"stopped": False})
    assert r.status_code == (200 if has_flags else 409), r.text
    if not has_flags:
        assert r.json()["error"]["code"] == "migration_missing"
        it.settings.monitoring_stop = True          # the environment switch still works
        try:
            assert it.client.get("/api/v1/admin/monitoring", headers=a).json()["stop"]["stopped"] is True
        finally:
            it.settings.monitoring_stop = False
