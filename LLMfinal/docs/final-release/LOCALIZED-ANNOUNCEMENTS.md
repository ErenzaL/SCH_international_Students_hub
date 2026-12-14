# Announcements in the reader's language (branch `feature/localized-announcements`, 2026-11-29)

The site language now controls announcement titles **and** previews on Home, the Announcements page and the AI Office.
The detail page always shows the Korean original first, with the reviewer-approved translation below it. The
translation, review and approval workflow is unchanged. No database migration is needed.

## Root cause

| Where | What was wrong |
|---|---|
| Home → Latest announcements, Important deadlines (`home-announcements.tsx`) | The request had no `display_language`, so the API returned no translated titles. Its cache key ignored the language, so switching languages did not refetch. The deadline list used `title` (Korean). |
| Every announcement card (`announcement-card.tsx`) | The preview was always `excerpt`, made from the Korean original. The API had no translated preview to offer. |
| Detail page (`announcement-detail.tsx`) | The reading language was copied from the site language **once**, when the page first loaded. A later switch in the header did not update it. The translation replaced the Korean text instead of following it. |
| AI Office desk lists (`desk-resources.tsx`) | Same as Home: no `display_language`, original titles. |
| API (`services/public.py`) | One database query per card for the translated title (N+1). The list's `available_languages`, the language filter and the detail's `translations` list checked only the `is_outdated` flag, not the content hash used everywhere else. |

## What changed

**API** (`GET /api/v1/announcements`, `GET /api/v1/announcements/{id}`; no field removed, no new endpoint)

* One query per page loads the approved translations of all listed announcements. `public_view()` in
  `translation/auto.py` is now the single rule for what students may see: `human_approved`, not outdated, and made from
  exactly the current original (content hash). Queued, machine, draft, in-review, changes-requested, rejected and
  stale rows are never returned.
* List items gain `display_excerpt` (preview of the approved translation) and `display_language` (language of the
  title and preview shown: the requested language, or the original language when there is no translation).
  `display_title` and `display_title_status` are unchanged.
* `available_languages`, the `language` filter and the detail's `translations` follow the same rule. A translation
  of an older text disappears everywhere at once.
* Detail: `body` is always the approved original. `translation` is the approved translation for `lang`, or null.

**Web**

* Home, the Announcements page and the AI Office desks request `display_language=<site language>`, and refetch when it
  changes. Cards show the translated title and preview. Without an approved translation they show the original with
  a small "Translation not available yet" line.
* Detail page:
  * The heading is the approved title in the site language.
  * **Original announcement · 한국어** (full text, with the Korean title) comes first.
  * **English translation · Reviewed · date** follows, with "The Korean original above is the official text."
  * Korean readers see the original once.
  * With no approved translation, a one-line notice replaces the second section.
  * The two texts are stacked full width on every screen size.
* Language: one preference. The header switcher and the detail page's "Read in" both go through `useSetLocale()` (cookie +
  localStorage, then an in-place refresh). The page updates without reloading or signing out, and the choice
  survives navigation and reloads.
* New labels in all five interface languages. Six announcement labels that are no longer used were removed.

## Tests

| Suite | Result |
|---|---|
| backend unit / component | **1,156 passed**, 68 skipped (was 1,139). New: `tests/test_localized_announcements.py`, 17 tests |
| PostgreSQL integration (fresh scratch database, all migrations) | **119 passed**, 9 skipped |
| web unit (vitest), type check, lint | **286 passed**, clean, clean. Detail tests rewritten; new `home-announcements.test.tsx` |
| browser, local stack (below) | **38 / 38** checks, `evidence/localized-announcements-browser-2026-11-29.json` |

Coverage of the requested cases:

| # | Case | Covered by |
|---|---|---|
| 1–3 | English / Indonesian / Korean Home | backend list tests, Home tests, browser |
| 4 | Missing translation | backend tests, card and detail tests, browser fallback page |
| 5–6 | Pending, machine, queued, rejected translations | backend tests (`todo`, `machine_draft`, `needs_review`, `in_review`, `changes_requested`, `rejected`); web: a stray machine translation is not shown; browser: an unreviewed draft never appears |
| 7–8 | Language switch updates cards and detail pages | Home and detail tests (locale change); browser: header switch without reload, then navigation and reload |
| 9–11 | Korean original first, translation below, Korean shown once | detail tests; browser (position and count checks) |
| 12 | Stale translations after the original is updated | backend: approved edit, and hash mismatch without the outdated flag |
| 13 | Links and deadlines unchanged | backend (id, deadline); Home tests (links, deadline dates); browser |
| 14 | Mobile readability | browser at 390 px: stacked, full width, nothing wider than the screen |
| 15 | RAG, Admin, GPU worker, AI Office unaffected | full backend, integration and web suites |

## Browser verification

* **Environment:** the local stack (scratch PostgreSQL with all migrations, this branch's API and a production web build).
* **Data:**
  * The nine published announcements were copied from the live site's **public API** on 2026-11-29 (read-only, signed out).
  * They were loaded through the real admin and review endpoints.
  * The two announcements with approved English and Indonesian translations got exactly the published texts.
* **Matching:** the local API returned the same translated titles as the live API for ko / en / id / vi.
* **Review date:** the screenshots show "Reviewed 29 Nov", the date of the local approval. The live date is 28 Nov.

Screenshots in `screenshots/localized-announcements/`:

| File | What |
|---|---|
| `home-ko.webp`, `home-en.webp`, `home-id.webp` | Latest announcements + Important deadlines in each language |
| `detail-en.webp`, `detail-id.webp` | 기말평가 안내: English / Indonesian heading, Korean original above the reviewed translation |
| `detail-ko.webp` | Korean: the original once |
| `detail-fallback-en.webp` | A notice without an approved translation (an unreviewed English draft exists and stays hidden) |
| `detail-en-mobile.webp`, `home-id-mobile.webp` | 390 px wide |

## Deployment and rollback (owner)

1. Review and merge the branch into `main`. The existing GitHub Actions hooks redeploy the API and the web app. There is
   no migration or setting to change. Either service may go first:
   * The old web app ignores the new fields.
   * The new web app with the old API shows translated titles without a translated preview until the API is updated.
2. Check after deploy (public, read-only):
   * `GET /api/v1/announcements?display_language=en` lists `display_excerpt` for the two translated notices.
   * Home in English and Indonesian shows their translated titles and previews.
   * `/announcements/<id>` shows 원문 above the translation.
3. Rollback: revert the merge commit on `main` (`git revert -m 1 <merge>`) and let the hooks redeploy, or use Render's
   "Rollback" on both services. No data was changed, so a rollback is code only.

## Seen but not changed (outside this task)

* On a 390 px phone in Indonesian, the site header ("Bahasa Indonesia" + "Masuk") is 8 px wider than the screen.
  The live site does the same.
* The floating "AI assistant" button covers part of the text on small screens (existing behaviour).
* `ruff check` reports one import-format issue in `app/services/assistant/citation_check.py`. It is on `main` already,
  and it is fixed on the separate branch `fix/answer-time-formats`.
