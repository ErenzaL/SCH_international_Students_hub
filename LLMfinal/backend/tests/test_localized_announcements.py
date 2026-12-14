"""The reader's language controls announcement titles AND previews everywhere a list is shown (Home, Announcements,
AI Office), and the detail page always keeps the approved original. Only reviewer-approved translations of exactly the
current original are ever returned; one query serves a whole page (no per-card lookups)."""
from __future__ import annotations

from datetime import date, timedelta

import pytest

from app.repositories.base import Query, get_one
from tests.test_announcements import create
from tests.test_approved_source import pending_edit
from tests.test_document_translations import assign

KO = ("기말평가 안내", "[2026학년도 2학기 기말평가 안내]\n\n기말평가 기간: 2026. 12. 7.(월) ~ 12. 11.(금)\n문의: 학사팀")
EN = ("Final Exam Guidelines", "[Guidance for the Final Exam in the Second Semester of 2026]\n\n"
      "Final exam period: December 7, 2026 (Monday) ~ December 11 (Friday)\nQuestions: Academic Affairs Team")
ID = ("Panduan Ujian Akhir Semester", "[Panduan Ujian Akhir Semester Genap 2026]\n\n"
      "Periode ujian akhir: 7 Desember 2026 (Senin) ~ 11 Desember (Jumat)\nPertanyaan: Tim Akademik")
DEADLINE = str(date.today() + timedelta(days=10))


def publish(env, title=KO[0], body=KO[1], **kw):  # type: ignore[no-untyped-def]
    a = create(env, submit=True, title=title, body=body, deadline=DEADLINE, **kw)
    r = env.client.post(f"/api/v1/admin/announcements/{a['id']}/approve", headers=env.auth("admin"), json={})
    assert r.status_code == 200, r.text
    return get_one(env.store, "announcements", id=a["id"])


def approve(env, aid: str, lang: str, title: str, body: str) -> None:  # type: ignore[no-untyped-def]
    """The real review workflow: a language reviewer saves, submits and approves the translation."""
    if not env.store.select("supporter_languages", Query(eq={"supporter_id": env.users["supporter"],
                                                                  "language_code": lang}))[0]:
        assign(env, "supporter", lang)
    url = f"/api/v1/admin/announcements/{aid}/translations/{lang}"
    r = env.client.put(url, headers=env.auth("supporter"), json={"title": title, "body": body, "submit": True})
    assert r.status_code == 200, r.text
    r = env.client.post(f"{url}/approve", headers=env.auth("supporter"), json={"original_verified": True})
    assert r.status_code == 200, r.text


def listing(env, lang: str | None, **params) -> list[dict]:  # type: ignore[no-untyped-def, type-arg]
    if lang:
        params["display_language"] = lang
    r = env.client.get("/api/v1/announcements", params=params)
    assert r.status_code == 200, r.text
    return r.json()["items"]


def detail(env, aid: str, lang: str | None) -> dict:  # type: ignore[no-untyped-def, type-arg]
    r = env.client.get(f"/api/v1/announcements/{aid}", params={"lang": lang} if lang else None)
    assert r.status_code == 200, r.text
    return r.json()


def set_row(env, aid: str, lang: str, **values) -> None:  # type: ignore[no-untyped-def]
    if not env.store.update("announcement_translations", values, {"announcement_id": aid, "language_code": lang}):
        env.store.insert("announcement_translations", dict(announcement_id=aid, language_code=lang) | values)


@pytest.fixture
def bilingual(env):  # type: ignore[no-untyped-def]
    a = publish(env)
    approve(env, a["id"], "en", *EN)
    approve(env, a["id"], "id", *ID)
    return a


@pytest.mark.parametrize("lang,text", [("en", EN), ("id", ID)])
def test_list_shows_the_approved_title_and_preview_in_the_reader_language(env, bilingual, lang, text):
    [item] = listing(env, lang, status="active", page_size=20)
    assert item["display_title"] == text[0] and item["display_title_status"] == "verified"
    assert item["display_excerpt"].startswith(text[1].split("\n")[0]) and "기말평가" not in item["display_excerpt"]
    assert item["display_language"] == lang
    # the original stays available and nothing else changes: same id (link), dates, source, original title / excerpt
    assert item["id"] == bilingual["id"] and item["deadline"] == DEADLINE and item["title"] == KO[0]
    assert item["excerpt"].startswith("[2026학년도") and item["original_language"] == "ko"
    assert item["available_languages"] == ["en", "id", "ko"]


def test_korean_reader_sees_the_original(env, bilingual):
    [item] = listing(env, "ko")
    assert item["display_title"] is None and item["display_excerpt"] is None and item["display_language"] == "ko"
    assert item["title"] == KO[0]


@pytest.mark.parametrize("lang", ["vi", "zh-CN"])
def test_missing_translation_falls_back_to_the_original(env, bilingual, lang):
    [item] = listing(env, lang)
    assert item["display_title"] is None and item["display_excerpt"] is None
    assert item["display_language"] == "ko"                      # the client labels this as "translation not available"
    d = detail(env, bilingual["id"], lang)
    assert d["translation"] is None and d["body"] == KO[1] and d["title"] == KO[0]


def test_an_announcement_without_any_approved_translation(env):
    a = publish(env, title="장학금 신청 안내", body="신청 기간은 12월 1일부터입니다.")
    [item] = listing(env, "en")
    assert item["display_title"] is None and item["display_language"] == "ko" and item["available_languages"] == ["ko"]
    assert detail(env, a["id"], "en")["translation"] is None


@pytest.mark.parametrize("status", ["todo", "machine_draft", "needs_review", "in_review", "changes_requested", "rejected"])
def test_unapproved_translations_are_never_shown(env, status):
    a = publish(env)
    h = env.app.state.services.translations.original(a["id"])["content_hash"]
    set_row(env, a["id"], "en", title="LEAKED TITLE", body="LEAKED BODY", translation_status=status,
            source_content_hash=h, is_outdated=False, provider="ollama", model="translategemma:12b")
    [item] = listing(env, "en")
    assert item["display_title"] is None and item["display_excerpt"] is None and "en" not in item["available_languages"]
    d = detail(env, a["id"], "en")
    assert d["translation"] is None and d["translations"] == []
    assert "LEAKED" not in str(listing(env, "en")) + str(d)
    assert [x["id"] for x in listing(env, None, language="en")] == []       # nor through the language filter


def test_a_queued_machine_translation_is_not_shown(env, bilingual):
    # a new machine job for an approved language never replaces what students see, and a queued language shows nothing
    set_row(env, bilingual["id"], "vi", title="", body="", translation_status="todo", is_outdated=False)
    [item] = listing(env, "vi")
    assert item["display_title"] is None and item["available_languages"] == ["en", "id", "ko"]


def test_stale_translations_disappear_when_the_original_is_updated(env, bilingual):
    v = pending_edit(env, bilingual, text="수정된 기말평가 안내입니다. 기간: 2026. 12. 14. ~ 12. 18.")
    # while the edit waits, the approved original and its translations stay valid
    assert listing(env, "en")[0]["display_title"] == EN[0]
    assert env.client.post(f"/api/v1/admin/versions/{v['id']}/approve", headers=env.auth("admin"), json={}).status_code == 202
    for lang in ("en", "id"):
        [item] = listing(env, lang)
        assert item["display_title"] is None and item["display_excerpt"] is None and item["display_language"] == "ko"
        assert item["available_languages"] == ["ko"]
        d = detail(env, bilingual["id"], lang)
        assert d["translation"] is None and d["translations"] == [] and d["body"].startswith("수정된")
    assert listing(env, None, language="en") == []


def test_a_translation_of_older_text_is_hidden_even_without_the_outdated_flag(env, bilingual):
    set_row(env, bilingual["id"], "en", source_content_hash="sha256:of-an-older-original", is_outdated=False)
    [item] = listing(env, "en")
    assert item["display_title"] is None and "en" not in item["available_languages"]
    d = detail(env, bilingual["id"], "en")
    assert d["translation"] is None and [t["language"] for t in d["translations"]] == ["id"]
    assert listing(env, "id")[0]["display_title"] == ID[0]              # the other language is unaffected


def test_detail_keeps_the_original_and_adds_the_approved_translation(env, bilingual):
    d = detail(env, bilingual["id"], "en")
    assert d["title"] == KO[0] and d["body"] == KO[1] and d["original_language"] == "ko"
    tr = d["translation"]
    assert tr["status"] == "verified" and tr["language"] == "en" and (tr["title"], tr["body"]) == EN
    assert tr["reviewed_at"] and d["requested_language"] == "en"
    assert [t["language"] for t in d["translations"]] == ["en", "id"]
    assert detail(env, bilingual["id"], "ko")["translation"] is None      # Korean: the original once, no translation


def test_one_query_serves_a_whole_page(env, monkeypatch):
    for i in range(6):
        a = publish(env, title=f"공지 {i}번 안내", body=f"본문 {i}번입니다. 신청 기간은 12월 1일부터입니다.")
        approve(env, a["id"], "en", f"Notice {i}", f"Body {i}. Applications open on December 1.")
    calls: list[str] = []
    real = env.store.select

    def counting(table, query=None, **kw):  # type: ignore[no-untyped-def]
        calls.append(table)
        return real(table, query, **kw) if query is not None else real(table, **kw)

    monkeypatch.setattr(env.store, "select", counting)
    items = listing(env, "en", page_size=20)
    assert [i["display_title"] for i in items] == [f"Notice {i}" for i in reversed(range(6))]
    assert calls.count("announcement_translations") == 1        # not one per card
    assert len(calls) <= 5                                       # announcements, documents, sources, versions, translations
