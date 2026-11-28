# Final test report — release `release/sch-hub-final-2026-11-30`

Every row was run and its output read on 2026-11-27/28 (unit and integration rows re-run on 2026-11-28 after the
announcement fix, docs/final-release/INCIDENT-NO-PENDING-VERSION.md). "Local" = the school workstation (scratch PostgreSQL, local stack,
never production). "Hosted" = the live production site, read-only, no login.

## Local verification (the release code)

| Suite | Passed | Failed | Skipped | Not run | Environment | Evidence |
|---|---|---|---|---|---|---|
| backend unit / component | **1,082** | 0 | 57 | — | backend venv, in-memory store | `pytest tests/` (the skips are integration tests needing a database, and one freeze test needing the gitignored corpus) |
| frontend unit | **261** | 0 | 0 | — | vitest | `npx vitest run`; `tsc --noEmit` and `eslint` clean |
| PostgreSQL integration (all migrations) | **104** | 0 | 9 | — | scratch PostgreSQL 17 + pgvector + PostgREST | 100 before the announcement fix (same tree as `research/rag-reliability-v2`) + 4 new |
| PostgreSQL integration, **production schema (0001–0015 only)** | **97** | 0 | 16 | — | same, database rebuilt without 0016–0019 | the 7 extra skips are the 0016 / 0017 feature tests |
| every parameter-free GET endpoint × 5 roles at schema 0015 | 210 calls | **0 server errors** | — | — | same | 119 × 200, 84 × 401/403 (correct refusals), 7 × 404 |
| SQL behaviour suites (RLS, lifecycle, budgets, …) | **15** | 0 | 0 | — | scratch PostgreSQL | run by `scratch_db.sh start` |
| source visibility (draft, pending, superseded, cancelled, archived, expired, future, inactive) | **6** tests, 8 states | 0 | 0 | — | real PostgreSQL | `tests/integration/test_rag_v2_visibility.py` |
| browser journeys (setup, chats, admin, office, escalation) | **114** | 1 | 0 | announcement, pdf, visa, career, scholarship, gpu, autonomy (not affected by the release changes; RC: 168 / 168) | local stack, Chromium, Qwen on the GPU, production web build | the one failure: the Chinese desk's answer did not arrive within 60 s (timeout, not a wrong answer); re-run of `chats`: **15 / 15** |
| RAG retrieval / answer / injection evaluations | see reports | — | — | Gemini runs (no key) | memory + PostgreSQL, local proxy model | `docs/research/rag-v2/` |
| Gemini usage-limit and fallback tests | in the backend unit count | 0 | — | live Gemini test (no key) | mocked provider | `test_cost_defaults.py`, budget and fallback tests |
| translation approval, Release 1 scope, deadline expiry | in the unit / browser counts | 0 | — | — | | `test_release1_translation_scope.py`, `test_opportunity_expiry.py`, browser journey G (RC) |
| secret-pattern scan of the release diff | clean | — | — | gitleaks (not installed) | `git diff origin/main` | no key, token or private key pattern; `.env.example` placeholders only |

## Announcement translation routing (branch `feature/announcement-auto-translation`, 2026-11-28)

TranslateGemma 12B on the GPU worker translates announcements; Gemini only with `TRANSLATION_FALLBACK_TO_GEMINI=true`.
Details: ANNOUNCEMENT-TRANSLATION.md. Local only; no Gemini tokens used (recording fakes assert zero calls).

| Suite | Passed | Failed | Skipped | Environment |
|---|---|---|---|---|
| backend unit / component | **1,107** | 0 | 63 | backend venv, in-memory store |
| of which `test_announcement_translation_routing.py` (test list A–T) | 25 | 0 | 0 | same |
| real worker client ↔ API, mocked Ollama | 35 | 0 | 0 | `tests/integration/test_gpu_worker_integration.py` |
| PostgreSQL integration, all migrations | **109** | 0 | 9 | scratch PostgreSQL 17 + PostgREST |
| PostgreSQL integration, **production schema 0001–0015** | **99** | 0 | 19 | same, without 0016–0019 |
| SQL behaviour suites | all | 0 | 0 | `scratch_db.sh start` |
| web unit (vitest), type check, lint | **268** | 0 | 0 | clean, clean |
| browser journeys `gpu` + `autotr`, **real TranslateGemma 12B on the RTX 4070**, local stack | **32 / 32** | 0 | — | Indonesian + English drafts in 6.5 s; screenshots `screenshots/translation/` |
| peak memory, 40 translations, `main` vs branch | 104–105 MB both | — | — | in-memory store; no new dependency |

## GPU worker connection readiness (2026-11-28, same branch)

| Check | Result | Evidence |
|---|---|---|
| backend unit / component | **1,116** passed, 0 failed, 63 skipped | `pytest tests/` |
| real worker program ↔ API, stand-in Ollama (busy GPU, out of memory, wrong model, expired token, …) | 40 / 40 | `tests/integration/test_gpu_worker_integration.py` |
| PostgreSQL integration: full schema / 0015 / 0015 + 0016 | 114 / 99 / **112** passed, 0 failed | scratch PostgreSQL + PostgREST |
| migration 0016 applied twice on a 0015 copy, readiness SQL | 20 / 20 checks true | `docs/owner/sql/check-gpu-worker-readiness.sql` |
| browser journey `gpuops`, real worker process + TranslateGemma 12B on the RTX 4070 | **34 / 34** | `evidence/gpu-worker-e2e-2026-11-28.log` |
| TranslateGemma 12B, six release directions (synthetic notices, AI-written references) | 12 / 12 drafts, 0 errors, median 2.5–2.9 s, peak GPU memory 9.7 GB; 5 check flags, all dates written another way | `evidence/translategemma-12b-6-directions-2026-11-28.txt` |
| web unit, type check | 268 / 268, clean | vitest, tsc |

## Automatic AI Office source monitoring (branch `feature/agent-source-monitoring`, 2026-11-28)

Every website was a mock or a synthetic copy; no live crawl was run. Details: `docs/owner/MONITORING.md`.

| Check | Result | Evidence |
|---|---|---|
| backend unit / component | **1,139** passed, 0 failed, 68 skipped | `pytest tests/` |
| new `tests/test_automatic_monitoring.py` (the request's 16 scenarios, plan, slots, missed runs, stop, pause, overview) | 23 / 23 | |
| PostgreSQL integration: full schema 0001–0020 / production 0015 / 0015 + 0020 | **118** / 104 / **108** passed, 0 failed | scratch PostgreSQL + PostgREST |
| SQL behaviour suites incl. `behavior_test_daily_monitoring.sql`; 0020 applied twice on a 0015 copy | all passed | `scripts/run_sql_tests.sh` |
| readiness SQL on 0015 + 0020 | 8 / 8 "needed" true; the 4 optional rows false (0017 / 0018 absent) | `docs/owner/sql/check-monitoring-readiness.sql` |
| browser journey `monitor`: real workflow script, 3 simultaneous hook calls, emergency stop, API killed during a check and restarted | **30 / 30** | `evidence/monitoring-e2e-2026-11-28.log` |
| web unit, type check, lint | **274 / 274**, clean, clean | vitest, tsc, eslint |

## Hosted verification (production, read-only, 2026-11-28)

| Check | Result |
|---|---|
| API `/health`, `/api/v1/assistant/status` | 200; Supabase configured; answer generation enabled |
| public API: categories, Knowledge Center, announcements | 200; 11 categories, 21 documents, 7 announcements |
| 10 public pages incl. `/ai-office`, `?lang=ko` | 200 (`/assistant`, `/admin` redirect when signed out) |
| one RAG question (Korean, residence-card fee) | correct answer (35,000원 since 2025-01-01), Korean, correct citation, 27.6 s |
| signed-in journeys, admin, review, AI usage card | **not run** (no test account on this workstation) |
| the release itself on production | **not run** (not deployed; see DEPLOYMENT-STATUS.md) |

The hosted checks describe the currently deployed `main`, not this release.
