# SCH International Student Hub — LLM final project submission

**English** · [한국어](README.md)

A multilingual retrieval-augmented generation (RAG) information hub for international students at Soonchunhyang
University. This `LLMfinal/` folder contains the full source code, database schema, evaluation datasets, evaluation
scripts and results, and the final presentation, so the service and the experiments can be rebuilt from this folder alone.

* Live site: https://sch-international-students-hub.onrender.com (free tier; the first visit wakes it up in about a minute)
* Submission checklist: [docs/SUBMISSION_CHECKLIST.md](docs/SUBMISSION_CHECKLIST.md)
* Experiment index and reproduction results: [evaluation/README.md](evaluation/README.md) (Korean)
* Data: [data/README.md](data/README.md) (Korean)

## What it does

Students ask questions in Korean, English, Indonesian, Vietnamese or Chinese. The assistant retrieves evidence only
from documents an administrator approved, Gemini writes the answer, and every citation, link and figure must appear in
that evidence; the answer lists its official sources. Korean announcements are drafted in English and Indonesian by
TranslateGemma 12B on a university GPU and published only after a reviewer approves them. Nothing reaches students
without a person's approval.

## Pipeline

1. **Ingestion:** PDF / web page → text (PyMuPDF, HTML) → human review → chunks (target 320, max 420 tokens, overlap 48)
   → `intfloat/multilingual-e5-small` embeddings (384 dimensions, int8 ONNX) + `tsvector`.
2. **Retrieval:** Gemini rewrites the question into a standalone question plus English and Korean search variants;
   each variant runs a weighted hybrid search (vector 1.0, keyword 0.35, Korean/English glossary bridge 0.75; 30
   candidates per leg, at most 3 chunks per document) over PostgreSQL + pgvector (HNSW).
3. **Answer:** up to 4 documents × 3 passages (9,000 characters) → Gemini 3.1 Flash-Lite (fallback 3.5 Flash-Lite) →
   citation, link and figure check → answer with sources. Without an LLM the approved passages are shown instead.
4. **Reranking (research, off in production):** a multilingual cross-encoder on the top 20 passages raised MRR by 5–10
   points but needs about 613 MB, more than the 512 MB free instance (`RERANK_PROVIDER=none`).

## Data and results (all counts taken from the files)

| | |
|---|---|
| Evaluation corpus | 27 approved public documents (20 guides, 7 announcements; 13 Korean, 14 English), 372,979 characters, 749 chunks — `data/processed/` (SHA-256 verified) |
| Original PDFs | 6 documents, 225 pages; not redistributed (metadata and hashes in `data/metadata/`) |
| Question sets | DEV 100, VALIDATION 100, TEST 210 (42 needs × 5 languages, 57 gold quotes), negatives 35, cross-language 108 |
| Labels | drafted by an AI assistant, **not reviewed by people** |

| Experiment | Reported | Reproduced 2026-12-12 |
|---|---|---|
| Retrieval, VALIDATION, production hybrid: Recall@10 / Recall@1 / MRR@10 | 0.94 / 0.63 / 0.736 [0.663–0.807] | 0.92 / 0.65 / 0.743 |
| Hybrid − vector-only, MRR@10 | +0.104 [+0.045, +0.164] | +0.114 [+0.059, +0.172] |
| RAG v2 TEST, gold quote reaches the model (no rewrite) | 0.642 | 0.642 |
| RAG v2 TEST, with query rewrite (local Qwen 2.5 7B proxy) | 0.858 | not re-run (needs a local LLM) |
| Research notebooks 01–14 | — | 14 / 14 (corpus_v1), 12 / 12 (corpus_v2) execute |
| Translation, TranslateGemma 12B: drafts without a detectable fact error | 50 / 52 dev, 20 / 20 held-out | not re-run (needs the GPU) |

The reproduced numbers differ in the second decimal (library versions and code changes since the original run; the
same environment gives identical results run to run) and stay inside the reported intervals. Gemini answer quality and
translation fluency were not measured by people.

## Run it

```bash
cp .env.example .env
python3.11 -m venv .venv && .venv/bin/pip install -r backend/requirements-lock.txt
cd backend && ../.venv/bin/uvicorn app.main:app --port 8000          # API
cd apps/web && npm ci && npm run dev                                 # web (from LLMfinal, second terminal)
python3 scripts/setup_eval_data.py                                   # evaluation data, checksum-verified
```

Database: apply `supabase/migrations/` (20 files) and `supabase/seed.sql`; a throw-away local check is
`scripts/scratch_db.sh` + `scripts/run_sql_tests.sh` (36 tables, all with row-level security; ERD in
[docs/database/ERD.md](docs/database/ERD.md)).

The English project documentation (architecture, owner guides, research reports) is under [docs/](docs/INDEX.md).
