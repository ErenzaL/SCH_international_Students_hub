# Automatic AI Office source monitoring

Seven AI Office desks check their official sources on their own, once a day in Korea time. Each check runs without an
administrator clicking "Check now". New or changed notices become **review candidates**. Administrators are notified,
and nothing reaches students until an administrator sends an item to review and approves it in the Review Queue.

Branch `feature/agent-source-monitoring` (on top of `feature/announcement-auto-translation`). **Nothing is pushed,
deployed, enabled or changed in production.** Every production step below is yours.

```
GitHub Actions (free)                 Render API (free instance)                        Supabase
 agent-monitoring.yml, 04:47 KST  ──▶  POST /api/v1/internal/monitoring/tick  ──▶  agent_schedules (Korea-time slots)
 X-Cron-Secret; every 2 min while       queues the desks whose slot has come         agent_tasks (durable, SKIP LOCKED)
 a check runs, idle between slots       the API's worker thread runs each check ──▶  discovery_sources / discovered_items
                                        robots.txt, allowlist, 1 s between requests  admin_notifications
                                        no AI unless a desk turns summaries on       (candidates; nothing is published)
```

## 1. What existed (audit) and what was missing

| Piece | Before this branch | Gap found | Change |
|---|---|---|---|
| `AGENT_SCHEDULES_ENABLED` | Server master switch, default `false`, never set on Render | Off, so nothing ran on a schedule | Unchanged. You switch it on as an activation step |
| `CRON_SECRET` and `POST /internal/sync/run-due` | Daily at 05:00 KST via `scheduled-sync.yml`; also calls `run_due_schedules()` | Called once a day, often hours late. Nothing kept the free instance awake while a check ran | New `POST /internal/monitoring/tick` and `agent-monitoring.yml` |
| `agent_schedules` (0014) and the seeded schedules (0015, 0017, 0019) | Durable, per desk, all disabled | Weekly (0019), one shared anchor | 0020: daily, own Korea-time slot (`params.time_kst`) |
| Due-run logic | Fixed cadence; no catch-up count | Two calls at once could both queue; missed slots invisible | Compare-and-set claim, slot order, missed slots and lateness recorded |
| Duplicate prevention | "Check running" pre-check and an idempotency key | A race between a manual and a scheduled check was possible | 0020: unique index, one queued or running check per desk |
| Agent worker (`claim_agent_task`, heartbeat, stale re-queue) | Durable; recovers tasks after a restart | Timeout of 180 s for several sites | `MONITORING_TASK_TIMEOUT_SECONDS=600` for monitoring checks |
| `/admin/agent-schedules` | On/off and hours | No time of day, no Korea time | `time_kst` (inside the scheduler window), daily / 2 / 3 days / weekly |
| `/admin/discovery/sources` and the catalog (24 sources, validated 2026-11-27) | Allowlist, robots.txt, caps, back-off | Every source was re-read on every run; a refused site was retried after the back-off | Per-source minimum interval, shared reads, no automatic retry after a refusal |
| Background AI controls (budget, emergency stop, usage) | In place | Summary calls not labelled; a schedule's "summaries" setting was ignored (bug) | Fixed. Capped per check, logged with reason and cost, never paid twice |
| AI Office Sources tab and Admin → Agents | Sources, on/off, "off on the server" banner | No next check, failure reason, found / waiting counts or overview | New *Automatic monitoring* panel and a central **Monitoring** tab |
| Render configuration | Free web service, `JOB_EXECUTION=worker` | Free instances sleep about 15 minutes after the last request | The scheduler keeps calling while a check runs |

**Why the AI Office says "Automatic checks are switched off on the server":** the API reports
`schedules_enabled_on_server = AGENT_SCHEDULES_ENABLED`. That setting defaults to `false`, and every release so far
deliberately kept it unset. Three more things would have stopped automatic checks even with that switch on:
1. Every schedule was seeded disabled.
2. Production at 0015 has only Robo's and Leo's monitoring schedules. The other desks' schedules and the desk
   constraint that allows Yuna, Joon and Seo to have sources are in 0017.
3. The scheduler called the Hub once a day, and nothing kept the free instance awake while a check ran.

You can confirm the database part read-only with `docs/owner/sql/check-monitoring-readiness.sql`.

## 2. The schedule (Asia/Seoul)

| Desk | Agent | Check | Time (KST) | Frequency |
|---|---|---|---|---|
| Robo: general university announcements | `announcement` | `announcement_discovery` | 05:00 | daily |
| Leo: scholarships and opportunities | `scholarship` | `opportunity_discovery` | 05:10 | daily |
| Daniel: careers and internships | `career` | `opportunity_discovery` | 05:20 | daily |
| Mia: university and campus events | `events` | `event_discovery` | 05:30 | daily |
| Yuna: immigration and visa | `immigration` | `guidance_discovery` | 05:40 | daily |
| Joon: academic notices | `academic` | `guidance_discovery` | 05:50 | daily |
| Seo: TOPIK | `topik` | `guidance_discovery` | 06:00 | daily |

Robo goes first, so a notice it found on a general board is not raised again by a specialist desk. Items are one row
per URL, and title plus date catches copies.

**Admins can change each desk** in Admin → Agents → Monitoring → Edit, or on the desk's Sources tab:
- time, in 10-minute steps inside the scheduler window `MONITORING_WINDOW_KST` (default 05:00–08:00);
- frequency: daily, every 2 days, every 3 days, or weekly;
- on / off, with a confirmation.

**Rules every run follows:**
- **One check per desk at a time.** Unique index plus compare-and-set claim; a manual check during a scheduled one gets
  "already running".
- **Minimum interval per source.** After a successful check, a scheduled run leaves the source alone for
  `DISCOVERY_SOURCE_MIN_INTERVAL_HOURS` (20 h). A source can set its own `config.min_interval_hours` (1–168).
- **Two desks, one page.** The second desk reuses the first desk's read and makes no request.
- **Missed runs.** If the Hub was asleep, down, or GitHub started late, a slot that has passed runs **once** at the next
  call, in slot order. The next run goes back to the desk's Korea-time slot. Lateness and missed runs show on the
  dashboard.
- **Temporary failures** (timeout, connection, HTTP 5xx) are retried once inside the check after 20 s. Later runs back
  off 1 h, 2 h, 4 h … up to 24 h, and after 5 failures in a row the source is paused until an admin resets it.
- **Refusals** (robots.txt, 401, 403, a missing API key) are never retried automatically: an admin resets the source.
  HTTP 429 only backs off.
- **Emergency stop:** Admin → Agents → Monitoring → *Stop all automatic checks* (migration 0018), or
  `MONITORING_STOP=true` on the API. Waiting and running scheduled checks stop at their next step; manual checks stay
  possible.
- **Pause one desk:** Admin → Agents → Desks → Pause (0017).

## 3. Sources by desk

The prepared catalog is `backend/app/services/discovery/catalog.json`. It was validated live on 2026-11-27; this
branch did **not** crawl the real sites again: all tests used mock or synthetic copies. A source becomes active only
when an administrator adds it (Admin → Agents → Sources → *Prepared official sources*).

| Desk | Official sources (kind) |
|---|---|
| Robo | SCH 국제교육교류처 유학생 공지사항 (board) · 순천향대학교 공지사항 (list) · SCH 외국인입학 공지사항 (board) |
| Leo | 순천향대학교 장학공지 (list) · Study in Korea 장학금 공지 (list; items open through a script, so title and date only, status "unknown") · Study in Korea GKS 장학금 안내 (page) |
| Daniel | 순천향대학교 취업정보 (list) · SCH 취업·아르바이트 공지 (board) · Study in Korea 외국인 유학생 취업제도 (page). Optional official job APIs: 고용24 (`WORK24_AUTH_KEY`), 사람인 (`SARAMIN_ACCESS_KEY`), 공공기관 채용정보 (`DATA_GO_KR_SERVICE_KEY`). Without a key the source is shown as unavailable, never invented |
| Mia | SCH 국제교육교류처 일반 공지사항 (board) · Study in Korea 소식 (list, title and date only) |
| Yuna | SCH 비자 및 체류 · 시간제 취업 · 의료보험 (pages) · Study in Korea 학생비자 및 체류자격 · 거주 자격 및 체류 기간 (pages) · 하이코리아 공지사항 (page) |
| Joon | 순천향대학교 학사공지 (list) · 학사일정 (page) · SCH 학사/장학 안내 (page) |
| Seo | Study in Korea 언어 능력 기준 및 TOPIK (page) · SCH 한국어교육원 교육과정 (page) · SCH 외국어강좌 공지사항 (board). `topik.go.kr` renders with JavaScript and is not used |

**Desks that never check websites:**
- Hana, Minji, Alex, Sari, Minh and Mei answer from approved knowledge and published announcements. They have no
  discovery task and no schedule, and the database refuses sources for them.
- Sumin hands requests to people.
- All 14 characters and their permissions are unchanged.

## 4. From a check to students

1. The connector fetches the configured page through `GuardedFetcher`:
   - only allowlisted domains, with SSRF checks on every redirect, and robots.txt respected;
   - 20 s timeout and 5 MB limit;
   - 1 s between requests, at most 10 items per source and 10 sources per check;
   - no scripts or forms, and no other hosts.
2. Change detection: a content hash gives new, changed or unchanged. A dismissed notice that changes becomes a candidate
   again. Deduplication: one row per canonical URL, and copies are found by title plus date.
3. The candidate keeps the source URL, the time it was found and checked, the original text (plain, at most 6,000
   characters), quoted dates and deadlines, eligibility lines and application links.
4. On scheduled runs administrators get one notification per desk with new or changed items. The count survives a
   restart in the middle of a check.
5. Students see nothing until an administrator presses **Send to review** and approves the version in the Review
   Queue. The review setting of a schedule cannot be changed to anything but `admin`.

**Expiry** follows verified deadlines only: a date with a year, or a date whose year is the notice's own posting year and
which does not fall before the posting date. A guessed year (no posting date, or "~1/5" in a December notice) neither
opens nor closes an item. A passed deadline closes the item when it is read, without a new crawl.

## 5. AI cost control

- Checks are deterministic: fetch, parse, hash and deduplicate. No model is called for an unchanged page.
- Summaries are **off** on every desk. If you switch them on for a desk (`summarize_new`), they apply only to new or
  changed items over 1,500 characters, at most `DISCOVERY_MAX_SUMMARIES_PER_CHECK` (3) per check.
- Each summary uses the background model with its daily attempt budget, the optional spend limit and the emergency stop.
  When the quota or budget is used up, the check finishes without summaries and makes no further attempt.
- Each call is logged (`discovery_ai_call`) with reason, model, tokens and estimated cost, and stored on the item. It
  appears in the dashboard's *AI summaries today*.
- A summary is never paid twice: it is keyed by the item's content hash, and a retry after a crash does not repeat it.

## 6. Render: sleeping and restarts

- **Asleep:** the first call wakes the instance (about a minute); the workflow retries the call. While a check runs the
  workflow calls every 2 minutes, which keeps the instance awake. Between slots it waits without calling.
  - About 75 minutes of instance time a day with all seven desks on, roughly 40 h of the 750 free hours a month.
  - The job's wall time (about 80 minutes a day) is free on a public repository. On a private repository it would use
    about 2,400 of the 2,000 free minutes a month.
- **Restart during a check:** the task stays "running" without a heartbeat. The new process re-queues it (90 s after a
  restart, otherwise 180 s) and runs it again. Notices already stored are not stored twice, and the admins are still
  notified. This was tested by killing the API process during a check (§9).
- **Down for days:** each desk runs once when the Hub answers again; the next run is back on its slot.
- No paid Cron Job, no always-on instance, no new service.

## 7. Render environment (API service `sch-hub-api`)

| Variable | Value | When |
|---|---|---|
| `AGENT_SCHEDULES_ENABLED` | `true` | Step D (server switch) |
| `CRON_SECRET` | the existing value (at least 24 random characters) | already set; the same value as the GitHub secret |
| `MONITORING_STOP` | leave unset (`false`) | `true` only as the emergency stop if 0018 is missing |
| `MONITORING_WINDOW_KST` | leave unset (`05:00-08:00`) | must cover the workflow's start (04:47) plus about 3 h |
| `DISCOVERY_SOURCE_MIN_INTERVAL_HOURS` | leave unset (`20`) | |
| `MONITORING_TASK_TIMEOUT_SECONDS` | leave unset (`600`) | |
| `DISCOVERY_RETRY_SECONDS` / `DISCOVERY_MAX_SUMMARIES_PER_CHECK` | leave unset (`20` / `3`) | |
| `DISCOVERY_MAX_SOURCES` / `DISCOVERY_MAX_ITEMS` | leave unset (`10` / `10`) | |
| `WORK24_AUTH_KEY`, `SARAMIN_ACCESS_KEY`, `DATA_GO_KR_SERVICE_KEY` | only if you hold official keys | optional |
| `ALLOWED_SOURCE_DOMAINS` | unchanged (the default contains `sch.ac.kr`, `studyinkorea.go.kr`, `hikorea.go.kr`) | |
| AI settings (`LLM_BACKGROUND_DAILY_ATTEMPTS`, `AI_BACKGROUND_STOP`, …) | unchanged | |

## 8. The external scheduler (GitHub Actions, free)

The workflow is `.github/workflows/agent-monitoring.yml`. It only runs from `main`, so the branch must be merged first.

1. The secret `CRON_SECRET` already exists (Settings → Secrets and variables → Actions); it must equal Render's.
2. **Variables** tab → New repository variable `SCH_MONITORING` = `on`. Without it the job is skipped.
3. Optional variable `SCH_API_URL` if the API is not `https://sch-hub-api.onrender.com`.
4. First run by hand: Actions → *AI Office monitoring* → *Run workflow*. Its log shows only counts, for example
   `{"enabled":true,"stopped":false,"queued":1,"postponed":0,"active":1,"next_due_in_minutes":9}`. No source names, items
   or errors appear (the repository's logs are public).

Security:
- The hook answers 404 without `CRON_SECRET`, 403 with a wrong secret, and compares in constant time.
- It returns counts only.
- Schedules, sources, the stop and the overview are `require_admin` endpoints, and students get 403. RLS on the tables
  is unchanged: service role only.
- No credential is in browser code or in the repository.

Any other HTTPS scheduler can call the same hook with the header `X-Cron-Secret` (for example Supabase `pg_cron` with
`pg_net`). GitHub Actions is recommended because the secret already exists there.

## 9. Tests (local, school workstation; every website mocked or synthetic)

| Suite | Result |
|---|---|
| Backend unit, whole suite | **1,139 passed**, 0 failed, 68 skipped (integration and live suites, which need their environment) |
| `tests/test_automatic_monitoring.py` (new; the 16 scenarios of the request plus plan, slots, window, missed runs, pause, overview) | 23 / 23 |
| PostgreSQL + PostgREST, full schema 0001–0020 | **118 passed**, 0 failed, 9 skipped |
| PostgreSQL + PostgREST, production schema 0001–0015 | **104 passed**, 0 failed, 23 skipped (0016–0020 features); 0015 + 0020 only: **108 passed**, 0 failed |
| SQL behaviour suites, incl. new `behavior_test_daily_monitoring.sql` (plan, one check per desk, re-applying 0020) | all passed |
| Web unit tests, type check, lint | **274 / 274**, clean, clean |
| Browser journey `monitor` (local stack, synthetic official sites, the real workflow script, 3 simultaneous hook calls, emergency stop, API killed during a check and restarted) | **30 / 30**; log `docs/final-release/evidence/monitoring-e2e-2026-11-28.log` |

How the requested scenarios are covered:

| Scenario | Covered by |
|---|---|
| Global scheduler on / off, desk schedule on / off | `test_global_switch_and_per_desk_schedules_decide_what_runs` |
| Manual check | `test_manual_check_now_and_an_unchanged_source` |
| Automatic daily trigger | `test_the_automatic_daily_trigger_runs_once_per_slot_and_moves_to_the_next_day`; integration `test_the_scheduler_hook_runs_a_due_desk_once...` |
| Duplicate scheduler calls | `test_duplicate_scheduler_calls_never_start_a_second_check`; integration `test_compare_and_set_claim_and_one_check_per_desk_through_postgrest`; journey (3 simultaneous calls) |
| Render restart during a task | `test_a_restart_during_a_scheduled_check_resumes_it_without_duplicates`; journey (API killed and restarted) |
| Source unavailable, unchanged | `test_an_unavailable_source_is_retried_once_then_backs_off...`, `test_manual_check_now_and_an_unchanged_source` |
| New and changed announcements | `test_new_and_changed_announcements_become_candidates...` |
| Expired opportunity | `test_expiry_follows_verified_deadlines_only` |
| Pending review, unauthorised publication | `test_candidates_wait_for_review_and_cannot_be_published_by_students` |
| Gemini quota exhausted | `test_an_exhausted_gemini_quota_does_not_stop_the_check` |
| robots.txt and rate limits | `test_robots_refusals_are_never_retried_automatically_and_429_only_backs_off` |
| Overlapping sources | `test_two_desks_watching_the_same_page_fetch_it_once` |

## 10. Screenshots

Folder: `docs/final-release/screenshots/monitoring/` (local stack, synthetic data):

| File | Shows |
|---|---|
| `monitoring-1-off.png` | the dashboard before activation: seven desks, all off |
| `monitoring-2-on.png` | all desks on, each with its Korea-time slot and next check |
| `monitoring-3-running.png` | a check in progress ("Checking 0 of 3 sources"), the next desks queued |
| `monitoring-4-after-run.png` | after the morning run: last success, failures (404 of a source), found and waiting counts, lateness |
| `monitoring-5-robo-sources.png` | Robo's Sources tab: automatic monitoring panel, schedule editor, manual check |
| `monitoring-6-stopped.png` | the emergency stop with its reason |
| `monitoring-7-ko.png` | the dashboard in Korean |

## 11. Activation (each step needs your approval)

**A. Database** (your own computer; never the school server):
1. Take a backup (`pg_dump … -Fc`, see GPU-ACTIVATION.md A1).
2. Run `docs/owner/sql/check-monitoring-readiness.sql`.
3. Apply what is missing, in a transaction (`psql --single-transaction -v ON_ERROR_STOP=1 -f …`):
   - `20261128000020_daily_monitoring.sql` (needed);
   - `20261125000017_agent_operations.sql` (Yuna, Joon and Seo sources, and pausing);
   - `20261127000018_llm_usage_controls.sql` (the admin emergency-stop switch).

   Each is additive and idempotent. Then run the readiness SQL again: every "needed" row must be `true`.

**B. Code.** Merge the branch. It deploys the API and the web; nothing runs yet.

**C. Sources.** Admin → Agents → Sources → add the prepared sources of each desk. Then run **one manual check per desk**
(the desk's Sources tab → *Manual check*) and review what it found.

**D. Server switch.** Render → `AGENT_SCHEDULES_ENABLED=true`. Admin → Agents → Monitoring should show the server switch
as on.

**E. One desk first:**
1. Admin → Agents → Monitoring → Robo → Edit → *Turn on* → confirm.
2. GitHub → variable `SCH_MONITORING=on` → Actions → *AI Office monitoring* → *Run workflow*.
3. The next morning, check Robo's row: last success at about 05:00, a notification if anything is new.

**F. The other desks.** Turn them on one by one (or all at once).

## 12. Rollback

- **Stop at once:** Admin → Agents → Monitoring → *Stop all automatic checks*, or `MONITORING_STOP=true`, or
  `AGENT_SCHEDULES_ENABLED=false`.
- **Stop the scheduler:** delete the GitHub variable `SCH_MONITORING` (or set it to `off`).
- **One desk:** turn its schedule off, or pause the desk.
- **Code:** redeploy the previous `main` commit.
- **Database:** 0020 can stay (additive). To remove it: `supabase/rollback/20261128000020_daily_monitoring_down.sql`.
- Candidates and sources stay. Nothing was ever published by monitoring, so nothing has to be unpublished.

## 13. Limitations

- Classification and dates are pattern-based; reviewers see the matched word and every quoted date.
- Study in Korea list items and items that open through scripts carry the list page as citation (status "unknown").
- The job APIs need official keys; without them those sources are shown as unavailable.
- Notices removed from a board are not detected.
- Times outside the scheduler window are refused. To use other times, move the workflow's cron and
  `MONITORING_WINDOW_KST` together.
