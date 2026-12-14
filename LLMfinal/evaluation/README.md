# 평가 (evaluation/)

실험 데이터셋, 스크립트, 결과는 코드가 읽는 원래 위치(`scripts/benchmarks/`, `scripts/rag_v2/`, `research/`)에 그대로
두었습니다. 옮기면 스크립트의 경로가 깨지기 때문입니다. 이 문서는 각 실험의 **데이터셋 → 스크립트 → 저장된 결과 →
재현 결과**를 연결하는 색인이며, `results/reproduction_2026-12-12/`에는 이번 제출을 위해 실제로 다시 실행한 결과가
있습니다.

> 모든 질문과 정답 레이블은 AI 어시스턴트(Claude)가 코퍼스를 읽고 작성했으며, **사람이 검토하지 않았습니다**.
> 결과는 "로컬 평가" 수치이지 사람이 검증한 정확도가 아닙니다.

## 1. 데이터셋

| 데이터셋 | 파일 | 질문 수 | 구성 | 용도 |
|---|---|---|---|---|
| DEV retrieval-pilot-0.1 | `scripts/benchmarks/retrieval_pilot_v0.1.json` | 100 | 20 시나리오 × 5개 언어 | 개발·튜닝 |
| VALIDATION retrieval-heldout-0.2 | `research/data/benchmarks/retrieval_heldout_v0.2.json` | 100 | 20 시나리오 × 5개 언어 | 튜닝에 쓰지 않은 검증 |
| TEST retrieval-test-0.3 | `scripts/benchmarks/rag_v2/testset_v0.3.json` | 210 | 42 정보 요구 × 5개 언어, 정답 인용문 57개 | 사전 등록된 최종 실험 |
| DEV negatives 0.1 | `scripts/benchmarks/rag_v2/dev_negatives_v0.1.json` | 35 | 답할 수 없는 질문 | 근거 게이트 조정 |
| Cross-language en↔ko v1 | `scripts/benchmarks/crosslang_en_ko_v1.json` | 108 | 영어 질문 ↔ 한국어 공지 | 언어 간 검색 |
| 공지 번역 (개발 / 평가) | `scripts/benchmarks/announcement_corpus_manifest*.json` | 26 / 10 공지 | 한국어 → 영어·인도네시아어 | TranslateGemma 평가 |

언어: ko, en, id, vi, zh-CN (모든 검색 데이터셋에서 같은 수). 코퍼스는 [../data/README.md](../data/README.md).

## 2. 실험별 색인

| # | 실험 | 스크립트 | 저장된 결과 | 보고서 |
|---|---|---|---|---|
| E1 | 검색 기준선과 하이브리드 순위 (vector / legacy hybrid / no bridge / production hybrid) | `scripts/rag_research_eval.py` | `scripts/benchmarks/results/rag_research_{dev,heldout}.json` | `docs/research/RAG-RESULTS.md` |
| E2 | RAG v2: 질의 변형, 청커 v2, 근거 게이트, 프롬프트 인젝션, 답변 평가(Qwen 2.5 7B 대리 모델) | `scripts/rag_v2/*.py` | `scripts/benchmarks/results/rag_v2/` | `docs/research/rag-v2/FINAL-REPORT.md`, `EXPERIMENT-LOG.md` |
| E3 | Milestone 5: 오류 분석, 다국어 리랭킹(mMiniLM, bge-reranker-v2-m3), 문맥 선택, 통계 비교, PDF 청크 품질, 신뢰성 | `research/scripts/*`, 노트북 01–14 | `research/data/results/`, `research/data/experiments/` | `research/reports/milestone5_final_report.md` |
| E4 | 공지 번역 (Qwen 2.5 7B, TranslateGemma 4B·12B) | `scripts/bench_announcements.py` | `scripts/benchmarks/results/announcements_*.json` | `docs/research/TRANSLATION-EVALUATION.md` |
| E5 | 언어 간 검색 | `scripts/eval_crosslang.py` | `scripts/benchmarks/results/crosslang_dev_v1.json` | `docs/research/RAG-RESULTS.md` |
| E6 | 비용 | 토큰 측정 × 공시 가격 | `docs/research/COST-EVALUATION.md` | 같은 문서 |

## 3. 이번 제출을 위해 실제로 다시 실행한 것 (2026-12-12 ~ 13)

환경: macOS arm64, Python 3.11.15, 이 폴더의 `requirements*.txt`로 새로 만든 가상환경(정확한 버전은
`backend/requirements-lock.txt`, `research/requirements-lock.txt`). GPU와 LLM API는 쓰지 않았습니다.

### E1 검색 재현 — 같은 코퍼스(27개 문서, 749 청크), 같은 임베딩 모델(multilingual-e5-small int8 ONNX)

| 구성 | 데이터셋 | 원래 결과 R@1 / R@10 / MRR@10 | 재현 결과 R@1 / R@10 / MRR@10 |
|---|---|---|---|
| vector only | VALIDATION | 0.50 / 0.83 / 0.631 | 0.51 / 0.81 / 0.629 |
| hybrid (legacy) | VALIDATION | 0.47 / 0.82 / 0.601 | 0.51 / 0.80 / 0.631 |
| hybrid without bridge | VALIDATION | 0.61 / 0.92 / 0.727 | 0.63 / 0.90 / 0.732 |
| **hybrid (production)** | VALIDATION | **0.63 / 0.94 / 0.736** [0.663–0.807] | **0.65 / 0.92 / 0.743** |
| **hybrid (production)** | DEV | 0.75 / 0.99 / 0.848 | 0.73 / 1.00 / 0.838 |

* 결론은 그대로 재현됩니다. production hybrid − vector only의 MRR@10 차이는 원래 +0.104 (p = 0.0004), 재현
  +0.114이며, 모든 차이는 원래 95 % 신뢰구간 안에 있습니다. 결과 파일: `results/reproduction_2026-12-12/rag_research_{heldout,dev}.json`.
* **숫자가 정확히 같지는 않습니다.** 같은 환경에서 두 번 실행하면 결과가 동일했으므로(MRR 0.743, 0.743) 무작위성이
  아닙니다. 개발 당시의 다른 가상환경으로 실행하면 0.745가 나와, 라이브러리 버전(onnxruntime 등)과 원래 실험(2026-11-26)
  이후 `main`에 들어간 코드 변경이 차이의 원인입니다. 원래 실험 커밋은 저장소 기록이 다시 만들어지면서 더 이상 없습니다.

### E2 RAG v2 테스트셋

* `python scripts/rag_v2/build_testset.py --check` → `OK frozen=52f216ed7e5d7d1f rebuilt=52f216ed7e5d7d1f`
  (210개 질문이 코퍼스에서 바이트 단위로 다시 만들어짐).
* TEST 기준선(R0, LLM 질의 재작성 없음, 메모리 저장소, seed 1) 재실행 — 원래 최종 실행 T1과 비교:

  | 지표 | 원래 (T1 R0) | 재현 |
  |---|---|---|
  | 정답 인용문이 모델 문맥에 들어감 (ctx_hit) | 0.642 | **0.642** |
  | 정답 문서가 모델 문맥에 들어감 (ctx_doc_hit) | 0.842 | 0.837 |
  | hit@1 / hit@10 | 0.647 / 0.942 | 0.632 / 0.947 |
  | MRR / nDCG@10 | 0.742 / 0.765 | 0.730 / 0.757 |

  결과 파일: `results/reproduction_2026-12-12/ragv2_test_baseline_memory.json`.
* 질의 재작성·답변 평가(R2, A9 등)는 로컬 Ollama의 Qwen 2.5 7B가 필요해 다시 실행하지 않았습니다.

### E3 연구 노트북 01–14

* `RAG_SNAPSHOT=corpus_v1`: **14 / 14 성공**, `RAG_SNAPSHOT=corpus_v2`: **12 / 12 성공**
  (`results/reproduction_2026-12-12/notebook_validation_*.json`). 노트북은 커밋된 결과 파일만 읽습니다.
* 노트북 14가 쓰는 청킹 변형 코퍼스 C0–C3를 원본 PDF에서 다시 만들었고, 기록된 SHA-256과 4개 모두 일치해 커밋했습니다.
  C4·P1은 현재 PDF 추출 코드로는 기록된 해시와 달라 포함하지 않았습니다(해당 결과 파일은 원래 실행의 것).
* 노트북을 다시 실행하면 `research/data/results/retrieval_summary.csv` 등 4개 요약 CSV의 **production** 행이 커밋된
  값과 다릅니다. 현재 노트북 코드는 문서 ID 별칭을 고친 `*_rescored.csv`를 읽지만, 커밋된 요약은 그 이전 파일로 계산되어
  있기 때문입니다(예: production E2 VALIDATION R@1 0.60 → 0.68). 커밋된 파일은 그대로 두고, 다시 생성된 파일을
  `results/reproduction_2026-12-12/research_regenerated/`에 보관했습니다. **local** 행은 변하지 않습니다.
* 리랭커 후보 재계산(`rerank_all.sh`)은 별도 환경(`requirements-rerank.txt`)과 모델 다운로드(약 1 GB)가 필요해
  다시 실행하지 않았습니다. 노트북은 커밋된 리랭킹 결과를 사용합니다.

### E4 번역

다시 실행하지 않았습니다. 학교 GPU(RTX 4070)의 Ollama + TranslateGemma 12B가 필요합니다. 입력 공지는 매니페스트로
다시 받을 수 있으나, 2026-12-13 기준 개발용 26개 중 21개만 받을 수 있었고 그중 6개는 학교에서 수정되어 해시가 다릅니다.
저장된 결과(`scripts/benchmarks/results/announcements_*.json`)가 보고된 수치의 근거입니다.

## 4. 재현 명령

```bash
# 0) 환경
python3.11 -m venv .venv-backend && .venv-backend/bin/pip install -r backend/requirements-lock.txt
python3.11 -m venv .venv-research && .venv-research/bin/pip install -r research/requirements-lock.txt
python3 scripts/setup_eval_data.py                         # 데이터 SHA-256 확인 + backend/.eval-cache/ 배치

# 1) E1 검색 (CPU, 각 약 5분; 첫 실행 때 e5 ONNX 모델을 Hugging Face에서 받음)
cd backend
../.venv-backend/bin/python ../scripts/rag_research_eval.py --set heldout --out ../evaluation/results/my_run/rag_research_heldout.json
../.venv-backend/bin/python ../scripts/rag_research_eval.py --set dev     --out ../evaluation/results/my_run/rag_research_dev.json

# 2) E2 테스트셋 무결성 + TEST 기준선
../.venv-backend/bin/python ../scripts/rag_v2/build_testset.py --check
../.venv-backend/bin/python ../scripts/rag_v2/retrieval_eval.py --split test --configs baseline --tag MYRUN --final
cd ..

# 3) E3 노트북 (커널 이름 sch-research)
.venv-research/bin/python -m ipykernel install --user --name sch-research
RAG_SNAPSHOT=corpus_v1 .venv-research/bin/python research/scripts/run_notebooks.py
RAG_SNAPSHOT=corpus_v2 .venv-research/bin/python research/scripts/run_notebooks.py
```

노트북 실행은 `research/figures/`와 일부 요약 CSV를 덮어씁니다. 커밋된 상태로 되돌리려면 `git checkout -- research/`.
