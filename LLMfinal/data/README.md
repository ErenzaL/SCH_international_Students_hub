# 데이터 (data/)

모든 수치는 이 폴더의 파일에서 직접 센 값입니다. 학생 개인정보, 대화 기록, 계정 정보는 포함되어 있지 않습니다.

## 구성

| 경로 | 내용 |
|---|---|
| `processed/` | 실험에 사용한 지식 베이스 코퍼스 스냅샷 4개 (승인·공개된 문서의 추출 텍스트, JSON) + `SHA256SUMS` |
| `metadata/document_inventory.csv` | 스냅샷에 포함된 문서 목록: ID, 제목, 종류, 언어, 카테고리, 기관, 출처 URL, 글자 수, 본문 SHA-256, 포함된 스냅샷 |
| `metadata/original_pdfs.json` | 원본 PDF 7개의 메타데이터(제목, 쪽수, 크기, SHA-256 앞 16자리, 추출기). PDF 파일 자체는 포함하지 않음 |
| `raw/README.md` | 원본 PDF를 포함하지 않은 이유와 구하는 방법 |

질문·정답 데이터셋과 결과 파일은 코드가 읽는 위치에 그대로 있습니다. 전체 목록은 [../evaluation/README.md](../evaluation/README.md)를 보세요.

## 코퍼스 스냅샷 (`processed/`)

| 파일 | 항목 수 | 글자 수 | 청크 수 (v1 청커) | 사용처 |
|---|---|---|---|---|
| `corpus_rag_2026-11-26_27docs.json` | 27 (문서 20 + 공지 7) | 372,979 | 749 | `rag_research_eval.py` (README의 대표 결과 94 %, MRR 0.736), RAG v2 테스트셋 v0.3 |
| `corpus_v1_2026-11-23_22docs.json` | 22 | 287,948 | — | 연구 노트북 `RAG_SNAPSHOT=corpus_v1` (Milestone 4·5) |
| `corpus_v2_2026-11-23_24docs.json` | 24 | 379,279 | — | 연구 노트북 `RAG_SNAPSHOT=corpus_v2` (Milestone 5) |
| `corpus_milestone1-2_2026-11-23_22docs.json` | 22 | 287,948 | — | `retrieval_pilot_v0.1_milestone1/2` 결과 |

* 각 파일은 결과 파일에 기록된 SHA-256과 일치함을 확인했습니다(`SHA256SUMS`, `scripts/setup_eval_data.py`가 실행할 때마다 다시 확인).
* 청크는 저장하지 않습니다. 백엔드 청커(`backend/app/services/chunking.py`)가 코퍼스에서 결정적으로 다시 만듭니다. 27개 문서 코퍼스는 749개 청크가 됩니다(결과 파일 `index.chunks`).
* 텍스트는 원래 Supabase의 승인된 공개 문서이며, 실제 사이트의 지식 센터에서 누구나 볼 수 있는 내용입니다. 저장소 소유자의 결정으로 이 제출 폴더에 포함했습니다(이전에는 공개 저장소에 넣지 않았습니다).
* `corpus_rag_2026-11-26_27docs.json`은 2026-12-12에 공개 API에서 다시 받은 코퍼스에서 2026-11-26 이후 게시된 공지 2개를 뺀 것으로, 원래 실험 파일과 SHA-256이 바이트 단위로 일치합니다(`7bb1a20f19fd28bc…`).

### 원본 문서 (PDF)

| 문서 | 쪽수 | 언어 |
|---|---|---|
| Guide for International Student in Korea | 104 | en |
| 한국 유학생 생활 가이드북 | 94 | ko |
| 모집요강 | 14 | ko |
| 외국인학생취업관련 정보 | 6 | ko |
| 수강신청 안내 | 5 | ko |
| 수강신청 주의사항 | 2 | ko |

현재 버전 PDF 6개, 합계 225쪽. 나머지 문서는 Study in Korea 등 공식 웹페이지와 SCH 공지(출처 URL은 `metadata/document_inventory.csv`)입니다.

## 다시 받는 방법

```bash
python3 scripts/setup_eval_data.py      # 커밋된 스냅샷을 검증하고 backend/.eval-cache/에 배치 (평가 스크립트용)
# 현재 공개 코퍼스를 새로 받기 (결과는 시간이 지나면 달라질 수 있음)
cd backend && python ../scripts/eval_retrieval_benchmark.py --fetch-corpus https://sch-hub-api.onrender.com
# 번역 평가용 SCH 공지 (텍스트는 커밋하지 않음; 매니페스트의 URL과 SHA-256으로 다시 받고 검증)
cd backend && python ../scripts/build_announcement_corpus.py
```

2026-12-13 확인 결과: 개발용 공지 26개 중 21개를 다시 받았고, 그중 6개는 매니페스트 작성 이후 학교에서 수정되어 해시가
다릅니다. 5개는 게시판 목록에서 더 이상 찾을 수 없습니다. 따라서 번역 평가의 입력 텍스트는 완전히 재현되지 않습니다
(한계로 기록, `../docs/SUBMISSION_CHECKLIST.md`).
