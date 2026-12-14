"""In-memory Store that mirrors the SQL schema/semantics (constraints + RPC functions).

Used by unit tests and scripts/demo_pipeline.py. It is a *test double*: the API never
falls back to it when Supabase is unconfigured (that returns 503 instead).
Keep behaviour in sync with supabase/migrations/*.sql.
"""
from __future__ import annotations

import copy
import math
import re
import threading
import uuid
from datetime import UTC, datetime, timedelta
from typing import Any

from app.core.errors import DuplicateError, Forbidden, InvalidState, NotFound, ValidationFailed
from app.repositories.base import FileStorage, Query, Row

TABLES = (
    "categories", "profiles", "supporter_languages", "knowledge_sources", "source_documents",
    "document_versions", "document_chunks", "ingestion_jobs", "audit_log", "announcements",
    "announcement_translations", "ingestion_events", "allowed_source_domains", "admin_notifications",
    "notification_reads", "support_agent_status", "ai_conversations", "ai_messages", "support_tickets",
    "support_ticket_messages", "support_ticket_assignments", "user_notifications", "translation_revisions",
    "document_suppressions", "document_translations", "document_translation_revisions",
    "agent_tasks", "agent_task_events", "agent_schedules", "discovery_sources", "discovered_items", "gpu_workers", "agent_controls",
    "llm_daily_counters", "llm_usage_daily", "app_runtime_flags",
)
NO_ID = {"llm_daily_counters", "llm_usage_daily", "app_runtime_flags", "agent_task_events", "categories", "profiles", "supporter_languages", "audit_log", "ingestion_events", "allowed_source_domains",
         "admin_notifications", "notification_reads", "support_agent_status", "support_ticket_assignments",
         "user_notifications", "translation_revisions", "document_suppressions", "document_translation_revisions"}
SEQ_ID = {"agent_task_events", "audit_log", "ingestion_events", "admin_notifications", "support_ticket_assignments", "user_notifications",
          "translation_revisions", "document_suppressions", "document_translation_revisions"}
HAS_UPDATED_AT = {"agent_controls", "agent_tasks", "agent_schedules", "discovery_sources", "discovered_items", "knowledge_sources", "source_documents", "announcements", "announcement_translations",
                  "ai_conversations", "support_tickets", "profiles", "document_translations"}


def now_iso() -> str:
    return datetime.now(UTC).isoformat()


def _cos(a: list[float], b: list[float]) -> float:
    dot = sum(x * y for x, y in zip(a, b, strict=False))
    na = math.sqrt(sum(x * x for x in a)) or 1.0
    nb = math.sqrt(sum(y * y for y in b)) or 1.0
    return dot / (na * nb)


class MemoryStore:
    def __init__(self) -> None:
        self.t: dict[str, list[Row]] = {name: [] for name in TABLES}
        self._lock = threading.RLock()
        self._audit_seq = 0

    # ------------------------------------------------------------------ utils
    def _defaults(self, table: str, row: Row) -> Row:
        r = copy.deepcopy(row)
        if table not in NO_ID:
            r.setdefault("id", str(uuid.uuid4()))
        elif table in SEQ_ID and "id" not in r:
            self._audit_seq += 1
            r["id"] = self._audit_seq
        d: dict[str, Any] = {
            "knowledge_sources": dict(status="registered", sync_frequency="manual", is_active=True, is_test_data=False,
                                      language="ko", original_url=None, last_checked_at=None, last_ingestion_result=None,
                                      created_by=None, config={}, stale_after_days=None, last_success_at=None,
                                      last_change_at=None, archived_at=None, archived_by=None, archive_reason=None),
            "source_documents": dict(is_canceled=False, document_type="webpage", language="ko", current_version_id=None,
                                     canonical_url=None, external_id=None, canceled_at=None, canceled_reason=None,
                                     metadata={}, archived_at=None, archived_by=None, archive_reason=None,
                                     canceled_by=None),
            "document_suppressions": dict(canonical_url=None, external_id=None, title=None, reason=None,
                                          suppressed_by=None),
            "document_versions": dict(verification_status="pending_review", was_approved=False, fetched_at=now_iso(),
                                      source_published_at=None, valid_from=None, valid_until=None, approved_by=None,
                                      approved_at=None, rejected_by=None, rejected_at=None, rejected_reason=None,
                                      created_by=None, raw_text=None, structured_data={}, extraction_meta={},
                                      original_file=None, edited_by=None, edited_at=None, review_note=None,
                                      submitted_at=None, indexing_status="not_indexed", indexed_at=None,
                                      indexing_error=None, activation_requested_by=None, activation_requested_at=None,
                                      activation_note=None),
            "document_chunks": dict(chunk_strategy="v1", embedding=None, embedding_model=None, heading=None,
                                    token_count=None, page_start=None, page_end=None),
            "ingestion_jobs": dict(status="queued", trigger="manual", outcome=None, document_id=None, version_id=None,
                                   payload={}, error_code=None, error_message=None, statistics={}, requested_by=None,
                                   started_at=None, completed_at=None, job_type="ingest", attempts=0, max_attempts=3,
                                   run_after=now_iso(), heartbeat_at=None, locked_by=None, source_title=None,
                                   executor="local", lease_token=None, lease_expires_at=None, cancel_requested=False),
            "agent_controls": dict(paused=False, note=None, updated_by=None),
            "gpu_workers": dict(status="active", previous_token_hash=None, previous_valid_until=None, last_seen_at=None,
                                created_by=None, rotated_at=None, revoked_at=None),
            "announcements": dict(publication_status="draft", original_language="ko", source_type="manual_text",
                                  is_test_data=False, target_audience=None, event_date=None, deadline=None,
                                  valid_from=None, evidence_note=None, evidence_url=None, created_by=None,
                                  submitted_at=None, approved_by=None, approved_at=None, rejection_reason=None,
                                  canceled_at=None),
            "announcement_translations": dict(translation_status="machine_draft", reviewed_by=None, reviewed_at=None,
                                              source_content_hash=None, is_outdated=False, review_note=None,
                                              original_verified_by=None, original_verified_at=None,
                                              last_edited_by=None, last_edited_at=None, submitted_at=None,
                                              provider=None, model=None, generated_at=None, warnings=[]),
            "profiles": dict(role="student", preferred_language="en", display_name=None, email=None,
                             preferred_language_confirmed=False),
            "audit_log": dict(details={}, actor_id=None, entity_id=None),
            "ingestion_events": dict(level="info", data={}),
            "allowed_source_domains": dict(note=None, added_by=None),
            "admin_notifications": dict(severity="info", message=None, entity_type=None, entity_id=None, link=None),
            "supporter_languages": dict(can_support=True, can_review_translations=False, is_team_lead=False,
                                        assigned_by=None),
            "support_agent_status": dict(is_available=True, max_active_tickets=10),
            "ai_conversations": dict(title="New conversation", is_private=False, message_count=0, last_message_at=None,
                                     last_message_preview=None),
            "ai_messages": dict(citations=[], metadata={}),
            "support_tickets": dict(priority="normal", status="waiting", assigned_to=None, assigned_at=None,
                                    accepted_at=None, source_conversation_id=None, shared_context=[],
                                    context_withdrawn_at=None, escalated=False, escalation_reason=None,
                                    escalated_at=None, last_message_at=None, last_student_message_at=None,
                                    last_staff_message_at=None, resolved_at=None, satisfaction=None,
                                    satisfaction_comment=None),
            "support_ticket_messages": dict(kind="message", author_id=None),
            "support_ticket_assignments": dict(assigned_by=None, reason=None, ended_at=None),
            "user_notifications": dict(body=None, entity_type=None, entity_id=None, link=None, read_at=None),
            "translation_revisions": dict(note=None, actor_id=None),
            "document_translations": dict(title="", headings=[], body="", translation_status="todo", provider=None,
                                          model=None, generated_at=None, human_edited=False, warnings=[],
                                          is_outdated=False, outdated_at=None, previous_translation_id=None,
                                          review_note=None, reviewed_by=None, reviewed_at=None, original_verified=False,
                                          last_edited_by=None, last_edited_at=None, submitted_at=None, scope="full"),
            "agent_tasks": dict(requested_by=None, parent_task_id=None, depth=0, language=None, params={},
                                status="queued", stage=None, cancel_requested=False, idempotency_key=None, output=None,
                                citations=[], error_code=None, error_message=None, attempts=0, max_attempts=3,
                                run_after=now_iso(), heartbeat_at=None, locked_by=None, schedule_id=None,
                                started_at=None, completed_at=None, progress={}),
            "discovery_sources": dict(config={}, category=None, language="ko", enabled=True, last_checked_at=None,
                                      last_success_at=None, last_status=None, last_error=None, consecutive_failures=0,
                                      last_listing_hash=None, created_by=None, updated_by=None),
            "discovered_items": dict(published_on=None, language=None, previous_hash=None, text_excerpt=None, extracted={},
                                     category=None, opportunity_kind=None, open_status="unknown", change="new",
                                     status="candidate", duplicate_of=None, first_seen_at=now_iso(), last_seen_at=now_iso(),
                                     last_changed_at=now_iso(), reviewed_by=None, reviewed_at=None, review_note=None,
                                     imported_source_id=None),
            "agent_task_events": dict(tool=None, data={}),
            "agent_schedules": dict(params={}, enabled=False, interval_minutes=1440, state={}, last_run_at=None,
                                    last_success_at=None, next_run_at=None, last_error=None, updated_by=None),
            "document_translation_revisions": dict(note=None, actor_id=None, provider=None, model=None, headings=[]),
        }.get(table, {})
        for k, v in d.items():
            r.setdefault(k, v)
        if table not in ("categories", "profiles", "supporter_languages"):
            r.setdefault("created_at", now_iso())
        if table in HAS_UPDATED_AT:
            r.setdefault("updated_at", now_iso())
        if table == "support_tickets" and "ticket_number" not in r:
            self._ticket_seq = getattr(self, "_ticket_seq", 1000) + 1
            r["ticket_number"] = self._ticket_seq
        if table == "support_agent_status":
            r.setdefault("updated_at", now_iso())
        if table == "profiles":
            r.setdefault("created_at", now_iso())
        return r

    CHECKS = ("announcement_discovery", "opportunity_discovery", "guidance_discovery", "event_discovery")

    def _one_check_per_desk(self, rows: list[Row], row: Row) -> None:
        """Mirror of agent_tasks_one_check_per_desk_uidx (migration 0020)."""
        if row.get("task_type") in self.CHECKS and row.get("status") in ("queued", "running") and any(
                x.get("agent_id") == row.get("agent_id") and x.get("task_type") in self.CHECKS
                and x.get("status") in ("queued", "running") for x in rows):
            raise DuplicateError("duplicate key on agent_tasks (one check per desk)")

    def _check_unique(self, table: str, row: Row, ignore_id: Any = None) -> None:
        rows = [x for x in self.t[table] if x.get("id") != ignore_id or ignore_id is None]

        def dup(pred) -> None:  # type: ignore[no-untyped-def]
            if any(pred(x) for x in rows):
                raise DuplicateError(f"duplicate key on {table}")

        if table == "profiles":
            dup(lambda x: x["id"] == row["id"])
        elif table == "knowledge_sources" and row.get("source_type") in ("website", "sch_board") and row.get("original_url"):
            dup(lambda x: x.get("source_type") == row["source_type"] and x.get("original_url") == row["original_url"])
        elif table == "allowed_source_domains":
            dup(lambda x: x["domain"] == row["domain"])
        elif table == "notification_reads":
            dup(lambda x: x["user_id"] == row["user_id"])
        elif table == "supporter_languages":
            dup(lambda x: x["supporter_id"] == row["supporter_id"] and x["language_code"] == row["language_code"])
        elif table == "support_agent_status":
            dup(lambda x: x["supporter_id"] == row["supporter_id"])
        elif table == "ingestion_jobs" and row.get("job_type") in ("ingest", "board_sync") \
                and row.get("status") in ("queued", "running"):
            # mirror of the partial unique indexes of migration 0012
            active = [x for x in rows if x.get("job_type") in ("ingest", "board_sync") and x["status"] in ("queued", "running")]
            sha = (row.get("payload") or {}).get("sha256")
            if sha and row.get("job_type") == "ingest" and any(
                    x.get("job_type") == "ingest" and (x.get("payload") or {}).get("sha256") == sha for x in active):
                raise DuplicateError("duplicate key on ingestion_jobs (active file)")
            if row.get("source_id") and any(x.get("source_id") == row["source_id"] for x in active):
                raise DuplicateError("duplicate key on ingestion_jobs (active source)")
        elif table == "ingestion_jobs" and row.get("job_type") == "index_version" and row.get("status") in ("queued", "running"):
            vid = (row.get("payload") or {}).get("version_id")
            dup(lambda x: x.get("job_type") == "index_version" and x["status"] in ("queued", "running")
                and (x.get("payload") or {}).get("version_id") == vid)
        elif table == "ingestion_jobs" and row.get("job_type") in ("translate_document", "translate_announcement") \
                and row.get("status") in ("queued", "running"):
            # mirror of the partial unique index of migration 0013: one open job per translation row
            tid = (row.get("payload") or {}).get("translation_id")
            dup(lambda x: x.get("job_type") in ("translate_document", "translate_announcement")
                and x["status"] in ("queued", "running") and (x.get("payload") or {}).get("translation_id") == tid)
        elif table == "agent_tasks" and row.get("idempotency_key") and row.get("status") in ("queued", "running", "awaiting_approval"):
            # mirror of agent_tasks_active_dedupe_uidx (migration 0014)
            dup(lambda x: x.get("idempotency_key") == row["idempotency_key"]
                and (x.get("requested_by") or "system") == (row.get("requested_by") or "system")
                and x["status"] in ("queued", "running", "awaiting_approval"))
            self._one_check_per_desk(rows, row)
        elif table == "agent_tasks":
            self._one_check_per_desk(rows, row)
        elif table == "gpu_workers":
            dup(lambda x: x["name"] == row["name"])
        elif table == "agent_schedules":
            dup(lambda x: x["agent_id"] == row["agent_id"] and x["task_type"] == row["task_type"])
        elif table == "discovery_sources":
            dup(lambda x: x["agent_id"] == row["agent_id"] and x["url"] == row["url"])
        elif table == "discovered_items":
            dup(lambda x: x["item_key"] == row["item_key"])
        elif table == "source_documents":
            if row.get("canonical_url"):
                dup(lambda x: x["source_id"] == row["source_id"] and x.get("canonical_url") == row["canonical_url"])
            if row.get("external_id"):
                dup(lambda x: x["source_id"] == row["source_id"] and x.get("external_id") == row["external_id"])
        elif table == "document_versions":
            dup(lambda x: x["document_id"] == row["document_id"] and x["version_number"] == row["version_number"])
            dup(lambda x: x["document_id"] == row["document_id"] and x["content_hash"] == row["content_hash"])
            if row["verification_status"] in ("draft", "pending_review"):
                dup(lambda x: x["document_id"] == row["document_id"]
                    and x["verification_status"] in ("draft", "pending_review"))
        elif table == "document_chunks":
            dup(lambda x: x["version_id"] == row["version_id"] and x["chunk_index"] == row["chunk_index"])
        elif table == "announcements":
            dup(lambda x: x["document_id"] == row["document_id"])
        elif table == "announcement_translations":
            dup(lambda x: x["announcement_id"] == row["announcement_id"] and x["language_code"] == row["language_code"])
        elif table == "document_translations":
            dup(lambda x: x["version_id"] == row["version_id"] and x["language_code"] == row["language_code"])

    @staticmethod
    def _get(r: Row, c: str) -> Any:
        if "->>" in c:  # PostgREST JSON path filter, e.g. original_file->>sha256
            col, key = c.split("->>", 1)
            val = (r.get(col) or {}).get(key)
            return None if val is None else str(val)
        return r.get(c)

    @classmethod
    def _match(cls, r: Row, q: Query) -> bool:
        for c, v in q.eq.items():
            if cls._get(r, c) != v:
                return False
        for c, v in q.neq.items():
            if r.get(c) == v:
                return False
        for c, vals in q.in_.items():
            if cls._get(r, c) not in vals:       # JSON paths too, as PostgREST does
                return False
        for c, v in q.gte.items():
            if r.get(c) is None or r[c] < v:
                return False
        for c, v in q.lte.items():
            if r.get(c) is None or r[c] > v:
                return False
        for c, v in q.gt.items():
            if r.get(c) is None or r[c] <= v:
                return False
        for c, v in q.lt.items():
            if r.get(c) is None or r[c] >= v:
                return False
        for c, isn in q.is_null.items():
            if (r.get(c) is None) != isn:
                return False
        if q.or_ilike and not any(t.lower() in str(r.get(c) or "").lower() for c, t in q.or_ilike):
            return False
        return not (q.or_eq and not any(r.get(c) == v for c, v in q.or_eq))

    # ------------------------------------------------------------- primitives
    def select(self, table: str, query: Query | None = None, *, count: bool = False):  # type: ignore[no-untyped-def]
        query = query or Query()
        with self._lock:
            source = self._searchable_view() if table == "searchable_chunks" else self.t[table]
            rows = [r for r in source if self._match(r, query)]
            for col, desc in reversed(query.order):
                rows.sort(key=lambda r, c=col: (r.get(c) is None, r.get(c)), reverse=desc)
            total = len(rows)
            rows = rows[query.offset :]
            if query.limit is not None:
                rows = rows[: query.limit]
            return copy.deepcopy(rows), (total if count else None)

    def insert(self, table: str, row: Row) -> Row:
        with self._lock:
            r = self._defaults(table, row)
            self._check_unique(table, r)
            if table == "support_tickets":
                self._check_ticket(r)
            if table == "document_translations":
                self._guard_translation(r, None)
            self.t[table].append(r)
            return copy.deepcopy(r)

    def insert_many(self, table: str, rows: list[Row]) -> list[Row]:
        return [self.insert(table, r) for r in rows]

    def update(self, table: str, patch: Row, eq: dict[str, Any]) -> list[Row]:
        with self._lock:
            out = []
            for r in self.t[table]:
                if all(r.get(c) == v for c, v in eq.items()):
                    if table == "document_versions" and r["verification_status"] in ("approved", "superseded", "rejected"):
                        for k in ("extracted_text", "content_hash", "document_id", "version_number", "structured_data"):
                            if k in patch and patch[k] != r.get(k):
                                raise InvalidState("version content is immutable once reviewed")
                    if table == "document_versions":
                        for k in ("raw_text", "original_file"):
                            if r.get(k) is not None and k in patch and patch[k] != r[k]:
                                raise InvalidState(f"version {k} is immutable")
                    if table == "source_documents" and patch.get("current_version_id") not in (None, r.get("current_version_id")):
                        v = self._ver(patch["current_version_id"])
                        if not v or v["document_id"] != r["id"] or v["verification_status"] != "approved":
                            raise ValidationFailed("current_version_id must reference an approved version")
                    candidate = {**r, **copy.deepcopy(patch)}
                    if table == "support_tickets":
                        self._check_ticket(candidate)
                    if table == "document_translations":
                        self._guard_translation(candidate, r)
                    if table in HAS_UPDATED_AT:
                        candidate["updated_at"] = now_iso()
                    if table == "document_versions" and candidate["verification_status"] in ("draft", "pending_review"):
                        if any(x is not r and x["document_id"] == r["document_id"]
                               and x["verification_status"] in ("draft", "pending_review") for x in self.t[table]):
                            raise DuplicateError("one open version per document")
                    r.update(candidate)
                    out.append(copy.deepcopy(r))
            return out

    def delete(self, table: str, eq: dict[str, Any]) -> None:
        with self._lock:
            victims = [r for r in self.t[table] if all(r.get(c) == v for c, v in eq.items())]
            if table == "source_documents" and any(r["id"] != getattr(self, "_deleting", None) for r in victims):
                raise Forbidden("documents can only be deleted with delete_document() (archive or withdraw instead)")
            if table == "document_versions" and any(r.get("was_approved") and r["document_id"] != getattr(self, "_deleting", None)
                                                    for r in victims):
                raise Forbidden("previously approved versions can only be removed with delete_document()")
            if table == "knowledge_sources" and any(
                    any(d["source_id"] == r["id"] for d in self.t["source_documents"])
                    or any(j.get("source_id") == r["id"] for j in self.t["ingestion_jobs"]) for r in victims):
                raise Forbidden("sources with documents or job history can only be deleted with delete_source()")
            self.t[table] = [r for r in self.t[table] if not all(r.get(c) == v for c, v in eq.items())]
            if table == "document_versions":
                ids = {r["id"] for r in self.t[table]}
                self.t["document_chunks"] = [c for c in self.t["document_chunks"] if c["version_id"] in ids]

    def _has_language_permission(self, user_id: str | None, lang: str, perm: str) -> bool:
        p = next((x for x in self.t["profiles"] if x["id"] == user_id), None)
        if p is None:
            return False
        if p["role"] == "super_admin":
            return True
        if p["role"] not in ("supporter", "admin"):
            return False
        for sl in self.t["supporter_languages"]:
            if sl["supporter_id"] == user_id and sl["language_code"] == lang:
                ok = {"support": sl.get("can_support") or sl.get("is_team_lead"),
                      "review": sl.get("can_review_translations") or sl.get("is_team_lead"),
                      "lead": sl.get("is_team_lead"), "any": True}.get(perm, False)
                if ok:
                    return True
        return False

    def _guard_translation(self, new: Row, old: Row | None) -> None:
        """Mirror of public.guard_document_translation (migration 0011)."""
        v = self._ver(new["version_id"])
        if not v or v["document_id"] != new["document_id"]:
            raise ValidationFailed("translation version does not belong to the document")
        if old is not None and any(new[k] != old[k] for k in ("version_id", "document_id", "language_code")):
            raise ValidationFailed("a translation stays linked to its original version")
        if new["translation_status"] != "todo" and not (new.get("title", "").strip() and new.get("body", "").strip()):
            raise ValidationFailed("translation title and body are required")
        if new["translation_status"] == "human_approved":
            if not (new.get("reviewed_by") and new.get("reviewed_at") and new.get("original_verified")):
                raise ValidationFailed("approval needs a reviewer, a time and original verification")
            if old is None or old["translation_status"] != "human_approved" or old.get("reviewed_by") != new.get("reviewed_by"):
                if new.get("is_outdated"):
                    raise InvalidState("outdated translations cannot be approved")
                d = self._doc(new["document_id"])
                if v["verification_status"] != "approved" or not d or d["current_version_id"] != v["id"]:
                    raise InvalidState("only translations of the current approved original can be approved")
                if not self._has_language_permission(new.get("reviewed_by"), new["language_code"], "review"):
                    raise Forbidden(f"the reviewer is not assigned to review {new['language_code']} translations")

    # ------------------------------------------------------------ RPC mirror
    def rpc(self, name: str, params: dict[str, Any]) -> Any:
        fn = getattr(self, f"_rpc_{name}", None)
        if fn is None:
            raise NotFound(f"unknown rpc {name}")
        with self._lock:
            return copy.deepcopy(fn(**params))

    # migration 0018: daily AI budgets and usage (atomic under the store lock, like the SQL functions)
    def _rpc_llm_counter_take(self, p_day: str, p_key: str, p_limit: int) -> bool:
        if not re.fullmatch(r"[a-z][a-z0-9_:.-]{0,79}", p_key or ""):
            raise ValidationFailed("invalid counter key")
        row = next((r for r in self.t["llm_daily_counters"] if r["day"] == p_day and r["key"] == p_key), None)
        if row is None:
            self.t["llm_daily_counters"].append(dict(day=p_day, key=p_key, used=1, updated_at=now_iso()))
            return True
        if p_limit > 0 and row["used"] >= p_limit:
            return False
        row["used"] += 1
        row["updated_at"] = now_iso()
        return True

    def _rpc_llm_usage_add(self, p_day: str, p_lane: str, p_provider: str, p_model: str, p_purpose: str, p_ok: bool,
                           p_input: int, p_output: int, p_thinking: int, p_cost: float, p_priced: bool) -> None:
        if p_lane not in ("chat", "background"):
            raise ValidationFailed("invalid lane")
        key = dict(day=p_day, lane=p_lane, provider=p_provider, model=p_model, purpose=p_purpose)
        row = next((r for r in self.t["llm_usage_daily"] if all(r[k] == v for k, v in key.items())), None)
        if row is None:
            row = key | dict(attempts=0, ok=0, failed=0, input_tokens=0, output_tokens=0, thinking_tokens=0,
                             est_cost_usd=0.0, priced=True)
            self.t["llm_usage_daily"].append(row)
        row["attempts"] += 1
        row["ok" if p_ok else "failed"] += 1
        row["input_tokens"] += max(int(p_input or 0), 0)
        row["output_tokens"] += max(int(p_output or 0), 0)
        row["thinking_tokens"] += max(int(p_thinking or 0), 0)
        row["est_cost_usd"] = round(row["est_cost_usd"] + max(float(p_cost or 0), 0), 6)
        row["priced"] = row["priced"] and bool(p_priced)
        row["updated_at"] = now_iso()

    def _ver(self, vid: str) -> Row | None:
        return next((v for v in self.t["document_versions"] if v["id"] == vid), None)

    def _doc(self, did: str) -> Row | None:
        return next((d for d in self.t["source_documents"] if d["id"] == did), None)

    def _ann(self, aid: str) -> Row | None:
        return next((a for a in self.t["announcements"] if a["id"] == aid), None)

    def _assert_admin(self, actor: str | None) -> None:
        p = next((p for p in self.t["profiles"] if p["id"] == actor), None)
        if not p or p["role"] not in ("super_admin", "admin"):
            raise Forbidden("forbidden: admin role required")

    def _audit(self, action: str, entity_type: str, entity_id: str | None, actor: str | None, details: Row) -> None:
        self._audit_seq += 1
        self.t["audit_log"].append(self._defaults("audit_log", dict(
            id=self._audit_seq, action=action, entity_type=entity_type, entity_id=entity_id, actor_id=actor,
            details=details)))

    def _refresh_source(self, source_id: str) -> None:
        s = next((s for s in self.t["knowledge_sources"] if s["id"] == source_id), None)
        if not s:
            return
        docs = [d for d in self.t["source_documents"] if d["source_id"] == source_id]
        dids = {d["id"] for d in docs}
        if not s["is_active"]:
            new = "inactive"
        elif any(v["verification_status"] == "pending_review" and v["document_id"] in dids
                 for v in self.t["document_versions"]):
            new = "pending_review"
        elif any(d["current_version_id"] for d in docs):
            new = "approved"
        else:
            new = "registered"
        if s["status"] not in ("fetching", "processing"):
            s["status"] = new

    def _rpc_approve_document_version(self, p_version_id: str, p_actor: str, p_note: str | None = None) -> Row:
        self._assert_admin(p_actor)
        v = self._ver(p_version_id)
        if not v:
            raise NotFound("version not found")
        if v["verification_status"] != "pending_review":
            raise InvalidState(f"only pending_review versions can be approved (is {v['verification_status']})")
        d = self._doc(v["document_id"])
        assert d is not None
        if d["is_canceled"]:
            raise InvalidState("document is canceled")
        if (v.get("extraction_meta") or {}).get("requires_field_confirmation") and \
                not (v.get("structured_data") or {}).get("fields_confirmed"):
            raise InvalidState("OCR-derived content needs the reviewer to confirm key fields first")
        chunks = [c for c in self.t["document_chunks"] if c["version_id"] == v["id"]]
        if not chunks or any(c["embedding"] is None for c in chunks):
            raise InvalidState("version has no complete embeddings", code="not_indexed")
        prev_id = d["current_version_id"]
        if d["current_version_id"] and d["current_version_id"] != v["id"]:
            prev = self._ver(d["current_version_id"])
            if prev and prev["verification_status"] == "approved":
                prev["verification_status"] = "superseded"
        v.update(verification_status="approved", was_approved=True, approved_by=p_actor, approved_at=now_iso(),
                 rejected_by=None, rejected_at=None, rejected_reason=None, indexing_status="indexed",
                 indexed_at=v.get("indexed_at") or now_iso(), indexing_error=None)
        d["current_version_id"] = v["id"]
        self._refresh_source(d["source_id"])
        self._audit("version.approve", "document_version", v["id"], p_actor,
                    {"document_id": d["id"], "version_number": v["version_number"], "note": p_note,
                     "content_hash": v["content_hash"], "previous_status": "pending_review", "new_status": "approved",
                     "superseded_version": prev_id})
        return v

    def _rpc_reject_document_version(self, p_version_id: str, p_actor: str, p_reason: str) -> Row:
        self._assert_admin(p_actor)
        if not p_reason or not p_reason.strip():
            raise ValidationFailed("a rejection reason is required")
        v = self._ver(p_version_id)
        if not v:
            raise NotFound("version not found")
        if v["verification_status"] not in ("pending_review", "draft"):
            raise InvalidState(f"only draft/pending versions can be rejected (is {v['verification_status']})")
        v.update(verification_status="rejected", rejected_by=p_actor, rejected_at=now_iso(), rejected_reason=p_reason)
        d = self._doc(v["document_id"])
        assert d is not None
        self._refresh_source(d["source_id"])
        self._audit("version.reject", "document_version", v["id"], p_actor,
                    {"document_id": d["id"], "version_number": v["version_number"], "reason": p_reason})
        return v

    def _rpc_rollback_document_version(self, p_document_id: str, p_version_id: str, p_actor: str,
                                       p_note: str | None = None) -> Row:
        self._assert_admin(p_actor)
        d = self._doc(p_document_id)
        if not d:
            raise NotFound("document not found")
        if d["is_canceled"]:
            raise InvalidState("document is canceled")
        v = self._ver(p_version_id)
        if not v or v["document_id"] != d["id"]:
            raise NotFound("version not found for document")
        if not v["was_approved"]:
            raise InvalidState("only previously approved versions can be restored")
        if d["current_version_id"] == v["id"]:
            raise InvalidState("version is already current")
        chunks = [c for c in self.t["document_chunks"] if c["version_id"] == v["id"]]
        if not chunks or any(c["embedding"] is None for c in chunks):
            raise InvalidState("restored version has no complete embeddings", code="not_indexed")
        prev = d["current_version_id"]
        if prev:
            self._ver(prev)["verification_status"] = "superseded"  # type: ignore[index]
        v.update(verification_status="approved", approved_by=p_actor, approved_at=now_iso())
        d["current_version_id"] = v["id"]
        self._refresh_source(d["source_id"])
        self._audit("document.rollback", "source_document", d["id"], p_actor,
                    {"from_version": prev, "to_version": v["id"], "note": p_note})
        return d

    def _rpc_cancel_document(self, p_document_id: str, p_actor: str, p_reason: str) -> Row:
        self._assert_admin(p_actor)
        if not p_reason or not p_reason.strip():
            raise ValidationFailed("a reason is required")
        d = self._doc(p_document_id)
        if not d:
            raise NotFound("document not found")
        d.update(is_canceled=True, canceled_at=now_iso(), canceled_reason=p_reason, canceled_by=p_actor)
        for a in self.t["announcements"]:
            if a["document_id"] == d["id"] and a["publication_status"] == "published":
                a.update(publication_status="canceled", canceled_at=now_iso())
        self._audit("document.cancel", "source_document", d["id"], p_actor, {"reason": p_reason})
        return d

    def _rpc_submit_announcement(self, p_announcement_id: str, p_actor: str) -> Row:
        p = next((p for p in self.t["profiles"] if p["id"] == p_actor), None)
        if not p or p["role"] == "student":
            raise Forbidden("forbidden: staff role required")
        a = self._ann(p_announcement_id)
        if not a:
            raise NotFound("announcement not found")
        if p["role"] == "supporter" and a["created_by"] != p_actor:
            raise Forbidden("forbidden: supporters may only submit their own announcements")
        if a["publication_status"] not in ("draft", "rejected"):
            raise InvalidState(f"announcement is {a['publication_status']}")
        drafts = [v for v in self.t["document_versions"]
                  if v["document_id"] == a["document_id"] and v["verification_status"] == "draft"]
        if not drafts:
            raise InvalidState("no draft version to submit")
        drafts[0]["verification_status"] = "pending_review"
        a.update(publication_status="pending_approval", submitted_at=now_iso(), rejection_reason=None)
        self._audit("announcement.submit", "announcement", a["id"], p_actor, {})
        return a

    def _pending_version_of(self, a: Row) -> Row | None:
        return next((v for v in self.t["document_versions"]
                     if v["document_id"] == a["document_id"] and v["verification_status"] == "pending_review"), None)

    def _rpc_approve_announcement(self, p_announcement_id: str, p_actor: str, p_note: str | None = None) -> Row:
        self._assert_admin(p_actor)
        a = self._ann(p_announcement_id)
        if not a:
            raise NotFound("announcement not found")
        if a["publication_status"] != "pending_approval":
            raise InvalidState(f"announcement is {a['publication_status']}")
        v = self._pending_version_of(a)
        if not v:
            raise InvalidState("no pending version")
        # atomic in SQL; here: validate first so a failure leaves state untouched
        self._rpc_approve_document_version(v["id"], p_actor, p_note)
        a.update(publication_status="published", approved_by=p_actor, approved_at=now_iso())
        self._audit("announcement.approve", "announcement", a["id"], p_actor, {"note": p_note})
        return a

    def _rpc_reject_announcement(self, p_announcement_id: str, p_actor: str, p_reason: str) -> Row:
        self._assert_admin(p_actor)
        if not p_reason or not p_reason.strip():
            raise ValidationFailed("a rejection reason is required")
        a = self._ann(p_announcement_id)
        if not a:
            raise NotFound("announcement not found")
        if a["publication_status"] != "pending_approval":
            raise InvalidState(f"announcement is {a['publication_status']}")
        v = self._pending_version_of(a)
        if v:
            self._rpc_reject_document_version(v["id"], p_actor, p_reason)
        a.update(publication_status="rejected", rejection_reason=p_reason)
        self._audit("announcement.reject", "announcement", a["id"], p_actor, {"reason": p_reason})
        return a

    def _rpc_cancel_announcement(self, p_announcement_id: str, p_actor: str, p_reason: str) -> Row:
        self._assert_admin(p_actor)
        if not p_reason or not p_reason.strip():
            raise ValidationFailed("a reason is required")
        a = self._ann(p_announcement_id)
        if not a:
            raise NotFound("announcement not found")
        if a["publication_status"] == "canceled":
            raise InvalidState("already canceled")
        d = self._doc(a["document_id"])
        assert d is not None
        d.update(is_canceled=True, canceled_at=now_iso(), canceled_reason=p_reason)
        a.update(publication_status="canceled", canceled_at=now_iso())
        self._audit("announcement.cancel", "announcement", a["id"], p_actor, {"reason": p_reason})
        return a

    def _rpc_search_knowledge(self, p_query_embedding: list[float] | None, p_query_tokens: list[str] | None,
                              p_model: str, p_category: str | None = None, p_match_count: int = 5,
                              p_mode: str = "hybrid") -> list[Row]:
        if p_mode not in ("hybrid", "vector", "keyword"):
            raise ValidationFailed("invalid mode")
        limit = min(max(p_match_count or 5, 1), 50)
        pool = limit * 4
        now = datetime.now(UTC)
        cand: list[tuple[Row, Row, Row, Row]] = []
        for c in self.t["document_chunks"]:
            v = self._ver(c["version_id"])
            if not v or v["verification_status"] != "approved":
                continue
            d = self._doc(v["document_id"])
            if not d or d["current_version_id"] != v["id"] or d["is_canceled"] or d.get("archived_at"):
                continue
            s = next((s for s in self.t["knowledge_sources"] if s["id"] == d["source_id"]), None)
            if not s or not s["is_active"]:
                continue
            if v["valid_from"] and datetime.fromisoformat(v["valid_from"]) > now:
                continue
            if v["valid_until"] and datetime.fromisoformat(v["valid_until"]) <= now:
                continue
            if p_category and s["category"] != p_category:
                continue
            cand.append((c, v, d, s))

        vec: dict[str, tuple[int, float]] = {}
        if p_mode != "keyword" and p_query_embedding is not None:
            scored = [(c["id"], _cos(p_query_embedding, c["embedding"])) for c, *_ in cand
                      if c["embedding"] is not None and c["embedding_model"] == p_model]
            scored.sort(key=lambda x: -x[1])
            vec = {cid: (i + 1, sim) for i, (cid, sim) in enumerate(scored[:pool])}
        kw: dict[str, tuple[int, float]] = {}
        toks = [t.lower() for t in (p_query_tokens or []) if t]
        if p_mode != "vector" and toks:
            scored2 = []
            for c, *_ in cand:
                hay = ((c["heading"] or "") + " " + c["content"]).lower()
                hits = sum(1 for t in toks if t in hay)
                if hits:
                    scored2.append((c["id"], hits / len(toks)))
            scored2.sort(key=lambda x: -x[1])
            kw = {cid: (i + 1, r) for i, (cid, r) in enumerate(scored2[:pool])}

        fused = []
        for c, v, d, s in cand:
            cid = c["id"]
            if cid not in vec and cid not in kw:
                continue
            rrf = (1.0 / (60 + vec[cid][0]) if cid in vec else 0) + (1.0 / (60 + kw[cid][0]) if cid in kw else 0)
            fused.append((rrf, cid, c, v, d, s))
        fused.sort(key=lambda x: (-x[0], x[1]))
        out = []
        for rrf, cid, c, v, d, s in fused[:limit]:
            out.append(dict(
                chunk_id=cid, document_id=d["id"], version_id=v["id"], document_title=d["title"], heading=c["heading"],
                passage=c["content"], page=c["page_start"], similarity=vec[cid][1] if cid in vec else None,
                keyword_rank=kw[cid][1] if cid in kw else None, score=rrf,
                source_url=s["original_url"] or d["canonical_url"], organization=s["organization"],
                authority_type=s["authority_type"], scope=s["scope"], category=s["category"],
                source_published_at=v["source_published_at"], verified_at=v["approved_at"], language=d["language"]))
        return out

    @staticmethod
    def _check_ticket(t: Row) -> None:
        if t["status"] in ("assigned", "open", "waiting_for_student") and not t.get("assigned_to"):
            raise ValidationFailed("assigned_status_has_assignee")
        if t.get("satisfaction") is not None and t["status"] != "resolved":
            raise ValidationFailed("feedback_after_resolution")

    def _active_load(self, sid: str) -> int:
        return sum(1 for x in self.t["support_tickets"] if x.get("assigned_to") == sid
                   and x["status"] in ("assigned", "open", "waiting_for_student"))

    def _rpc_route_support_ticket(self, p_ticket_id: str) -> Row:
        t = next((x for x in self.t["support_tickets"] if x["id"] == p_ticket_id), None)
        if t is None:
            raise NotFound("ticket not found")
        if t["status"] != "waiting":
            return t
        profs = {p["id"]: p for p in self.t["profiles"]}
        status = {s["supporter_id"]: s for s in self.t["support_agent_status"]}
        cands = []
        for sl in self.t["supporter_languages"]:
            sid = sl["supporter_id"]
            if sl["language_code"] != t["language"] or not sl.get("can_support", True):
                continue
            if (profs.get(sid) or {}).get("role") not in ("supporter", "admin") or sid == t["student_id"]:
                continue
            st = status.get(sid) or {}
            if not st.get("is_available", True) or self._active_load(sid) >= st.get("max_active_tickets", 10):
                continue
            last = max((a["assigned_at"] for a in self.t["support_ticket_assignments"] if a["supporter_id"] == sid),
                       default="")
            cands.append((self._active_load(sid), last, sid))
        if not cands:
            return t
        cands.sort()
        sid = cands[0][2]
        t.update(status="assigned", assigned_to=sid, assigned_at=now_iso(), accepted_at=None, updated_at=now_iso())
        self.t["support_ticket_assignments"].append(self._defaults("support_ticket_assignments", dict(
            ticket_id=t["id"], supporter_id=sid, reason="automatic routing", assigned_at=now_iso())))
        self._audit("ticket.assign", "support_ticket", t["id"], None, {"to": sid, "language": t["language"], "by": "router"})
        return t

    def _rpc_assign_support_ticket(self, p_ticket_id: str, p_supporter: str | None, p_actor: str,
                                   p_reason: str | None = None, p_expect_waiting: bool = False) -> Row:
        t = next((x for x in self.t["support_tickets"] if x["id"] == p_ticket_id), None)
        if t is None:
            raise NotFound("ticket not found")
        if p_expect_waiting and t["status"] != "waiting":
            raise InvalidState("conflict: ticket was already taken")
        if t["status"] == "resolved":
            raise InvalidState("invalid_state: reopen the ticket before assigning it")
        prev = t.get("assigned_to")
        for a in self.t["support_ticket_assignments"]:
            if a["ticket_id"] == t["id"] and a.get("ended_at") is None:
                a["ended_at"] = now_iso()
        if p_supporter is None:
            t.update(status="waiting", assigned_to=None, assigned_at=None, accepted_at=None, updated_at=now_iso())
        else:
            prof = next((p for p in self.t["profiles"] if p["id"] == p_supporter), None)
            ok = any(sl["supporter_id"] == p_supporter and sl["language_code"] == t["language"]
                     and (sl.get("can_support", True) or sl.get("is_team_lead")) for sl in self.t["supporter_languages"]) \
                and (prof or {}).get("role") in ("supporter", "admin", "super_admin")
            if not ok and (prof or {}).get("role") != "super_admin":
                raise Forbidden(f"forbidden: target is not authorized for {t['language']} support")
            if p_supporter == t["student_id"]:
                raise Forbidden("forbidden: a ticket cannot be assigned to its own student")
            t.update(status="assigned", assigned_to=p_supporter, assigned_at=now_iso(), accepted_at=None,
                     updated_at=now_iso())
            self.t["support_ticket_assignments"].append(self._defaults("support_ticket_assignments", dict(
                ticket_id=t["id"], supporter_id=p_supporter, assigned_by=p_actor, reason=p_reason,
                assigned_at=now_iso())))
        self._audit("ticket.assign" if prev is None else "ticket.transfer", "support_ticket", t["id"], p_actor,
                    {"from": prev, "to": p_supporter, "reason": p_reason, "language": t["language"]})
        return t

    # ------------------------------------------------------------- Phase 2
    def _rpc_claim_ingestion_job(self, p_worker: str, p_stale_seconds: int = 900) -> list[Row]:
        now = datetime.now(UTC)
        for j in self.t["ingestion_jobs"]:
            if j["status"] != "running" or j["executor"] != "local":
                continue
            beat = j.get("heartbeat_at") or j.get("started_at") or j["created_at"]
            if (now - datetime.fromisoformat(beat)).total_seconds() > max(p_stale_seconds, 60):
                if j["attempts"] < j["max_attempts"]:   # same transaction time as SQL now(): due immediately
                    j.update(status="queued", locked_by=None, run_after=now.isoformat())
                else:
                    j.update(status="failed", locked_by=None, error_code="interrupted", completed_at=now_iso(),
                             error_message="The worker stopped while this job was running and the retry limit was reached.")
        queued = sorted((j for j in self.t["ingestion_jobs"] if j["status"] == "queued" and j["executor"] == "local"
                         and datetime.fromisoformat(j["run_after"]) <= now), key=lambda j: j["created_at"])
        if not queued:
            return []
        j = queued[0]
        j.update(status="running", attempts=j["attempts"] + 1, started_at=now_iso(), heartbeat_at=now_iso(),
                 locked_by=p_worker)
        return [j]

    def _rpc_expire_gpu_leases(self) -> int:
        """Mirror of public.expire_gpu_leases (migration 0016)."""
        now = datetime.now(UTC)
        n = 0
        for j in self.t["ingestion_jobs"]:
            if j["executor"] != "gpu" or j["status"] != "running" or not j["lease_expires_at"] \
                    or datetime.fromisoformat(j["lease_expires_at"]) >= now:
                continue
            n += 1
            again = not j["cancel_requested"] and j["attempts"] < j["max_attempts"]
            code = "cancelled" if j["cancel_requested"] else "lease_expired" if again else "interrupted"
            j.update(status="queued" if again else "failed", locked_by=None, lease_token=None, lease_expires_at=None,
                     run_after=now.isoformat(), error_code=code, error_message=code,
                     completed_at=None if again else now.isoformat())
        return n

    def _rpc_claim_gpu_job(self, p_worker: str, p_lease_token: str, p_lease_seconds: int, p_job_types: list[str],
                           p_max_running: int = 1) -> list[Row]:
        """Mirror of public.claim_gpu_job (migration 0016)."""
        self._rpc_expire_gpu_leases()
        now = datetime.now(UTC)
        w = next((x for x in self.t["gpu_workers"] if x["id"] == p_worker), None)
        if w is None or w["status"] != "active" or datetime.fromisoformat(w["expires_at"]) <= now:
            return []
        running = [j for j in self.t["ingestion_jobs"] if j["executor"] == "gpu" and j["status"] == "running"]
        for j in running:
            if j["lease_token"] == p_lease_token and j["locked_by"] == f"gpu:{p_worker}":
                return [j]
        if len(running) >= p_max_running:
            return []
        queued = sorted((j for j in self.t["ingestion_jobs"] if j["executor"] == "gpu" and j["status"] == "queued"
                         and j["job_type"] in p_job_types and not j["cancel_requested"]
                         and datetime.fromisoformat(j["run_after"]) <= now), key=lambda j: j["created_at"])
        if not queued:
            return []
        j = queued[0]
        j.update(status="running", attempts=j["attempts"] + 1, started_at=now.isoformat(), heartbeat_at=now.isoformat(),
                 locked_by=f"gpu:{p_worker}", lease_token=p_lease_token,
                 lease_expires_at=(now + timedelta(seconds=max(p_lease_seconds, 30))).isoformat())
        return [j]

    def _rpc_storage_overview(self) -> list[Row]:
        """Mirror of public.storage_overview (0017): rough sizes of the in-memory rows."""
        out = [dict(table_name=t, total_bytes=sum(len(str(r)) for r in rows), table_bytes=None, index_bytes=None, row_estimate=len(rows))
               for t, rows in self.t.items()]
        return [*out, dict(table_name="(database)", total_bytes=sum(r["total_bytes"] for r in out), table_bytes=None, index_bytes=None,
                           row_estimate=None)]

    def _rpc_claim_agent_task(self, p_worker: str, p_stale_seconds: int = 300) -> list[Row]:
        """Mirror of public.claim_agent_task (migration 0014)."""
        now = datetime.now(UTC)
        with self._lock:
            for j in self.t["agent_tasks"]:
                if j["status"] != "running":
                    continue
                beat = j.get("heartbeat_at") or j.get("started_at") or j["created_at"]
                if (now - datetime.fromisoformat(beat)).total_seconds() > max(p_stale_seconds, 60):
                    if j["attempts"] < j["max_attempts"]:
                        j.update(status="queued", locked_by=None, run_after=now.isoformat())
                    else:
                        j.update(status="failed", locked_by=None, error_code="interrupted", completed_at=now_iso(),
                                 error_message="The worker stopped while this task was running and the retry limit was reached.")
            paused = {c["agent_id"] for c in self.t["agent_controls"] if c["paused"]}      # migration 0017
            queued = sorted((j for j in self.t["agent_tasks"] if j["status"] == "queued" and j["agent_id"] not in paused
                             and datetime.fromisoformat(j["run_after"]) <= now), key=lambda j: j["created_at"])
            if not queued:
                return []
            j = queued[0]
            j.update(status="running", attempts=j["attempts"] + 1, started_at=now_iso(), heartbeat_at=now_iso(),
                     locked_by=p_worker)
            return [copy.deepcopy(j)]

    def _rpc_request_version_changes(self, p_version_id: str, p_actor: str, p_note: str) -> Row:
        self._assert_admin(p_actor)
        if not p_note or len(p_note.strip()) < 3:
            raise ValidationFailed("a note explaining the requested changes is required")
        v = self._ver(p_version_id)
        if not v:
            raise NotFound("version not found")
        if v["verification_status"] != "pending_review":
            raise InvalidState(f"only pending_review versions can be sent back (is {v['verification_status']})")
        v.update(verification_status="draft", review_note=p_note)
        d = self._doc(v["document_id"])
        assert d is not None
        self._refresh_source(d["source_id"])
        self._audit("version.request_changes", "document_version", v["id"], p_actor,
                    {"document_id": d["id"], "version_number": v["version_number"], "note": p_note,
                     "previous_status": "pending_review", "new_status": "draft"})
        return v

    def _rpc_submit_version_for_review(self, p_version_id: str, p_actor: str) -> Row:
        p = next((p for p in self.t["profiles"] if p["id"] == p_actor), None)
        if not p or p["role"] == "student":
            raise Forbidden("forbidden: staff role required")
        v = self._ver(p_version_id)
        if not v:
            raise NotFound("version not found")
        if p["role"] == "supporter" and v.get("created_by") != p_actor:
            raise Forbidden("forbidden: supporters may only submit their own submissions")
        if v["verification_status"] != "draft":
            raise InvalidState(f"only draft versions can be submitted (is {v['verification_status']})")
        v.update(verification_status="pending_review", submitted_at=now_iso())
        d = self._doc(v["document_id"])
        assert d is not None
        self._refresh_source(d["source_id"])
        self._audit("version.submit", "document_version", v["id"], p_actor,
                    {"document_id": d["id"], "version_number": v["version_number"],
                     "previous_status": "draft", "new_status": "pending_review"})
        return v

    def _searchable_view(self) -> list[Row]:
        """Rows of the ``searchable_chunks`` view (same filter as the SQL view; the subset of columns the code reads)."""
        return [dict(chunk_id=c["id"], version_id=v["id"], chunk_index=c["chunk_index"], heading=c.get("heading"),
                     content=c.get("content"), page_start=c.get("page_start"),
                     embedding_model=c.get("embedding_model"), document_id=d["id"], document_title=d["title"],
                     document_language=d.get("language"), source_id=s["id"], category=s.get("category"),
                     valid_until=v.get("valid_until"), source_type=s.get("source_type"))
                for c, v, d, s in self._searchable()]

    def _searchable(self) -> list[tuple[Row, Row, Row, Row]]:
        now = datetime.now(UTC)
        out = []
        for c in self.t["document_chunks"]:
            v = self._ver(c["version_id"])
            if not v or v["verification_status"] != "approved":
                continue
            d = self._doc(v["document_id"])
            if not d or d["current_version_id"] != v["id"] or d["is_canceled"]:
                continue
            s = next((s for s in self.t["knowledge_sources"] if s["id"] == d["source_id"]), None)
            if not s or not s["is_active"]:
                continue
            if d.get("archived_at"):
                continue
            if v["valid_from"] and datetime.fromisoformat(v["valid_from"]) > now:
                continue
            if v["valid_until"] and datetime.fromisoformat(v["valid_until"]) <= now:
                continue
            out.append((c, v, d, s))
        return out

    def _rpc_search_knowledge_v2(self, p_query_embedding: list[float] | None, p_query_tokens: list[str] | None,
                                 p_exact_terms: list[str] | None, p_model: str, p_category: str | None = None,
                                 p_scope: str | None = None, p_authority: list[str] | None = None,
                                 p_match_count: int = 5, p_mode: str = "hybrid") -> list[Row]:
        import re as _re

        if p_mode not in ("hybrid", "vector", "keyword"):
            raise ValidationFailed("invalid mode")
        limit = min(max(p_match_count or 5, 1), 50)
        pool = limit * 4
        cand = [(c, v, d, s) for c, v, d, s in self._searchable()
                if (not p_category or s["category"] == p_category) and (not p_scope or s["scope"] == p_scope)
                and (not p_authority or s["authority_type"] in p_authority)]
        exact = [t for t in (p_exact_terms or []) if _re.fullmatch(r"[A-Za-z0-9]+([ -][A-Za-z0-9]+)*", t)
                 and 2 <= len(t) <= 40] if p_mode != "vector" else []
        pats = [_re.compile(r"(^|[^0-9A-Za-z])" + _re.escape(t) + r"($|[^0-9A-Za-z])", _re.I) for t in exact]
        vec: dict[str, tuple[int, float]] = {}
        if p_mode != "keyword" and p_query_embedding is not None:
            scored = [(c["id"], _cos(p_query_embedding, c["embedding"])) for c, *_ in cand
                      if c["embedding"] is not None and c["embedding_model"] == p_model]
            scored.sort(key=lambda x: -x[1])
            vec = {cid: (i + 1, sim) for i, (cid, sim) in enumerate(scored[:pool])}
        kw: dict[str, tuple[int, float, bool]] = {}
        toks = [t.lower() for t in (p_query_tokens or []) if t] if p_mode != "vector" else []
        if toks or pats:
            scored2 = []
            for c, *_ in cand:
                hay = (c["heading"] or "") + " " + c["content"]
                hits = sum(1 for t in toks if t in hay.lower())
                ex = any(p.search(hay) for p in pats)
                if hits or ex:
                    scored2.append((c["id"], (hits / len(toks) if toks else 0) + (1.0 if ex else 0), ex))
            scored2.sort(key=lambda x: (-x[1], x[0]))
            kw = {cid: (i + 1, r, ex) for i, (cid, r, ex) in enumerate(scored2[:pool])}
        fused = []
        for c, v, d, s in cand:
            cid = c["id"]
            if cid not in vec and cid not in kw:
                continue
            rrf = (1.0 / (60 + vec[cid][0]) if cid in vec else 0) + (1.0 / (60 + kw[cid][0]) if cid in kw else 0)
            rrf += 0.001 if s["authority_type"] in ("official_government", "official_university") else 0
            fused.append((rrf, cid, c, v, d, s))
        fused.sort(key=lambda x: (-x[0], x[1]))
        return [dict(
            chunk_id=cid, document_id=d["id"], version_id=v["id"], source_id=s["id"], document_title=d["title"],
            heading=c["heading"], passage=c["content"], page=c["page_start"],
            similarity=vec[cid][1] if cid in vec else None, keyword_rank=kw[cid][1] if cid in kw else None,
            exact_match=kw[cid][2] if cid in kw else False, score=rrf,
            source_url=d["canonical_url"] or s["original_url"], organization=s["organization"],
            authority_type=s["authority_type"], scope=s["scope"], category=s["category"], source_type=s["source_type"],
            source_published_at=v["source_published_at"], verified_at=v["approved_at"], valid_until=v["valid_until"],
            stale_after_days=s.get("stale_after_days"), language=d["language"])
            for rrf, cid, c, v, d, s in fused[:limit]]

    def _rpc_replace_version_chunks(self, p_version_id: str, p_chunks: list[Row]) -> int:
        if not self._ver(p_version_id):
            raise NotFound("version not found")
        new = [self._defaults("document_chunks", {**c, "version_id": p_version_id,
                                                  "embedding_model": c.get("embedding_model") if c.get("embedding") is not None else None})
               for c in p_chunks]
        idx = [c["chunk_index"] for c in new]
        if len(idx) != len(set(idx)):
            raise DuplicateError("duplicate chunk_index")  # whole call fails; old chunks untouched
        self.t["document_chunks"] = [c for c in self.t["document_chunks"] if c["version_id"] != p_version_id] + new
        return len(new)

    def _rpc_activate_document_version(self, p_version_id: str, p_actor: str, p_note: str | None,
                                       p_expected_chunks: int, p_model: str) -> Row:
        chunks = [c for c in self.t["document_chunks"] if c["version_id"] == p_version_id]
        ok = [c for c in chunks if c["embedding"] is not None and c["embedding_model"] == p_model and len(c["embedding"]) == 384]
        if not chunks or len(chunks) != p_expected_chunks or len(ok) != len(chunks):
            raise InvalidState(f"not_indexed: expected {p_expected_chunks} chunks, found {len(chunks)}, {len(ok)} valid",
                               code="not_indexed")
        v = self._rpc_approve_document_version(p_version_id, p_actor, p_note)
        self._audit("version.activate", "document_version", v["id"], p_actor,
                    {"document_id": v["document_id"], "version_number": v["version_number"], "chunks": len(chunks),
                     "embedding_model": p_model, "requested_at": v.get("activation_requested_at")})
        return v

    def _rpc_archive_document(self, p_document_id: str, p_actor: str, p_reason: str) -> Row:
        self._assert_admin(p_actor)
        if not p_reason or len(p_reason.strip()) < 3:
            raise ValidationFailed("a reason is required")
        d = self._doc(p_document_id)
        if not d:
            raise NotFound("document not found")
        if d.get("archived_at"):
            raise InvalidState("already archived")
        d.update(archived_at=now_iso(), archived_by=p_actor, archive_reason=p_reason)
        self._audit("document.archive", "source_document", d["id"], p_actor, {"reason": p_reason, "title": d["title"]})
        return d

    def _rpc_restore_document(self, p_document_id: str, p_actor: str, p_note: str | None = None) -> Row:
        self._assert_admin(p_actor)
        d = self._doc(p_document_id)
        if not d:
            raise NotFound("document not found")
        if not d.get("archived_at") and not d["is_canceled"]:
            raise InvalidState("document is neither archived nor withdrawn")
        if any(a["document_id"] == d["id"] for a in self.t["announcements"]):
            raise InvalidState("announcement documents cannot be restored; publish a new announcement")
        d.update(archived_at=None, archived_by=None, archive_reason=None, is_canceled=False, canceled_at=None,
                 canceled_reason=None, canceled_by=None)
        self._refresh_source(d["source_id"])
        self._audit("document.restore", "source_document", d["id"], p_actor, {"note": p_note})
        return d

    def _rpc_document_delete_check(self, p_document_id: str) -> Row:
        d = self._doc(p_document_id)
        if not d:
            raise NotFound("document not found")
        s = next((x for x in self.t["knowledge_sources"] if x["id"] == d["source_id"]), {})
        vers = [v for v in self.t["document_versions"] if v["document_id"] == d["id"]]
        vids = {v["id"] for v in vers}
        blockers = []
        if any(a["document_id"] == d["id"] for a in self.t["announcements"]):
            blockers.append("announcement: this document backs an announcement; cancel the announcement instead")
        published = bool(d["current_version_id"]) and not d["is_canceled"] and not d.get("archived_at")
        if published:
            blockers.append("published: withdraw or archive the document first")
        if any(j["status"] in ("queued", "running") and (j.get("document_id") == d["id"] or (
                j.get("job_type") == "index_version" and (j.get("payload") or {}).get("version_id") in vids))
               for j in self.t["ingestion_jobs"]):
            blockers.append("busy: an ingestion or indexing job for this document is queued or running")
        own_jobs = {j["id"] for j in self.t["ingestion_jobs"]
                    if j.get("document_id") == d["id"] or j.get("version_id") in vids}
        files = self._exclusive_paths(vids, own_jobs)
        return dict(eligible=not blockers, blockers=blockers, title=d["title"], source_id=d["source_id"],
                    source_type=s.get("source_type"), versions=len(vers),
                    approved_versions=sum(1 for v in vers if v["was_approved"]),
                    chunks=sum(1 for c in self.t["document_chunks"] if c["version_id"] in vids), storage_files=files,
                    is_published=published, is_archived=bool(d.get("archived_at")), is_withdrawn=d["is_canceled"],
                    suppress_reimport=bool(d.get("canonical_url") or d.get("external_id")))

    def _rpc_delete_document(self, p_document_id: str, p_actor: str, p_reason: str, p_confirm_title: str) -> Row:
        p = next((x for x in self.t["profiles"] if x["id"] == p_actor), None)
        if not p or p["role"] != "super_admin":
            raise Forbidden("forbidden: only a super_admin can permanently delete documents")
        if not p_reason or len(p_reason.strip()) < 5:
            raise ValidationFailed("a deletion reason (at least 5 characters) is required")
        d = self._doc(p_document_id)
        if not d:
            raise NotFound("document not found")
        if (p_confirm_title or "").strip() != d["title"].strip():
            raise ValidationFailed("confirmation does not match the document title")
        check = self._rpc_document_delete_check(p_document_id)
        if not check["eligible"]:
            raise InvalidState("; ".join(check["blockers"]))
        vers = [v for v in self.t["document_versions"] if v["document_id"] == d["id"]]
        self._audit("document.delete", "source_document", d["id"], p_actor, {
            "reason": p_reason, "title": d["title"], "source_id": d["source_id"], "canonical_url": d.get("canonical_url"),
            "external_id": d.get("external_id"), "chunks": check["chunks"], "storage_files": check["storage_files"],
            "versions": [{"version": v["version_number"], "status": v["verification_status"],
                          "content_hash": v["content_hash"], "approved_by": v.get("approved_by")} for v in vers]})
        if d.get("canonical_url") or d.get("external_id"):
            self.t["document_suppressions"].append(self._defaults("document_suppressions", dict(
                source_id=d["source_id"], canonical_url=d.get("canonical_url"), external_id=d.get("external_id"),
                title=d["title"], reason=p_reason, suppressed_by=p_actor)))
        vids = {v["id"] for v in vers}
        self.t["document_chunks"] = [c for c in self.t["document_chunks"] if c["version_id"] not in vids]
        self.t["document_versions"] = [v for v in self.t["document_versions"] if v["document_id"] != d["id"]]
        for j in self.t["ingestion_jobs"]:
            if j.get("document_id") == d["id"]:
                j["document_id"] = None
            if j.get("version_id") in vids:
                j["version_id"] = None
        self._drop_translations({d["id"]})
        self.t["source_documents"] = [x for x in self.t["source_documents"] if x["id"] != d["id"]]
        self._refresh_source(d["source_id"])
        return {**check, "deleted": True}

    # ------------------------------------------------------- source lifecycle (0010)
    def _exclusive_paths(self, vids: set[str], jids: set[str]) -> list[str]:
        """Storage paths of these versions/jobs that no other version or job references (safe to remove)."""
        def vpath(v: Row) -> str | None:
            return (v.get("original_file") or {}).get("storage_path")

        def jpath(j: Row) -> str | None:
            return (j.get("payload") or {}).get("storage_path")

        mine = {vpath(v) for v in self.t["document_versions"] if v["id"] in vids} | \
               {jpath(j) for j in self.t["ingestion_jobs"] if j["id"] in jids}
        mine.discard(None)
        shared = {vpath(v) for v in self.t["document_versions"] if v["id"] not in vids} | \
                 {jpath(j) for j in self.t["ingestion_jobs"] if j["id"] not in jids}
        return sorted(p for p in mine if p not in shared)  # type: ignore[type-var]

    def _drop_translations(self, dids: set[str]) -> None:
        """ON DELETE CASCADE from source_documents / document_versions (guarded deletes only)."""
        tids = {t["id"] for t in self.t["document_translations"] if t["document_id"] in dids}
        self.t["document_translations"] = [t for t in self.t["document_translations"] if t["id"] not in tids]
        self.t["document_translation_revisions"] = [r for r in self.t["document_translation_revisions"]
                                                    if r["translation_id"] not in tids]

    def _src(self, sid: str) -> Row | None:
        return next((s for s in self.t["knowledge_sources"] if s["id"] == sid), None)

    def _rpc_archive_source(self, p_source_id: str, p_actor: str, p_reason: str) -> Row:
        self._assert_admin(p_actor)
        if not p_reason or len(p_reason.strip()) < 3:
            raise ValidationFailed("a reason is required")
        s = self._src(p_source_id)
        if not s:
            raise NotFound("source not found")
        if s.get("archived_at"):
            raise InvalidState("already archived")
        ts = now_iso()
        n = 0
        for d in self.t["source_documents"]:
            if d["source_id"] == s["id"] and not d.get("archived_at"):
                d.update(archived_at=ts, archived_by=p_actor, archive_reason=f"Source archived: {p_reason}")
                n += 1
        s.update(archived_at=ts, archived_by=p_actor, archive_reason=p_reason, is_active=False, status="inactive")
        self._audit("source.archive", "knowledge_source", s["id"], p_actor,
                    {"reason": p_reason, "title": s["title"], "documents_archived": n})
        return s

    def _rpc_restore_source(self, p_source_id: str, p_actor: str) -> Row:
        self._assert_admin(p_actor)
        s = self._src(p_source_id)
        if not s:
            raise NotFound("source not found")
        if not s.get("archived_at"):
            raise InvalidState("source is not archived")
        n = 0
        for d in self.t["source_documents"]:
            if d["source_id"] == s["id"] and d.get("archived_at") == s["archived_at"]:
                d.update(archived_at=None, archived_by=None, archive_reason=None)
                n += 1
        s.update(archived_at=None, archived_by=None, archive_reason=None, is_active=True)
        self._refresh_source(s["id"])
        self._audit("source.restore", "knowledge_source", s["id"], p_actor, {"documents_restored": n})
        return s

    def _rpc_source_delete_check(self, p_source_id: str) -> Row:
        s = self._src(p_source_id)
        if not s:
            raise NotFound("source not found")
        docs = [d for d in self.t["source_documents"] if d["source_id"] == s["id"]]
        dids = {d["id"] for d in docs}
        published = sum(1 for d in docs if d["current_version_id"] and not d["is_canceled"] and not d.get("archived_at"))
        anns = sum(1 for a in self.t["announcements"] if a.get("document_id") in dids)
        vers = [v for v in self.t["document_versions"] if v["document_id"] in dids]
        vids = {v["id"] for v in vers}
        chunks = [c for c in self.t["document_chunks"] if c["version_id"] in vids]
        searchable = sum(1 for _c, _v, _d, src in self._searchable() if src["id"] == s["id"])
        jobs = [j for j in self.t["ingestion_jobs"] if j.get("source_id") == s["id"]]
        running = sum(1 for j in jobs if j["status"] == "running")
        blockers = []
        if published:
            blockers.append(f"published: {published} document(s) are live; withdraw or archive them (or archive the "
                            "source) first")
        if anns:
            blockers.append("announcement: this source backs announcements; cancel those announcements instead")
        if running:
            blockers.append("busy: a job for this source is running; try again when it finishes")
        return dict(eligible=not blockers, blockers=blockers, title=s["title"], organization=s["organization"],
                    source_type=s["source_type"], is_active=s["is_active"], is_archived=bool(s.get("archived_at")),
                    documents=len(docs), published_documents=published, versions=len(vers),
                    approved_versions=sum(1 for v in vers if v["was_approved"]), chunks=len(chunks),
                    indexed_chunks=sum(1 for c in chunks if c.get("embedding") is not None),
                    searchable_chunks=searchable, is_searchable=searchable > 0, jobs=len(jobs),
                    queued_jobs=sum(1 for j in jobs if j["status"] == "queued"), running_jobs=running,
                    storage_files=self._exclusive_paths(vids, {j["id"] for j in jobs}),
                    requires_destructive_confirmation=bool(docs), recommended_action="archive" if docs else "delete")

    def _rpc_delete_source(self, p_source_id: str, p_actor: str, p_reason: str, p_confirm_title: str,
                           p_confirm_destructive: bool = False) -> Row:
        p = next((x for x in self.t["profiles"] if x["id"] == p_actor), None)
        if not p or p["role"] != "super_admin":
            raise Forbidden("forbidden: only a super_admin can permanently delete sources")
        if not p_reason or len(p_reason.strip()) < 5:
            raise ValidationFailed("a deletion reason (at least 5 characters) is required")
        s = self._src(p_source_id)
        if not s:
            raise NotFound("source not found")
        if (p_confirm_title or "").strip() != s["title"].strip():
            raise ValidationFailed("confirmation does not match the source title")
        check = self._rpc_source_delete_check(p_source_id)
        if not check["eligible"]:
            raise InvalidState("; ".join(check["blockers"]))
        if check["requires_destructive_confirmation"] and not p_confirm_destructive:
            raise ValidationFailed(f"confirmation_required: this source has {check['documents']} document(s); confirm "
                                   "the destructive cleanup explicitly")
        docs = [d for d in self.t["source_documents"] if d["source_id"] == s["id"]]
        dids = {d["id"] for d in docs}
        vers = [v for v in self.t["document_versions"] if v["document_id"] in dids]
        vids = {v["id"] for v in vers}
        self._audit("source.delete", "knowledge_source", s["id"], p_actor, {
            "reason": p_reason, "title": s["title"], "organization": s["organization"], "source_type": s["source_type"],
            "original_url": s.get("original_url"), "chunks": check["chunks"], "jobs": check["jobs"],
            "storage_files": check["storage_files"],
            "documents": [{"document_id": d["id"], "title": d["title"], "canonical_url": d.get("canonical_url"),
                           "external_id": d.get("external_id"),
                           "versions": [{"version": v["version_number"], "status": v["verification_status"],
                                         "content_hash": v["content_hash"], "approved_by": v.get("approved_by")}
                                        for v in vers if v["document_id"] == d["id"]]} for d in docs]})
        canceled = 0
        for j in self.t["ingestion_jobs"]:
            if j.get("source_id") != s["id"]:
                continue
            if j["status"] == "queued":
                j.update(status="failed", error_code="source_deleted", error_message="The source was deleted.",
                         completed_at=now_iso(), locked_by=None)
                canceled += 1
            if j.get("document_id") in dids:
                j["document_id"] = None
            if j.get("version_id") in vids:
                j["version_id"] = None
            j.update(source_id=None, source_title=s["title"])
        self.t["document_chunks"] = [c for c in self.t["document_chunks"] if c["version_id"] not in vids]
        self.t["document_versions"] = [v for v in self.t["document_versions"] if v["document_id"] not in dids]
        self._drop_translations(dids)
        self.t["source_documents"] = [d for d in self.t["source_documents"] if d["id"] not in dids]
        self.t["document_suppressions"] = [x for x in self.t["document_suppressions"] if x["source_id"] != s["id"]]
        self.t["knowledge_sources"] = [x for x in self.t["knowledge_sources"] if x["id"] != s["id"]]
        return {**check, "deleted": True, "queued_jobs_canceled": canceled}

    def _rpc_knowledge_stats(self) -> Row:
        src = self.t["knowledge_sources"]
        vers = self.t["document_versions"]
        succ = [s["last_success_at"] for s in src if s.get("last_success_at")]
        return dict(
            sources_total=len(src), sources_active=sum(1 for s in src if s["is_active"]),
            sources_failed=sum(1 for s in src if s["status"] in ("failed", "blocked")),
            versions_pending=sum(1 for v in vers if v["verification_status"] == "pending_review"),
            versions_draft=sum(1 for v in vers if v["verification_status"] == "draft"),
            documents_approved=sum(1 for d in self.t["source_documents"] if d["current_version_id"] and not d["is_canceled"]),
            jobs_failed=sum(1 for j in self.t["ingestion_jobs"] if j["status"] == "failed"),
            jobs_queued=sum(1 for j in self.t["ingestion_jobs"] if j["status"] in ("queued", "running")),
            searchable_chunks=len(self._searchable()), latest_success_at=max(succ) if succ else None)


class MemoryFileStorage(FileStorage):
    def __init__(self) -> None:
        self.files: dict[str, tuple[bytes, str]] = {}

    def upload(self, path: str, data: bytes, content_type: str) -> None:
        self.files[path] = (data, content_type)

    def download(self, path: str) -> bytes:
        if path not in self.files:
            raise NotFound("stored file not found")
        return self.files[path][0]

    def remove(self, path: str) -> None:
        self.files.pop(path, None)


def seed_categories(store: MemoryStore) -> None:
    from app.core.constants import CATEGORIES

    for slug, name, desc, order in CATEGORIES:
        store.insert("categories", dict(slug=slug, name=name, description=desc, sort_order=order))
    # migration 0014 seeds the proactive agent jobs, all disabled
    for agent_id, task_type, minutes in (("announcement", "announcement_digest", 720), ("scholarship", "scholarship_scan", 1440),
                                         ("events", "event_digest", 720), ("career", "career_scan", 1440)):
        store.insert("agent_schedules", dict(agent_id=agent_id, task_type=task_type, interval_minutes=minutes))
    # migration 0015: official-source monitoring, disabled
    for agent_id, task_type, minutes in (("announcement", "announcement_discovery", 720),
                                         ("scholarship", "opportunity_discovery", 1440)):
        store.insert("agent_schedules", dict(agent_id=agent_id, task_type=task_type, interval_minutes=minutes, params=dict(
            max_items_per_source=10, max_sources=5, notify_admins=True, summarize_new=False, review="admin")))
    # migration 0017: monitoring of the other desks, disabled
    for agent_id, task_type, minutes in (("immigration", "guidance_discovery", 2880), ("academic", "guidance_discovery", 1440),
                                         ("topik", "guidance_discovery", 2880), ("events", "event_discovery", 1440),
                                         ("career", "opportunity_discovery", 1440)):
        store.insert("agent_schedules", dict(agent_id=agent_id, task_type=task_type, interval_minutes=minutes, params=dict(
            max_items_per_source=10, max_sources=5, notify_admins=True, summarize_new=False, review="admin")))
    # migration 0019: untouched, disabled schedules become weekly with a stagger
    stagger = {("announcement", "announcement_discovery"): 0, ("scholarship", "opportunity_discovery"): 20,
               ("career", "opportunity_discovery"): 40, ("events", "event_discovery"): 60,
               ("immigration", "guidance_discovery"): 80, ("academic", "guidance_discovery"): 100,
               ("topik", "guidance_discovery"): 120, ("announcement", "announcement_digest"): 180,
               ("scholarship", "scholarship_scan"): 200, ("events", "event_digest"): 220, ("career", "career_scan"): 240}
    for row in store.t["agent_schedules"]:
        k = (row["agent_id"], row["task_type"])
        if k in stagger and not row.get("updated_by") and not row.get("enabled"):
            row["interval_minutes"] = 10080
            row["params"] = dict(row.get("params") or {}) | {"stagger_minutes": stagger[k]}
    # migration 0020: the monitoring desks become daily, at their Korea-time slot (still disabled)
    from app.services.agents.monitoring import PLAN, PLAN_PARAMS

    for agent_id, task_type, time_kst in PLAN:
        row = next((r for r in store.t["agent_schedules"] if r["agent_id"] == agent_id and r["task_type"] == task_type), None)
        if row is None:
            new = store.insert("agent_schedules", dict(agent_id=agent_id, task_type=task_type, interval_minutes=1440,
                                                       params={"review": "admin"}))
            row = next(r for r in store.t["agent_schedules"] if r["id"] == new["id"])
        if not row.get("updated_by") and not row.get("enabled"):
            params = {k: v for k, v in (row.get("params") or {}).items() if k != "stagger_minutes"}
            row.update(interval_minutes=1440, next_run_at=None, params=params | PLAN_PARAMS | {"time_kst": time_kst})


_ = timedelta
