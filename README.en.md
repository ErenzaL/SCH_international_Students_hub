# SCH International Student Hub

**English** · [한국어](README.md)

**One place where international students at Soonchunhyang University (SCH) find verified information, in their own language,
with a link to the official source behind every answer.**

**Live site:** [sch-international-students-hub.onrender.com](https://sch-international-students-hub.onrender.com) ·
**AI Support Office:** [/ai-office](https://sch-international-students-hub.onrender.com/ai-office)

> [!NOTE]
> This is an unofficial student project. It is not run by Soonchunhyang University. **Nothing reaches students without a
> person's approval:** documents, announcements, machine translations and anything found by the automatic source checks
> wait in a review queue until an administrator or reviewer approves them.
>
> The site runs on Render's free tier. After 15 minutes without visitors it sleeps, and the first visit shows a
> "waking up" page for about a minute.

![Hub home page in English: search box and eleven knowledge categories](docs/readme/hub-home.webp)

## Why we built it

Important information for international students is spread across university notice boards, government websites and
group chats. Most of it is written only in Korean. SCH Global Supporters answer the same questions again and again
(dormitory dates, visa extensions, exam rules), and the answers disappear in chat history.

The Hub collects the official material once, has a person check it, and makes it searchable and answerable in five
languages: Korean, English, Indonesian, Vietnamese and Chinese.

## What it does

### 1. Answers in your language, with sources

Students ask the AI assistant a question in any of the five languages. The answer is built only from approved documents
and announcements, and it lists the sources it used, so students can check the original Korean notice.

![The assistant answering an English question about the dormitory move-out period, with two Korean sources listed](docs/readme/chat-answer.webp)

<sub>Real answer from the live site, 29 November 2026 (11 s). The question was asked in English. Both sources are Korean
originals. Chats by signed-out visitors are not stored.</sub>

### 2. A Knowledge Center with approved content only

Every document shows its source authority (official university source, government source, approved staff
communication), its category and the date it was last verified. Pending or private material is never displayed.

![Knowledge Center with category list, search filters and source badges](docs/readme/knowledge-center.webp)

### 3. Announcements with reviewed translations

When an administrator publishes a Korean announcement, the Hub can draft English and Indonesian translations on the
university's GPU computer. A reviewer compares the draft with the original and approves it. Only then does the student
page show it, with a **Verified translation** badge and a link back to the Korean original.

![An announcement shown in English with the Verified translation badge and the original Korean title](docs/readme/announcement-translated.webp)

### 4. The AI Support Office

A friendly office with 14 desks. Each desk has one job and its own limits:

| Area | Desks | What they do |
|---|---|---|
| Global Supporters | Minji (Korean), Alex (English), Sari (Indonesian), Minh (Vietnamese), Mei (Chinese) | Answer in their language from approved knowledge |
| | Sumin | Hands personal cases to a human supporter |
| Visa & immigration | Yuna | Step-by-step procedures quoted from approved guides. Never judges eligibility |
| Academic & TOPIK | Joon, Seo | Academic rules and Korean-language exams |
| Scholarships · Career · Events | Leo, Daniel, Mia | Opportunities, internships, campus events |
| Announcements | Robo | Announcement digest and office guide |
| AI Support Center | Hana | Reception: sends you to the right desk |

<table>
<tr>
<td width="50%"><img src="docs/readme/ai-office.webp" alt="The AI Support Office floor with all desks and characters"></td>
<td width="50%"><img src="docs/readme/ai-office-visa-desk.webp" alt="Yuna's visa desk panel with checklists and the note that immigration decides"></td>
</tr>
<tr>
<td><sub>The office floor. Click a character to open their desk.</sub></td>
<td><sub>Yuna's desk: checklists with links to each source. "Immigration decides; Yuna never judges your eligibility."</sub></td>
</tr>
</table>

<details>
<summary>People &amp; desks menu</summary>

![The people and desks menu listing every desk by area](docs/readme/ai-office-people.webp)

</details>

### 5. Tools for administrators and reviewers

The admin area (`/admin`, sign-in required) covers knowledge sources, document review, announcements, translations,
the AI Office, the GPU worker, users and roles.

<table>
<tr>
<td width="50%"><img src="docs/final-release/screenshots/translation/autotr-4-draft-for-review.png" alt="Translation review: Korean original next to the Indonesian machine draft"></td>
<td width="50%"><img src="docs/final-release/screenshots/translation/autotr-6-student-indonesian.png" alt="The approved Indonesian translation as students see it"></td>
</tr>
<tr>
<td><sub><b>Translation review.</b> Korean original next to the TranslateGemma 12B draft. The draft stays private until approved.</sub></td>
<td><sub><b>After approval.</b> The student page in Indonesian.</sub></td>
</tr>
<tr>
<td colspan="2"><img src="docs/final-release/screenshots/monitoring/monitoring-4-after-run.png" alt="AI Office operations: monitoring tab with server switch, emergency stop and per-desk results"></td>
</tr>
<tr>
<td colspan="2"><sub><b>Daily source monitoring.</b> What each desk checked, what it found and what waits for review. It has a
server switch and an emergency stop.</sub></td>
</tr>
</table>

<sub>The three admin screenshots come from the local test environment: synthetic notices, mock websites, and the real
TranslateGemma 12B model on the school GPU. The other screenshots are from the live site.</sub>

## How it works

### Architecture

```mermaid
flowchart LR
    student(["Student"]) --> web
    staff(["Admin / reviewer"]) --> web
    web["Next.js web app<br/>(Render)"] -->|REST /api/v1| api["FastAPI API<br/>(Render, 512 MB)"]
    api --> db[("Supabase Postgres<br/>pgvector · row-level security")]
    api -->|answers only| gemini["Gemini API"]
    worker["GPU worker<br/>school RTX 4070<br/>TranslateGemma 12B (Ollama)"] -->|outbound polling only| api
    gha["GitHub Actions<br/>daily schedules"] -->|internal endpoints| api
    api -->|allowlisted fetch, robots.txt| sites["Official websites<br/>SCH · Korean government"]
```

* **Approved content only.** Students and the assistant read only from a database view that exposes approved, current
  versions. Row-level security protects everything else.
* **The GPU computer is never exposed to the internet.** The worker on the school PC calls the API to fetch jobs. Nothing
  connects to it from outside.
* **The browser never receives server secrets.** Only the public Supabase key is in the web app.

### How a question is answered (RAG)

```mermaid
flowchart LR
    subgraph find["1 · Find the evidence"]
        direction TB
        q["Question in any of 5 languages"] --> rw["Rewrite with Gemini Flash-Lite:<br/>standalone question +<br/>English and Korean search variants"]
        rw --> ret["Hybrid search for each variant:<br/>e5 vectors + full-text + glossary bridge"]
        ret --> fuse["Weighted fusion<br/>vector 1.0 · keyword 0.35 · bridge 0.75"]
    end
    subgraph write["2 · Write and check the answer"]
        direction TB
        ev["Pick evidence passages"] --> gen["Gemini Flash writes the answer;<br/>sources are tagged as untrusted text"]
        gen --> val["Every citation, link and figure<br/>must appear in the evidence"]
        val --> ans["Answer + source links"]
    end
    find --> write
```

If no model key is configured, the assistant shows the approved passages it found instead of a written answer. Daily
request limits (per visitor, per user, and for the whole site) and an emergency stop control the Gemini cost.

### How an announcement gets translated

```mermaid
sequenceDiagram
    participant A as Admin
    participant API as Hub API
    participant W as GPU worker (school PC)
    participant R as Reviewer
    participant S as Student
    A->>API: Publish a Korean announcement
    API->>API: Queue English and Indonesian translation jobs
    W->>API: Ask for work (outbound)
    API-->>W: Job
    W->>W: TranslateGemma 12B drafts it.<br/>Checks dates, times, amounts, links, names
    W->>API: Private draft + check results
    R->>API: Compare with the original, fix, approve
    S->>API: Read the announcement
    API-->>S: Approved translation + link to the Korean original
```

The model is used with prompting only (no fine-tuning). Translation never falls back to a paid model unless the owner
turns that on (`TRANSLATION_FALLBACK_TO_GEMINI`).

### How the AI Office keeps up with official websites

```mermaid
flowchart LR
    cron["GitHub Actions,<br/>once a day (Korea time)"] --> due{"Desk due?<br/>Emergency<br/>stop off?"}
    due -->|yes| check["Check the desk's<br/>registered official<br/>websites"]
    check --> queue["New or changed items<br/>wait in the review queue"]
    queue -->|admin approves| pub["Published<br/>for students"]
    queue -->|admin rejects| drop["Discarded"]
```

Seven desks (Robo, Leo, Daniel, Mia, Yuna, Joon, Seo) have a daily slot between 05:00 and 08:00 Korea time. A source
that was checked successfully is not fetched again for 20 hours, even when two desks watch it. Sites that refuse or keep
failing are backed off. **Monitoring never publishes anything by itself.** Owner guide:
[docs/owner/MONITORING.md](docs/owner/MONITORING.md).

## Results so far

| What | Result | What it does *not* show |
|---|---|---|
| Finding the right document. 100 held-out questions in 5 languages, never used for tuning | Right document in the top 10: **94 %**. In first place: **63 %**. MRR@10 0.736. The hybrid ranking beats vector-only search by +0.104 MRR (p = 0.0004) | Questions and relevance labels were drafted by an AI assistant and are not yet reviewed by people. Not an "accuracy" figure |
| Announcement translation. TranslateGemma 12B, Korean → English / Indonesian, real SCH notices | 50 of 52 development drafts and 20 of 20 held-out drafts had no detectable fact error (dates, times, amounts, links, names, glossary terms) | Fluency and meaning have not been rated by native speakers yet |
| Cost of one chat answer | About US$0.003–0.006, an estimate from measured token counts × Google's list price | Not a billed amount |
| Gemini answer quality | Not measured yet (a capped evaluation run is prepared) | |

Details: [RAG results](docs/research/RAG-RESULTS.md), [translation evaluation](docs/research/TRANSLATION-EVALUATION.md),
[cost](docs/research/COST-EVALUATION.md), [RAG v2 research](docs/research/rag-v2/FINAL-REPORT.md).

## Status (29 November 2026)

| Part | Status |
|---|---|
| Student site, 5 interface languages | ✅ Live |
| AI assistant with sources (Gemini) | ✅ Live, with daily limits |
| AI Support Office, 14 desks | ✅ Live |
| Announcement translation (ko → en / id) with human review | ✅ Live. Drafts are made only while the school GPU worker is running |
| Daily source monitoring | ⚙️ Deployed. Official websites still have to be registered per desk before the checks find anything |
| Student Support contacts | ⏳ Placeholders until the university confirms the contacts |
| Chunker v2, evidence gate, neural reranker | ⏸️ Built or researched, not switched on |

Known limitations, each with evidence and a proposed fix: [docs/final-release/CURRENT-LIMITATIONS.md](docs/final-release/CURRENT-LIMITATIONS.md).
The most visible ones:

* Questions in one language about a short notice in another language are found less often.
* Visa rules buried inside long documents can be missed.
* Indonesian answers that write times as "09.30" can lose a date line (a fix is prepared, not yet deployed).

## Tech stack

| Layer | Technology |
|---|---|
| Web | Next.js 16 (App Router), React 19, TypeScript, Tailwind CSS 4, next-intl |
| API | FastAPI, Python 3.11, Pydantic |
| Database | Supabase Postgres, pgvector, full-text search, row-level security, 20 SQL migrations |
| Search | multilingual-e5-small embeddings (int8 ONNX on the server), weighted hybrid ranking, glossary bridge |
| Answers | Gemini 3.1 Flash-Lite (fallback: Gemini 3.5 Flash-Lite), as configured on 12 December 2026 |
| Translation | TranslateGemma 12B via Ollama on a school RTX 4070, outbound-only worker |
| Hosting and automation | Render (web + API), GitHub Actions (deploy hooks, daily sync, daily monitoring) |

## Repository layout

```
apps/web/            Next.js site: student pages, AI Office, admin area (src/messages: ko, en, id, vi, zh-CN)
backend/app/         FastAPI: api/, services/ (assistant, retrieval, ingestion, agents, translation, embeddings), gpu_worker/
backend/tests/       unit and integration tests
supabase/            migrations/ (0001–0020), rollback/ (down scripts for 0013–0020), seed.sql, tests/ (SQL behaviour tests)
scripts/             local stack, evaluations and benchmarks, GPU worker scripts, end-to-end journeys
.github/workflows/   render-deploy.yml, scheduled-sync.yml, agent-monitoring.yml
docs/                setup, architecture, owner guides, research reports, final-release notes, presentation
render.yaml          Render blueprint (web + api)
```

## Run it locally

Requirements: Node.js 20+, Python 3.11+, and a Supabase project (the free tier is enough). Without Supabase the site still
starts and shows clear "not configured" pages instead of fake data.

```bash
# API
cd backend
python3.11 -m venv .venv && source .venv/bin/activate
pip install -r requirements-dev.txt
cp ../.env.example ../.env        # fill in the Supabase values; LLM_PROVIDER=gemini + LLM_API_KEY for written answers
uvicorn app.main:app --reload --port 8000        # http://localhost:8000/docs

# Web (second terminal)
cd apps/web
npm install
cp ../../.env.example .env.local  # keep only the NEXT_PUBLIC_* lines
npm run dev                                      # http://localhost:3000
```

Apply the files in `supabase/migrations/` in filename order. Migrations 0016–0020 add optional features (GPU worker,
agent operations, AI budgets, weekly discovery, daily monitoring); their down scripts are in `supabase/rollback/`. Then create the
first `super_admin` as described in [docs/setup.md](docs/setup.md).

Never put the Supabase service-role key or a model key in a `NEXT_PUBLIC_*` variable.

## Tests

```bash
cd backend  && pytest && ruff check .
cd apps/web && npm run typecheck && npm run lint && npm test && npm run build
PSQL="psql -h localhost -U postgres" ./scripts/run_sql_tests.sh scratch_db   # SQL + row-level-security tests; drops and recreates scratch_db, never a real database
```

Last full run on the current `main` code (28 November 2026): **1,139** backend tests passed (68 skipped: they need a
database), **274** web tests, **118** PostgreSQL integration tests, and the monitoring browser journey (30/30). Unit and
integration tests use mocked models: they never spend Gemini tokens. Full report:
[docs/final-release/TEST-REPORT.md](docs/final-release/TEST-REPORT.md).

## Documentation

| Topic | Where |
|---|---|
| Start here (index of all documents) | [docs/INDEX.md](docs/INDEX.md) |
| Local setup, architecture, API | [docs/setup.md](docs/setup.md), [docs/architecture.md](docs/architecture.md), [docs/api-contract.md](docs/api-contract.md) |
| How the assistant works | [docs/assistant.md](docs/assistant.md), [docs/research/RAG-METHODOLOGY.md](docs/research/RAG-METHODOLOGY.md) |
| Owner guides: Render, Supabase, GitHub, environment | [docs/owner/](docs/owner/) |
| GPU worker and announcement translation | [docs/owner/GPU-ACTIVATION.md](docs/owner/GPU-ACTIVATION.md), [docs/final-release/ANNOUNCEMENT-TRANSLATION.md](docs/final-release/ANNOUNCEMENT-TRANSLATION.md) |
| Daily source monitoring | [docs/owner/MONITORING.md](docs/owner/MONITORING.md) |
| AI Office design | [docs/ai-office/](docs/ai-office/README.md) |
| What the system can do, limitations, release notes | [docs/final-release/](docs/final-release/) |
| Research and evaluations | [docs/research/](docs/research/) |
