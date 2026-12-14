"""Read-only public views: only approved, published, non-private content is ever returned."""
from __future__ import annotations

from datetime import date
from typing import Any

from app.core.constants import CATEGORIES
from app.core.errors import NotFound
from app.repositories.base import FileStorage, Query, Store, get_many, get_one
from app.services.announcements import AnnouncementService, compute_status, excerpt, today_kst
from app.services.document_attachments import public_details
from app.services.ingestion.normalize import content_hash
from app.services.originals import DOCX_MIME, PDF_MIME, docx_preview_html, file_kind, original_info
from app.services.translation.auto import public_view

PRIVATE_SOURCE_FILTER = {"authority_type": "supporter_submitted"}


class PublicService:
    def __init__(self, store: Store, announcements: AnnouncementService, storage: FileStorage | None = None):
        self.store = store
        self.ann = announcements
        self.storage = storage

    # ---------------------------------------------------------- categories
    def categories(self, with_counts: bool) -> list[dict[str, Any]]:
        counts_docs: dict[str, int] = {}
        counts_ann: dict[str, int] = {}
        if with_counts:
            anns, _ = self.store.select("announcements", Query(eq={"publication_status": "published"},
                                                                cols="id,category"))
            for a in anns:
                counts_ann[a["category"]] = counts_ann.get(a["category"], 0) + 1
            for d in self._public_documents_all():
                counts_docs[d["_category"]] = counts_docs.get(d["_category"], 0) + 1
        return [dict(slug=s, name=n, description=d, sort_order=o,
                     document_count=counts_docs.get(s, 0) if with_counts else None,
                     announcement_count=counts_ann.get(s, 0) if with_counts else None)
                for s, n, d, o in CATEGORIES]

    # -------------------------------------------------------- announcements
    def _source_ref(self, source: dict[str, Any] | None, doc: dict[str, Any] | None) -> dict[str, Any]:
        if not source:
            return dict(title=None, organization=None, url=None, authority_type=None, scope=None)
        return dict(title=source["title"], organization=source["organization"],
                    url=source.get("original_url") or (doc or {}).get("canonical_url"),
                    authority_type=source["authority_type"], scope=source["scope"])

    def _approved_translations(self, rows: list[dict[str, Any]], bodies: dict[str, str]
                               ) -> dict[str, dict[str, dict[str, Any]]]:
        """announcement id -> {language: what students may see} for every row, in ONE query (no per-card lookups).
        Each row passes ``public_view``: reviewer-approved, made from exactly the current original (content hash), not
        outdated. Queued, machine, draft, in-review, rejected and stale rows never appear."""
        if not rows:
            return {}
        found, _ = self.store.select("announcement_translations", Query(
            in_={"announcement_id": [a["id"] for a in rows]},
            eq={"translation_status": "human_approved", "is_outdated": False}))
        by_ann: dict[str, list[dict[str, Any]]] = {}
        for t in found:
            by_ann.setdefault(t["announcement_id"], []).append(t)
        out: dict[str, dict[str, dict[str, Any]]] = {}
        for a in rows:
            body = bodies.get(a["id"], "")
            h = content_hash(f"{a['title']}\n\n{body}")
            views = {t["language_code"]: public_view(a, body, h, t["language_code"], t) for t in by_ann.get(a["id"], [])}
            out[a["id"]] = {lang: v for lang, v in views.items() if v is not None}
        return out

    def _summaries(self, rows: list[dict[str, Any]]) -> list[dict[str, Any]]:
        docs = get_many(self.store, "source_documents", [r["document_id"] for r in rows])
        sources = get_many(self.store, "knowledge_sources", [d["source_id"] for d in docs.values()])
        versions = get_many(self.store, "document_versions",
                            [d.get("current_version_id") for d in docs.values()])
        bodies = {r["id"]: (versions.get((docs.get(r["document_id"]) or {}).get("current_version_id")) or {})
                  .get("extracted_text") or "" for r in rows}
        approved = self._approved_translations(rows, bodies)
        today = today_kst()
        out = []
        for a in rows:
            doc = docs.get(a["document_id"]) or {}
            ver = versions.get(doc.get("current_version_id")) or {}
            src = sources.get(doc.get("source_id"))
            published = ver.get("source_published_at") or a.get("approved_at") or a["created_at"]
            out.append(dict(
                id=a["id"], title=a["title"], category=a["category"], target_audience=a.get("target_audience"),
                event_date=a.get("event_date"), deadline=a.get("deadline"), published_at=published,
                status=compute_status(a.get("valid_from"), a.get("deadline"), today),
                original_language=a["original_language"],
                available_languages=sorted({a["original_language"], *approved.get(a["id"], {})}),
                excerpt=excerpt(ver.get("extracted_text", "")), is_test_data=a["is_test_data"],
                source=self._source_ref(src, doc),
                _ver=ver, _doc=doc, _approved=approved.get(a["id"], {})))
        return out

    def list_announcements(self, *, q: str | None, category: str | None, language: str | None, status: str | None,
                           page: int, size: int, display_language: str | None = None
                           ) -> tuple[list[dict[str, Any]], int]:
        today = today_kst().isoformat()
        eq: dict[str, Any] = {"publication_status": "published"}
        if category:
            eq["category"] = category
        gt: dict[str, Any] = {}
        lt: dict[str, Any] = {}
        gte: dict[str, Any] = {}
        in_: dict[str, list[Any]] = {}
        is_null: dict[str, bool] = {}
        # status filter -> date predicates (deadline is a date: "active" includes today)
        if status == "expired":
            lt["deadline"] = today
        elif status == "upcoming":
            gt["valid_from"] = today
        elif status == "active":
            gte["deadline"] = today  # NULL deadlines handled below
        or_eq: list[tuple[str, Any]] = []
        if language:
            ids = {r["announcement_id"] for r in self.store.select("announcement_translations", Query(
                eq={"language_code": language, "translation_status": "human_approved", "is_outdated": False},
                cols="announcement_id"))[0]}
            if language == "ko":
                or_eq = [("original_language", "ko")]
            else:
                in_["id"] = list(ids) or ["00000000-0000-0000-0000-000000000000"]
        rows, total = self._query_announcements(eq, gt, lt, gte, in_, is_null, or_eq, q, status, page, size)
        out = []
        for s, a in zip(self._summaries(rows), rows, strict=True):
            # the reader's language: approved title AND preview, or the original (display_language says which)
            tr = s["_approved"].get(display_language) if display_language else None
            s.update(display_title=tr["title"] if tr else None, display_title_status=tr["status"] if tr else None,
                     display_excerpt=excerpt(tr["body"]) if tr else None,
                     display_language=display_language if tr else a["original_language"])
            out.append({k: v for k, v in s.items() if not k.startswith("_")})
        return out, total

    def _query_announcements(self, eq, gt, lt, gte, in_, is_null, or_eq, q, status, page, size):  # type: ignore[no-untyped-def]
        # "active" must also admit announcements without a deadline, which a single AND filter cannot express,
        # so filter by status after fetching candidates (announcement volume is small) and paginate in memory.
        query = Query(eq=eq, gt=gt, lt=lt, in_=in_, is_null=is_null, or_eq=or_eq,
                      or_ilike=[("title", q), ("target_audience", q)] if q else [],
                      order=[("created_at", True)])
        rows, _ = self.store.select("announcements", query)
        if status:
            today = today_kst()
            rows = [r for r in rows if compute_status(r.get("valid_from"), r.get("deadline"), today) == status]
        total = len(rows)
        rows.sort(key=lambda r: (r.get("approved_at") or r["created_at"]), reverse=True)
        start = (page - 1) * size
        return rows[start : start + size], total

    def get_announcement(self, announcement_id: str, language: str | None = None) -> dict[str, Any]:
        a = get_one(self.store, "announcements", id=announcement_id)
        if a is None or a["publication_status"] != "published":
            raise NotFound("Announcement not found.")
        s = self._summaries([a])[0]
        ver = s.pop("_ver")
        s.pop("_doc")
        approved = s.pop("_approved")
        if not ver:
            raise NotFound("Announcement not found.")
        # ``body`` is always the approved original; ``translation`` only a reviewer-approved translation of exactly
        # that text (None = no translation to show for ``language``)
        s.update(body=ver["extracted_text"], source_published_at=ver.get("source_published_at"),
                 verified_at=ver.get("approved_at"), version_id=ver["id"],
                 translations=[dict(language=lang, title=v["title"], body=v["body"], translation_status="human_approved",
                                    reviewed_at=v["reviewed_at"]) for lang, v in sorted(approved.items())],
                 translation=approved.get(language) if language else None, requested_language=language)
        return s

    # ------------------------------------------------------------ knowledge
    def _eligible_sources(self, category: str | None, scope: str | None) -> dict[str, dict[str, Any]]:
        eq: dict[str, Any] = {"is_active": True}
        if category:
            eq["category"] = category
        if scope:
            eq["scope"] = scope
        rows, _ = self.store.select("knowledge_sources", Query(eq=eq, neq=PRIVATE_SOURCE_FILTER))
        # approved staff announcements relayed via KakaoTalk are public; raw chats never are (they are not documents)
        return {r["id"]: r for r in rows if r["source_type"] != "kakao_message"
                or r["authority_type"] == "staff_communication"}

    def approved_documents_for_sources(self, source_ids: list[str]) -> dict[str, str]:
        """source id -> id of a PUBLIC Knowledge Center document of that source whose current version is approved
        (the same rules as the Knowledge Center)."""
        if not source_ids:
            return {}
        sources = self._eligible_sources(None, None)
        ids = [i for i in source_ids if i in sources and sources[i]["authority_type"] != "supporter_submitted"]
        if not ids:
            return {}
        docs, _ = self.store.select("source_documents", Query(
            in_={"source_id": ids}, eq={"is_canceled": False}, neq={"document_type": "announcement"},
            is_null={"current_version_id": False, "archived_at": True}))
        versions = get_many(self.store, "document_versions", [d["current_version_id"] for d in docs])
        out: dict[str, str] = {}
        for d in docs:
            if (versions.get(d["current_version_id"]) or {}).get("verification_status") == "approved":
                out.setdefault(d["source_id"], d["id"])
        return out

    def _public_documents_all(self) -> list[dict[str, Any]]:
        sources = self._eligible_sources(None, None)
        if not sources:
            return []
        docs, _ = self.store.select("source_documents", Query(
            in_={"source_id": list(sources)}, eq={"is_canceled": False}, neq={"document_type": "announcement"},
            is_null={"current_version_id": False, "archived_at": True}))
        return [{**d, "_category": sources[d["source_id"]]["category"]} for d in docs]

    def list_documents(self, *, q: str | None, category: str | None, scope: str | None, page: int, size: int,
                       authority: str | None = None) -> tuple[list[dict[str, Any]], int]:
        sources = self._eligible_sources(category, scope)
        if authority:
            sources = {k: v for k, v in sources.items() if v["authority_type"] == authority}
        if not sources:
            return [], 0
        docs, total = self.store.select("source_documents", Query(
            in_={"source_id": list(sources)}, eq={"is_canceled": False}, neq={"document_type": "announcement"},
            is_null={"current_version_id": False, "archived_at": True}, or_ilike=[("title", q)] if q else [],
            order=[("updated_at", True)], limit=size, offset=(page - 1) * size), count=True)
        versions = get_many(self.store, "document_versions", [d["current_version_id"] for d in docs])
        return [self._doc_summary(d, sources[d["source_id"]], versions.get(d["current_version_id"], {}))
                for d in docs], total or 0

    @staticmethod
    def _doc_summary(d: dict[str, Any], s: dict[str, Any], v: dict[str, Any]) -> dict[str, Any]:
        from app.services.retrieval.service import stale_info

        return dict(id=d["id"], title=d["title"], category=s["category"], organization=s["organization"],
                    scope=s["scope"], authority_type=s["authority_type"], language=d["language"],
                    source_type=s["source_type"],
                    # the document's own URL (e.g. an individual notice) is the citation; fall back to the source URL
                    source_url=d.get("canonical_url") or s.get("original_url"),
                    source_published_at=v.get("source_published_at"), verified_at=v.get("approved_at"),
                    valid_until=v.get("valid_until"), excerpt=excerpt(v.get("extracted_text", "")),
                    version_id=v.get("id"),
                    **stale_info(v.get("approved_at"), s["category"], s.get("stale_after_days")))

    def _public_doc(self, document_id: str) -> tuple[dict[str, Any], dict[str, Any], dict[str, Any]]:
        """(document, source, current approved version) of a PUBLIC Knowledge Center document, else NotFound."""
        d = get_one(self.store, "source_documents", id=document_id)
        if d is None or d["is_canceled"] or d.get("archived_at") or not d["current_version_id"] \
                or d["document_type"] == "announcement":
            raise NotFound("Document not found.")
        s = get_one(self.store, "knowledge_sources", id=d["source_id"])
        if s is None or not s["is_active"] or s["authority_type"] == "supporter_submitted" \
                or (s["source_type"] == "kakao_message" and s["authority_type"] != "staff_communication"):
            raise NotFound("Document not found.")
        v = get_one(self.store, "document_versions", id=d["current_version_id"])
        if v is None or v["verification_status"] != "approved":
            raise NotFound("Document not found.")
        return d, s, v

    def original_file(self, document_id: str) -> tuple[bytes, str, str]:
        """(bytes, filename, media type) of the CURRENT approved version's original file of a public document.
        Older versions, drafts and private documents are never served."""
        d, _s, v = self._public_doc(document_id)
        f = v.get("original_file") or {}
        kind = file_kind(f) if f.get("storage_path") else None
        if kind is None or self.storage is None:
            raise NotFound("The original file of this document is not available.", code="original_unavailable")
        try:
            data = self.storage.download(f["storage_path"])
        except Exception as exc:  # noqa: BLE001 - missing object / storage outage: a clear 404, never a 500
            raise NotFound("The original file could not be loaded from storage.", code="original_unavailable") from exc
        mime = PDF_MIME if kind == "pdf" else DOCX_MIME if kind == "docx" else "text/plain; charset=utf-8"
        return data, f.get("filename") or f"{d['title'][:80]}.{kind}", mime

    def original_preview(self, document_id: str) -> dict[str, Any]:
        """Formatted preview of a Word original (see app.services.originals)."""
        d, _s, v = self._public_doc(document_id)
        if file_kind(v.get("original_file") or {}) != "docx":
            raise NotFound("A formatted preview exists only for Word documents.", code="preview_unavailable")
        data, _name, _mime = self.original_file(document_id)
        try:
            return docx_preview_html(data, d["title"])
        except Exception as exc:  # noqa: BLE001 - a damaged file: the page offers the download instead
            raise NotFound("This Word file cannot be previewed; download the original instead.",
                           code="preview_unavailable") from exc

    def get_document(self, document_id: str) -> dict[str, Any]:
        d, s, v = self._public_doc(document_id)
        out = self._doc_summary(d, s, v)
        sd = v.get("structured_data") or {}
        # only reviewer/submitter-confirmed facts are shown publicly (never raw detections or OCR guesses)
        facts = {k: f["value"] for k, f in (sd.get("fields") or {}).items()
                 if isinstance(f, dict) and f.get("confirmed") and f.get("value") not in (None, "")}
        meta = public_details(v, d)      # attachments of the approved version, never of one that waits for approval
        out.update(content=v["extracted_text"], version_id=v["id"], version_number=v["version_number"],
                   key_facts=facts, attachments=meta.get("attachments") or [],
                   notice_no=meta.get("notice_no"), original=original_info(d, s, v))
        return out


_ = date
