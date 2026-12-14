# SCH International Student Hub — LLM 기말 프로젝트 제출본

[English](README.en.md) · **한국어**

> 순천향대학교 외국인 유학생을 위한 다국어 RAG(검색 증강 생성) 정보 허브.
> 이 `LLMfinal/` 폴더 하나에 서비스 전체 소스 코드, 데이터베이스 스키마, 실험 데이터셋, 평가 스크립트와 결과,
> 발표 자료가 들어 있으며, 이 폴더만으로 서비스와 실험을 다시 만들 수 있도록 구성했습니다.

| | |
|---|---|
| 서비스 | https://sch-international-students-hub.onrender.com (Render 무료 플랜: 첫 접속 시 약 1분 대기) |
| 원본 저장소 | https://github.com/ErenzaL/SCH_international_Students_hub (서비스는 저장소 루트의 코드로 배포됨) |
| 제출 점검표 | [docs/SUBMISSION_CHECKLIST.md](docs/SUBMISSION_CHECKLIST.md) |
| 발표 자료 | [presentation/](presentation/) (PPTX, PDF, 요약 문서) |

---

## 1. 프로젝트 개요

외국인 유학생이 학교·정부의 공식 정보를 **자신의 언어(한국어, 영어, 인도네시아어, 베트남어, 중국어)로 질문하고, 출처가
달린 답변**을 받을 수 있는 웹 서비스입니다. 답변은 관리자가 승인한 문서만으로 만들어지며, 모든 답변에 한국어 원문 출처
링크가 붙습니다.

<img src="docs/final-release/screenshots/localized-announcements/home-ko.webp" alt="한국어 홈 화면" width="720">

## 2. 개발 배경 및 목적

* 기숙사, 비자 연장, 수강신청, 아르바이트 규정 같은 정보가 학교 게시판·정부 사이트·단체 채팅방에 흩어져 있고 대부분
  한국어로만 제공됩니다.
* 글로벌 서포터즈가 같은 질문에 반복해서 답하고, 그 답은 채팅 기록 속에 사라집니다.
* **목표:** ① 공식 자료를 한 번 모아 사람이 검증하고, ② 다국어 질문을 한국어·영어 문서와 정확히 연결하는
  검색(RAG)을 만들고, ③ LLM이 근거 밖의 내용을 지어내지 못하게 하며, ④ 그 성능을 재현 가능한 실험으로 측정합니다.

## 3. 주요 기능

| 기능 | 설명 |
|---|---|
| AI 어시스턴트 | 5개 언어 질문 → 승인된 문서에서 근거 검색 → Gemini가 답변 작성 → 인용·링크·숫자 검증 → 출처 표시 |
| 지식 센터 | 승인된 문서만 표시. 출처 기관, 카테고리, 마지막 확인일 표시 |
| 공지사항 번역 | 한국어 공지를 학교 GPU의 TranslateGemma 12B가 영어·인도네시아어로 초안 번역 → 검토자 승인 후 공개 |
| AI 지원 오피스 | 역할이 나뉜 14개 창구(비자, 학사, 장학금 등). 매일 공식 사이트 변경 사항을 점검해 검토 대기열에 올림 |
| 관리자 도구 | 출처·문서 검토, 번역 검토, 사용자 역할, AI 사용량·비용 한도, 긴급 정지 |

**원칙:** 사람의 승인 없이는 어떤 문서·번역·자동 수집 결과도 학생에게 공개되지 않습니다.

## 4. 시스템 아키텍처

```mermaid
flowchart LR
    student(["학생"]) --> web
    staff(["관리자 / 검토자"]) --> web
    web["Next.js 16 웹 앱<br/>(Render)"] -->|REST /api/v1| api["FastAPI API<br/>(Render)"]
    api --> db[("Supabase PostgreSQL<br/>pgvector · 전문 검색 · RLS")]
    api -->|질의 재작성 · 답변 생성| gemini["Gemini API"]
    worker["GPU 워커 (학교 RTX 4070)<br/>TranslateGemma 12B · Ollama"] -->|바깥쪽 폴링만| api
    gha["GitHub Actions<br/>배포 · 매일 동기화 · 모니터링"] --> api
    api -->|허용 목록 · robots.txt| sites["공식 웹사이트<br/>SCH · Study in Korea 등"]
```

* 학생과 어시스턴트는 승인된 최신 버전만 노출하는 뷰(`searchable_chunks`)에서만 읽습니다. 36개 테이블 모두에 행 수준
  보안(RLS)이 켜져 있습니다.
* GPU 컴퓨터는 외부에서 접속할 수 없고, 워커가 API에 작업을 가지러 갑니다.
* 브라우저에는 공개용 키만 전달되고, 서비스 키와 모델 키는 서버에만 있습니다.

상세: [docs/architecture.md](docs/architecture.md), [presentation/SYSTEM-ARCHITECTURE.md](presentation/SYSTEM-ARCHITECTURE.md).

## 5. 기술 스택

| 계층 | 기술 |
|---|---|
| 프론트엔드 | Next.js 16 (App Router), React 19, TypeScript, Tailwind CSS 4, next-intl (5개 언어) |
| 백엔드 | FastAPI, Python 3.11, Pydantic |
| 데이터베이스 | Supabase PostgreSQL, pgvector 0.8 (HNSW, 코사인), `pg_trgm`, `tsvector` 전문 검색, RLS |
| 임베딩 | `intfloat/multilingual-e5-small` (384차원, 서버에서 int8 ONNX) |
| 답변 LLM | Gemini 3.1 Flash-Lite, 실패 시 Gemini 3.5 Flash-Lite (2026-12-12 운영 설정) |
| 번역 LLM | TranslateGemma 12B (Ollama, 로컬 GPU), 비교 대상 Qwen 2.5 7B · TranslateGemma 4B |
| 리랭커 (연구) | `cross-encoder/mmarco-mMiniLMv2-L12-H384-v1`, `BAAI/bge-reranker-v2-m3` |
| 배포 | Render (웹 + API), Supabase, GitHub Actions |

## 6. RAG 파이프라인

```mermaid
flowchart LR
    subgraph ingest["수집 (관리자)"]
        direction TB
        up["PDF · 웹페이지 업로드"] --> ex["텍스트 추출<br/>(PyMuPDF · HTML)"]
        ex --> rv["사람이 검토·승인"]
        rv --> ch["청킹<br/>목표 320 / 최대 420 토큰, 겹침 48"]
        ch --> em["e5 임베딩 + tsvector"]
    end
    subgraph answer["질문 응답"]
        direction TB
        q["질문 (5개 언어)"] --> rw["Gemini: 독립 질문 +<br/>영어·한국어 검색어 생성"]
        rw --> hs["하이브리드 검색<br/>(벡터 + 키워드 + 용어집 연결)"]
        hs --> sel["근거 선택<br/>최대 4개 문서 × 3 구절, 9,000자"]
        sel --> gen["Gemini 답변 생성<br/>(근거는 신뢰할 수 없는 텍스트로 표시)"]
        gen --> chk["검증: 모든 인용·링크·숫자가<br/>근거에 있어야 함"]
        chk --> out["답변 + 출처 링크"]
    end
    em --> hs
```

* LLM이 없거나 실패하면 작성된 답변 대신 찾은 승인 구절을 그대로 보여 줍니다.
* 프롬프트 인젝션 검사, 인용별 근거 확인, 방문자·사용자·사이트별 하루 요청 한도와 긴급 정지가 있습니다.
* 코드: `backend/app/services/assistant/`, `backend/app/services/retrieval/`, `backend/app/services/chunking.py`.

## 7. 데이터셋 구성

모든 수치는 파일에서 직접 센 값입니다. 자세한 내용: [data/README.md](data/README.md), [evaluation/README.md](evaluation/README.md).

| 종류 | 내용 |
|---|---|
| 지식 베이스 (평가용 고정 스냅샷) | 승인된 공개 문서 27개 (가이드·지식 문서 20 + 학교 공지 7; 한국어 13, 영어 14), 372,979자, **749 청크** |
| 원본 PDF | 6개 문서, 225쪽 (가장 큰 것: Guide for International Student in Korea 104쪽, 한국 유학생 생활 가이드북 94쪽). 재배포하지 않고 메타데이터와 SHA-256만 제공 |
| 검색 평가 DEV | 100문항 (20 시나리오 × 5개 언어) |
| 검색 평가 VALIDATION | 100문항 (튜닝에 사용하지 않음) |
| 검색 평가 TEST | 210문항 (42 정보 요구 × 5개 언어, 정답 인용문 57개, 답할 수 없는 질문 포함) |
| 기타 | 답할 수 없는 질문 35, 언어 간 검색 108, 번역 평가용 공지 26 + 10 |

> 질문과 정답 레이블은 AI 어시스턴트가 작성했으며 **사람이 검토하지 않았습니다.** 학생 개인정보와 대화 기록은 포함되지 않습니다.

## 8. 검색 및 리랭킹 방식

**운영 중인 방식 — 가중 하이브리드 검색**

* 벡터 검색(e5, 코사인 유사도 0.80 이상) + 키워드 검색(전문 검색·`pg_trgm`) + 한국어·영어 용어집 연결 질의를 각각
  후보 30개씩 가져와 가중 결합합니다: **벡터 1.0 · 키워드 0.35 · 용어집 0.75**.
* 한 문서에서 최대 3개 청크, 비자 코드 불일치 감점, 같은 문서의 이전 판·중복 처리.
* SQL 함수 `search_knowledge_v2` (`supabase/migrations/`)와 `backend/app/services/retrieval/`.

**연구한 방식 — 크로스 인코더 리랭킹 (운영에는 미적용)**

Milestone 5에서 하이브리드 후보 20개를 다국어 크로스 인코더로 다시 정렬했습니다. VALIDATION 기준 MRR이
**+5~10 %p** 올랐지만(예: corpus_v1 0.769 → 0.857, 95 % 구간 [+2.5, +14.7]), 리랭커를 올린 API 프로세스가 613 MB
(리랭킹 중 최대 약 1.1 GB, 질문당 2.6–3.8초)로 측정되어 512 MB 무료 서버에 맞지 않아 운영에는 켜지 않았습니다
(`research/reports/production_readiness/`). 코드는 `RERANK_PROVIDER=none`으로 꺼진 채 포함되어 있습니다. 상세: `research/reports/milestone5_final_report.md`.

## 9. 실험 설계 및 평가 결과

**설계:** DEV(개발) / VALIDATION(선택) / TEST(최종 1회) 분리, TEST는 실험 전에 고정하고 해시로 잠금. 지표: Recall@k,
MRR@10, nDCG@10, 부트스트랩 95 % 신뢰구간(5,000회), 쌍대 비교와 Holm 보정.

| 실험 | 결과 (원래 보고값) | 이번 재현 (2026-12-12) |
|---|---|---|
| 검색, VALIDATION 100문항, production hybrid | Recall@10 **0.94**, Recall@1 0.63, MRR@10 **0.736** [0.663–0.807] | 0.92 / 0.65 / **0.743** |
| hybrid − vector only (MRR@10) | **+0.104** [+0.045, +0.164], p = 0.0004 | +0.114 [+0.059, +0.172] |
| RAG v2 TEST 210문항, 질의 재작성 없음 | 정답 인용문이 모델 문맥에 들어간 비율 0.642 | **0.642** |
| RAG v2 TEST, 질의 재작성 추가 (Qwen 2.5 7B 대리 모델) | 0.642 → **0.858** (+21.6 %p [+14.7, +28.4]) | 미재현 (로컬 LLM 필요) |
| 리랭킹 (Milestone 5) | MRR +5~10 %p | 노트북 01–14 재실행 성공 (커밋된 결과 사용) |
| 공지 번역 TranslateGemma 12B | 사실 오류 없음: 개발 50/52, 평가 20/20 (날짜·시간·금액·링크·이름·용어) | 미재현 (GPU 필요) |
| 채팅 1회 비용 | 약 US$0.003–0.006 (측정 토큰 × 공시 가격, 추정치) | — |

* 재현 수치는 원래 값과 소수점 둘째 자리에서 다르지만 모두 원래 신뢰구간 안에 있고, 같은 환경에서는 실행마다 동일합니다.
  차이는 라이브러리 버전과 원래 실험 이후의 코드 변경 때문입니다([evaluation/README.md](evaluation/README.md) §3).
* **측정하지 않은 것:** Gemini 답변의 정확도·충실도(사람 평가 없음), 번역의 자연스러움(원어민 평가 없음).

상세 보고서: [docs/research/RAG-RESULTS.md](docs/research/RAG-RESULTS.md),
[docs/research/rag-v2/FINAL-REPORT.md](docs/research/rag-v2/FINAL-REPORT.md),
[docs/research/TRANSLATION-EVALUATION.md](docs/research/TRANSLATION-EVALUATION.md),
[docs/research/COST-EVALUATION.md](docs/research/COST-EVALUATION.md).

## 10. 데이터베이스 구조

마이그레이션 20개(`supabase/migrations/`)를 빈 PostgreSQL 18 + pgvector 0.8.7에 적용해 확인한 결과:
**테이블 36개, 뷰 1개, RLS 정책 46개, 함수 53개, 인덱스 103개**. 전체 ERD와 컬럼 목록은 자동 생성했습니다:
[docs/database/ERD.md](docs/database/ERD.md), [docs/database/TABLES.md](docs/database/TABLES.md),
스키마 덤프 [docs/database/schema_public.sql](docs/database/schema_public.sql).

```mermaid
erDiagram
    categories ||--o{ knowledge_sources : category
    knowledge_sources ||--o{ source_documents : source_id
    source_documents ||--o{ document_versions : document_id
    document_versions ||--o{ document_chunks : version_id
    source_documents ||--o{ announcements : document_id
    announcements ||--o{ announcement_translations : announcement_id
    document_versions ||--o{ document_translations : version_id
    source_documents ||--o{ ingestion_jobs : document_id
    ai_conversations ||--o{ ai_messages : conversation_id
    document_chunks {
        uuid id PK
        uuid version_id FK
        vector embedding "384차원, HNSW 코사인"
        tsvector search_tsv "전문 검색 (GIN)"
    }
```

## 11. 설치 및 실행 방법

필요: Node.js 20+, Python 3.11, PostgreSQL + pgvector 또는 Supabase 프로젝트(무료 플랜 가능).

```bash
cd LLMfinal
cp .env.example .env                     # Supabase 값 입력; 답변 생성은 LLM_PROVIDER=gemini + LLM_API_KEY

# 백엔드
python3.11 -m venv .venv && .venv/bin/pip install -r backend/requirements-lock.txt
cd backend && ../.venv/bin/uvicorn app.main:app --reload --port 8000     # http://localhost:8000/docs

# 프론트엔드 (새 터미널, LLMfinal 폴더에서)
cd apps/web && npm ci && cp ../../.env.example .env.local      # NEXT_PUBLIC_* 줄만 남김
npm run dev                                                             # http://localhost:3000
```

데이터베이스: `supabase/migrations/`를 파일 이름 순서로 적용한 뒤 `supabase/seed.sql`, 첫 관리자는
[docs/setup.md](docs/setup.md). 로컬 임시 DB에서 검증하는 방법:

```bash
PG_BIN=<pgvector가 있는 PostgreSQL bin> scripts/scratch_db.sh start /tmp/schdb && source /tmp/schdb/env
scripts/run_sql_tests.sh scratch                 # 마이그레이션 20개 + seed 적용, SQL·RLS 테스트 15개 파일 실행
scripts/scratch_db.sh stop /tmp/schdb
```

지식 베이스 가져오기: 관리자 화면에서 문서를 업로드·승인하거나, 실험용으로는 아래 재현 방법처럼 메모리 저장소에
`data/processed/`의 코퍼스를 바로 색인합니다(평가 스크립트가 수행).

## 12. 실험 재현 방법

```bash
python3.11 -m venv .venv-research && .venv-research/bin/pip install -r research/requirements-lock.txt   # 노트북용
python3 scripts/setup_eval_data.py      # 데이터 SHA-256 확인 + backend/.eval-cache/ 배치
cd backend
../.venv/bin/python ../scripts/rag_research_eval.py --set heldout --out ../evaluation/results/my_run/heldout.json   # 검색 (CPU 약 5분)
../.venv/bin/python ../scripts/rag_v2/build_testset.py --check                                                   # TEST 무결성
../.venv/bin/python ../scripts/rag_v2/retrieval_eval.py --split test --configs baseline --tag MYRUN --final       # TEST 기준선
cd .. && RAG_SNAPSHOT=corpus_v1 .venv-research/bin/python research/scripts/run_notebooks.py                       # 노트북 01–14
```

GPU·LLM이 필요한 실험(번역, 질의 재작성, 답변 평가)과 전체 명령: [evaluation/README.md](evaluation/README.md).

## 13. 프로젝트 폴더 구조

```text
LLMfinal/
├── README.md / README.en.md     제출 설명서 (한국어 / 영어)
├── .env.example                 환경 변수 예시 (값 없음)
├── render.yaml                  Render 배포 설정
├── apps/web/                    Next.js 프론트엔드 (학생 화면, AI 오피스, 관리자; 5개 언어 메시지)
├── backend/                     FastAPI 백엔드 (app/, tests/, requirements*.txt, requirements-lock.txt)
├── supabase/                    migrations/ (20), rollback/, seed.sql, tests/ (SQL·RLS), functions/
├── scripts/                     로컬 스택, 평가·벤치마크 스크립트와 데이터셋·결과 (benchmarks/, rag_v2/)
├── research/                    Milestone 5 연구: 노트북 01–14, 스크립트, 데이터, 그림, 보고서
├── data/                        코퍼스 스냅샷 (processed/), 문서 메타데이터 (metadata/), 원본 안내 (raw/)
├── evaluation/                  실험 색인 README, 이번 재현 결과 (results/reproduction_2026-12-12/)
├── docs/                        아키텍처, 데이터베이스(ERD), 연구 보고서, 운영 안내, 제출 점검표
└── presentation/                최종 발표 자료 (PPTX, PDF, 요약 문서, 스크린숏)
```

## 14. 서비스 화면 및 주요 기능 설명

| | |
|---|---|
| <img src="docs/readme/chat-answer.webp" alt="AI 어시스턴트 답변"> | **AI 어시스턴트.** 영어로 기숙사 퇴사 기간을 물으면 한국어 원문 공지 2개를 근거로 답하고 출처를 표시합니다. |
| <img src="docs/readme/knowledge-center.webp" alt="지식 센터"> | **지식 센터.** 승인된 문서만, 출처 기관 배지·카테고리·확인일과 함께 표시합니다. |
| <img src="docs/readme/announcement-translated.webp" alt="번역된 공지"> | **검증된 번역.** 검토자가 승인한 번역만 "검증된 번역" 배지와 한국어 원문 링크와 함께 공개됩니다. |
| <img src="docs/final-release/screenshots/translation/autotr-4-draft-for-review.png" alt="번역 검토 화면"> | **번역 검토 (관리자).** 한국어 원문과 TranslateGemma 12B 초안을 나란히 비교해 수정·승인합니다. 초안은 승인 전까지 비공개입니다. |
| <img src="docs/readme/ai-office.webp" alt="AI 지원 오피스"> | **AI 지원 오피스.** 14개 창구가 각자 맡은 분야만 안내하고, 비자 창구는 자격을 판단하지 않습니다. |
| <img src="docs/final-release/screenshots/monitoring/monitoring-4-after-run.png" alt="모니터링"> | **매일 출처 모니터링 (관리자).** 창구별 점검 결과와 검토 대기 항목, 서버 스위치와 긴급 정지. 스스로 공개하지 않습니다. |

관리자 화면 2장은 로컬 테스트 환경(가상 공지, 모의 웹사이트)에서, 나머지는 실제 사이트에서 찍었습니다.

## 15. 한계점 및 향후 개선 방향

| 한계 | 개선 방향 |
|---|---|
| 평가 레이블을 AI가 작성했고 사람이 검토하지 않음 | 검토 시트(`research/data/review/`, `scripts/benchmarks/rag_v2/testset_v0.3_review.csv`)로 사람 검토 후 reviewed-1.0 데이터셋 |
| Gemini 답변 품질(정확도·충실도) 미측정 | 한도를 정한 평가 실행과 루브릭(`research/configs/answer_rubric_v1.md`)으로 사람 채점 |
| 질의 재작성이 없는 경로(LLM 장애·한도 초과)에서 근거 도달률 64 % | 재작성 실패 모니터링, 로컬 대체 재작성 |
| 리랭커가 정확도를 높이지만 무료 서버 메모리로 미적용 | INT8 ONNX 리랭커 또는 상위 플랜 |
| 짧은 공지에 대한 다른 언어 질문, 긴 문서 속 비자 규정 누락 | 청커 v2 적용, 공지 요약 색인 |
| 번역의 자연스러움은 원어민 평가 없음 | 언어별 검토자 평가 |
| Render 무료 플랜 절전, Google의 서버 위치 차단(2026-12) | 유료 플랜 또는 지역 이전, Supabase 중계 함수(구현됨) |

전체 목록: [docs/final-release/CURRENT-LIMITATIONS.md](docs/final-release/CURRENT-LIMITATIONS.md).

## 16. 참고자료 및 출처

**데이터 출처:** 국립국제교육원(NIIED) Study in Korea (https://www.studyinkorea.go.kr), 순천향대학교 공지사항
(https://home.sch.ac.kr, https://sgee.sch.ac.kr). 문서별 출처: `data/metadata/document_inventory.csv`.

**모델:** Wang et al., *Multilingual E5 Text Embeddings* (2024) — `intfloat/multilingual-e5-small` ·
Google Gemini API (Gemini 3.1 / 3.5 Flash-Lite) · Google *TranslateGemma* (Gemma Terms of Use) ·
Qwen 2.5 7B Instruct (Apache 2.0) · `cross-encoder/mmarco-mMiniLMv2-L12-H384-v1` · `BAAI/bge-reranker-v2-m3`.

**방법:** Lewis et al., *Retrieval-Augmented Generation for Knowledge-Intensive NLP Tasks* (NeurIPS 2020) ·
Järvelin & Kekäläinen, *Cumulated gain-based evaluation of IR techniques* (nDCG, 2002) · Efron & Tibshirani,
*An Introduction to the Bootstrap* (1993) · Holm, *A simple sequentially rejective multiple test procedure* (1979).

**소프트웨어:** Next.js, FastAPI, Supabase, PostgreSQL, pgvector, ONNX Runtime, PyMuPDF, Ollama.

---

<sub>비공식 학생 프로젝트이며 순천향대학교가 운영하는 서비스가 아닙니다.</sub>
