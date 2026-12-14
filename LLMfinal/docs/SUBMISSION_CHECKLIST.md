# 제출 점검표 (LLMfinal)

점검일: 2026-12-12 ~ 13 · 점검 환경: macOS arm64 (Apple Silicon), Python 3.11.15, Node.js 26.5, PostgreSQL 18.7 + pgvector 0.8.7
아래 "통과"는 실제로 실행해 확인한 항목만 적었습니다. 실행하지 않은 항목은 "미실행"으로 표시했습니다.

## 1. 교수님 요구 사항

| 요구 사항 | 상태 | 근거 |
|---|---|---|
| 저장소 루트의 `LLMfinal` 폴더 (대소문자 일치) | ✅ | `LLMfinal/` |
| 재현에 필요한 전체 소스 코드 | ✅ | `apps/web`, `backend`, `supabase`, `scripts`, `research` (Git에 추적된 파일만 복사; `node_modules`·빌드·캐시 제외) |
| 재현에 필요한 데이터셋 | ✅ (일부 제한) | 코퍼스 스냅샷 4개 `data/processed/`, 질문 세트 6종, 결과 파일. 원본 PDF는 재배포하지 않음 (§4) |
| 최종 발표 자료 | ✅ | `presentation/` (PPTX, PDF, 요약 문서 5개, 스크린숏) |
| 프로젝트와 평가 실험의 재현 | ✅ (일부 제한) | §3 재현 테스트 결과, `evaluation/README.md` |

## 2. 포함된 내용

| 구분 | 경로 | 비고 |
|---|---|---|
| 프론트엔드 | `apps/web/` | `package.json`, `package-lock.json` 포함 |
| 백엔드 | `backend/` | `requirements*.txt` + **`requirements-lock.txt`** (테스트를 통과한 정확한 버전, 새로 추가) |
| DB | `supabase/migrations/` (20), `rollback/`, `seed.sql`, `tests/` (SQL·RLS 15개 파일), `functions/gemini-relay` | |
| DB 문서 | `docs/database/` | `schema_public.sql` (pg_dump), `ERD.md`, `TABLES.md` — `scripts/generate_db_docs.py`로 생성 |
| RAG 구현 | `backend/app/services/{chunking.py, retrieval/, assistant/, embeddings/, ingestion/, llm/}` | 파싱·청킹·임베딩·하이브리드 검색·리랭커(기본 꺼짐)·LLM 대체 모델 |
| 번역 | `backend/app/gpu_worker/`, `backend/app/services/translation*.py` | TranslateGemma (Ollama) |
| 평가 스크립트 | `scripts/rag_research_eval.py`, `scripts/rag_v2/`, `scripts/bench_announcements.py`, `research/scripts/` | |
| 평가 데이터셋 | `scripts/benchmarks/`, `research/data/benchmarks/` | DEV 100, VALIDATION 100, TEST 210, negatives 35, cross-language 108 |
| 평가 결과 | `scripts/benchmarks/results/`, `research/data/results/`, `evaluation/results/reproduction_2026-12-12/` | 원래 결과 + 이번 재현 결과 |
| 연구 노트북 | `research/notebooks/01–14` + `research/requirements-lock.txt` | `research/milestone-5` 브랜치에서 가져옴 (`main`에는 없던 폴더) |
| 코퍼스 | `data/processed/` (4개, SHA-256 확인) + `data/metadata/` | 소유자 결정으로 텍스트 포함 |
| 청킹 변형 코퍼스 | `research/data/experiments/chunking/C0–C3/corpus.json` | 원본 PDF에서 다시 만들어 기록된 SHA-256과 일치 확인 |

## 3. 재현 테스트 결과

| 테스트 | 명령 | 결과 |
|---|---|---|
| 백엔드 의존성 (새 가상환경) | `pip install -r backend/requirements-dev.txt` | ✅ 설치됨 (첫 시도는 네트워크 오류, 재시도 성공) |
| 백엔드 테스트 + DB 통합 테스트 | `pytest` (임시 DB 연결) | ✅ **1,222 통과**, 10 건너뜀, 1 실패 → 실패 1건은 이번에 추가한 `.env.example` 주석 때문이었고, 수정 후 해당 테스트 재실행 통과 |
| 백엔드 lint | `ruff check .` | ⚠️ 1건: `app/services/assistant/citation_check.py` import 순서 (I001). `main`에 원래 있던 경고, 기능 영향 없음 |
| 프론트엔드 설치 | `npm ci` | ✅ |
| 프론트엔드 타입 검사 / lint | `npm run typecheck`, `npm run lint` | ✅ 오류 없음 |
| 프론트엔드 테스트 | `npm test` | ✅ **286 통과** (46개 파일) |
| 프론트엔드 빌드 | `npm run build` | ✅ |
| DB 생성 (빈 PostgreSQL) | `scripts/scratch_db.sh` + `scripts/run_sql_tests.sh` | ✅ 마이그레이션 20개 + seed 적용, **SQL·RLS 테스트 15개 파일 모두 통과** |
| DB 구조 | `scripts/generate_db_docs.py` | 테이블 36 (모두 RLS), 뷰 1, 정책 46, 함수 53, 인덱스 103, 확장 vector 0.8.7 · pg_trgm |
| 데이터 무결성 | `scripts/setup_eval_data.py` | ✅ 4개 파일 SHA-256 일치 |
| 수집·청킹·임베딩·검색 | `rag_research_eval.py --set heldout/dev` | ✅ 27개 문서 → 749 청크 (원래와 동일), e5 int8 ONNX. 수치는 §3.1 |
| 결정성 | 같은 환경에서 2회 실행 | ✅ 동일 (MRR 0.743 / 0.743) |
| TEST 세트 무결성 | `rag_v2/build_testset.py --check` | ✅ `52f216ed7e5d7d1f` 일치 |
| TEST 기준선 | `rag_v2/retrieval_eval.py --split test --configs baseline` | ✅ 근거 도달률 0.642 (원래 0.642) |
| 연구 노트북 | `research/scripts/run_notebooks.py` | ✅ corpus_v1 **14/14**, corpus_v2 **12/12** |
| 청킹 변형 재생성 | `research/scripts/pdf_chunk_variants.py` (원본 PDF 필요) | ⚠️ 6개 중 4개 일치 (C0–C3). C4·P1은 현재 추출 코드로 해시가 달라 미포함 |
| 번역 공지 다시 받기 | `scripts/build_announcement_corpus.py` | ⚠️ 26개 중 21개 받음, 그중 6개는 학교에서 수정됨, 5개는 목록에서 사라짐 |
| Supabase 중계 함수 | `deno test supabase/functions/gemini-relay/index_test.ts` | ✅ 5 통과 |
| 루트 프로젝트 영향 | 루트 `backend`에서 `pytest` (DB 없이) | ✅ 1,165 통과, 68 건너뜀 (DB 필요 테스트) — `LLMfinal/` 추가 전과 동일 |
| README 링크·이미지 | 스크립트로 모든 상대 경로 확인 | ✅ 새로 쓴 문서 7개의 링크·이미지 모두 존재 |

### 3.1 검색 재현 수치 (VALIDATION 100문항, production hybrid)

| | Recall@1 | Recall@10 | MRR@10 |
|---|---|---|---|
| 원래 (2026-11-26) | 0.63 | 0.94 | 0.736 [0.663–0.807] |
| 재현 (새 환경) | 0.65 | 0.92 | 0.743 |
| 재현 (개발 당시 환경) | 0.65 | 0.93 | 0.745 |

차이는 라이브러리 버전과 원래 실험 이후 코드 변경 때문이며(원래 실험 커밋은 저장소 기록 재작성으로 남아 있지 않음),
모두 원래 신뢰구간 안에 있습니다. 결론(하이브리드 > 벡터 단독, p < 0.001)은 동일합니다.

### 3.2 루트 프로젝트 영향

`LLMfinal/` 추가는 배포에 영향을 주지 않습니다. 배포 워크플로(`.github/workflows/render-deploy.yml`)는 경로가
`backend/`, `apps/web/`, `render.yaml`로 **시작하는** 변경에만 반응하므로 `LLMfinal/...`은 배포를 일으키지 않습니다.
Render 서비스는 루트의 `backend`, `apps/web`을 빌드합니다. 루트 코드와 Git 기록은 바꾸지 않았습니다.

## 4. 없거나 제공할 수 없는 파일

| 항목 | 이유 | 대안 |
|---|---|---|
| 원본 PDF 7개 | 재배포 권한 미확인; 프로젝트 원칙상 공개 저장소에 올리지 않음 | 추출 텍스트(`data/processed/`), 제목·쪽수·SHA-256(`data/metadata/original_pdfs.json`), 발행 기관 안내(`data/raw/README.md`) |
| 번역 평가용 공지 텍스트 36개 | 학교 공지 원문; 커밋하지 않는 원칙 유지 | 매니페스트(URL, SHA-256)로 다시 받기. 단 일부 공지가 수정·삭제되어 완전 재현 불가 |
| 번역 결과 텍스트 | 학교 GPU 서버에만 있었음 | 수치 결과 `scripts/benchmarks/results/announcements_*.json` |
| 청킹 변형 C4·P1 `corpus.json` | 현재 코드로 재생성 시 기록된 해시와 다름 | 원래 실험 결과 파일은 포함 |
| 리랭커 모델 가중치 (약 1 GB) | 다시 받을 수 있는 모델 | `research/scripts/export_reranker_onnx.py`, `requirements-rerank.txt` |
| e5 임베딩 모델 | 첫 실행 때 Hugging Face에서 자동 다운로드 | — |
| 운영 DB 데이터, 학생 대화 | 개인정보 | 승인된 공개 문서만 코퍼스로 포함 |

## 5. 필요한 외부 의존성

| 의존성 | 필요한 경우 | 재현에 필수? |
|---|---|---|
| Python 3.11, Node.js 20+ | 항상 | 예 |
| PostgreSQL + pgvector 0.8 (또는 Supabase) | 서비스 실행, DB 테스트 | 서비스: 예 / 검색 실험: 아니오 (메모리 저장소) |
| Hugging Face 접속 | e5 모델 첫 다운로드 | 예 (1회) |
| Gemini API 키 (`LLM_API_KEY`) | 실제 답변 생성 | 아니오 (없으면 근거 구절만 표시; 평가는 모의 모델) |
| Ollama + Qwen 2.5 7B | RAG v2 질의 재작성·답변 평가 | 해당 실험만 |
| GPU (RTX 4070급) + Ollama + TranslateGemma 12B | 번역 실험, GPU 워커 | 해당 실험만 |
| Render, GitHub Actions | 배포 | 아니오 |

## 6. 남은 수동 작업

1. 이 폴더를 검토한 뒤 직접 커밋·푸시 (아래 명령). 저는 푸시하지 않았습니다.
2. 코퍼스 텍스트를 공개 저장소에 올리는 것에 대한 최종 확인 (2026-12-12 소유자가 "포함"으로 결정).
3. 원하면 사람 검토: `scripts/benchmarks/rag_v2/testset_v0.3_review.csv`, `research/data/review/`.
4. 발표 자료(`presentation/`)는 2026-11-28 기준이며, 이번 재현 수치는 반영되어 있지 않습니다.

## 7. 보안 점검 결과

Git이 추가할 파일 1,352개 전부(무시 대상 제외)를 검사했습니다.

| 검사 | 결과 |
|---|---|
| Google / Anthropic / OpenAI / AWS / GitHub / Render / Slack 키, `sb_secret_`·`sb_publishable_` 키, JWT, 개인 키, 배포 훅 URL, Cloudflare 토큰 | 0건 |
| 비밀번호가 들어간 DB URL | 2건 — 모두 테스트용 가짜 값(`pw`, `postgres`)과 `<password>` 자리표시자, 문제 없음 |
| 실제 `.env` 파일 | 없음 (`.env.example`만, 값은 비어 있거나 자리표시자) |
| 소유자 이메일 주소 | 0건 |
| 20 MB 초과 파일 | 없음 |
| 학생 개인정보 | 코퍼스에서 주민번호·학번 형식 0건. 연락처는 대사관·기관의 공개 대표 번호와 이메일뿐 |
| 제외 확인 | `node_modules`, `.next`, `.venv`, `__pycache__`, `backend/.eval-cache`, `research/data/raw_private`, 모델 파일, OS·IDE 파일은 `LLMfinal/.gitignore`로 제외 |

## 8. 커밋·푸시 명령 (검토 후 직접 실행)

```bash
cd /Users/linerenza/Desktop/SCH_international_student_HUB/sch-hub-clean
git switch submission/llmfinal
git status --short | head                 # LLMfinal/ 만 새로 추가되어야 함
git add LLMfinal
git commit -m "Add LLMfinal: self-contained submission (code, data, evaluation, reproduction results)"
git push -u origin submission/llmfinal    # 검토용 브랜치로 먼저 올리기 (배포 안 됨)
# main에 합칠 때 (LLMfinal/ 경로만 바뀌므로 Render 배포는 일어나지 않음):
git switch main && git merge --ff-only submission/llmfinal && git push origin main
```
