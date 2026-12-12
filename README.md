# SCH International Student Hub

[English](README.en.md) · **한국어**

**순천향대학교(SCH) 외국인 유학생이 검증된 정보를 자기 언어로 찾을 수 있는 한 곳입니다. 모든 답변에는 근거가 된 공식 출처
링크가 함께 표시됩니다.**

**사이트:** [sch-international-students-hub.onrender.com](https://sch-international-students-hub.onrender.com) ·
**AI 지원 오피스:** [/ai-office](https://sch-international-students-hub.onrender.com/ai-office)

> [!NOTE]
> 이 프로젝트는 학생이 만든 비공식 프로젝트이며, 순천향대학교가 운영하는 서비스가 아닙니다. **사람의 승인 없이는 어떤 내용도
> 학생에게 공개되지 않습니다.** 문서, 공지사항, 기계 번역, 자동 출처 점검으로 찾은 내용은 모두 관리자나 검토자가 승인할
> 때까지 검토 대기열에서 기다립니다.
>
> 사이트는 Render 무료 플랜에서 운영됩니다. 15분 동안 방문자가 없으면 절전 상태가 되고, 다음 첫 방문 때 약 1분 동안
> "깨어나는 중" 화면이 표시됩니다.

![영어로 표시된 허브 홈 화면: 검색창과 11개 지식 카테고리](docs/readme/hub-home.webp)

## 만든 이유

외국인 유학생에게 중요한 정보는 학교 게시판, 정부 웹사이트, 단체 채팅방에 흩어져 있고, 대부분 한국어로만 작성되어
있습니다. SCH 글로벌 서포터즈는 기숙사 일정, 비자 연장, 시험 규정 같은 같은 질문에 몇 번이고 답해야 하고, 그 답변은
채팅 기록 속에 묻혀 버립니다.

허브는 공식 자료를 한 번 모으고, 사람이 확인한 뒤, 한국어·영어·인도네시아어·베트남어·중국어 다섯 가지 언어로 검색하고
질문할 수 있게 합니다.

## 주요 기능

### 1. 출처가 있는, 자기 언어로 된 답변

학생은 다섯 가지 언어 중 어느 언어로든 AI 어시스턴트에게 질문할 수 있습니다. 답변은 승인된 문서와 공지사항만으로
만들어지고, 사용한 출처가 함께 표시되므로 학생이 한국어 원문 공지를 직접 확인할 수 있습니다.

![기숙사 퇴사 기간에 대한 영어 질문에 답하는 어시스턴트. 한국어 출처 두 개가 표시됨](docs/readme/chat-answer.webp)

<sub>2026년 11월 29일 실제 사이트에서 받은 답변입니다(11초). 질문은 영어로 했고, 두 출처 모두 한국어 원문입니다.
로그인하지 않은 방문자의 대화는 저장되지 않습니다.</sub>

### 2. 승인된 내용만 있는 지식 센터

모든 문서에는 출처의 성격(대학 공식 출처, 정부 출처, 승인된 교직원 안내), 카테고리, 마지막 확인 날짜가 표시됩니다.
검토 중이거나 비공개인 자료는 절대 표시되지 않습니다.

![카테고리 목록, 검색 필터, 출처 배지가 있는 지식 센터](docs/readme/knowledge-center.webp)

### 3. 검토된 번역이 있는 공지사항

관리자가 한국어 공지사항을 게시하면, 허브는 학교 GPU 컴퓨터에서 영어와 인도네시아어 번역 초안을 만들 수 있습니다.
검토자가 초안을 원문과 비교해 승인한 뒤에야 학생 화면에 **검증된 번역** 배지와 한국어 원문 링크와 함께 표시됩니다.

![검증된 번역 배지와 한국어 원제목이 함께 표시된 영어 공지사항](docs/readme/announcement-translated.webp)

### 4. AI 지원 오피스

14개의 창구가 있는 친근한 오피스입니다. 각 창구는 한 가지 일만 맡고, 각자 정해진 한계가 있습니다.

| 분야 | 창구 | 하는 일 |
|---|---|---|
| 글로벌 서포터즈 | Minji(한국어), Alex(영어), Sari(인도네시아어), Minh(베트남어), Mei(중국어) | 승인된 지식으로 각자의 언어로 답변 |
| | Sumin | 개인적인 사례를 사람 서포터에게 연결 |
| 비자·출입국 | Yuna | 승인된 안내서를 인용해 절차를 단계별로 안내. 자격 여부는 절대 판단하지 않음 |
| 학사·TOPIK | Joon, Seo | 학사 규정과 한국어능력시험 |
| 장학금·진로·행사 | Leo, Daniel, Mia | 각종 기회, 인턴십, 교내 행사 |
| 공지사항 | Robo | 공지사항 요약과 오피스 안내 |
| AI 지원 센터 | Hana | 안내 데스크: 알맞은 창구로 연결 |

<table>
<tr>
<td width="50%"><img src="docs/readme/ai-office.webp" alt="모든 창구와 캐릭터가 있는 AI 지원 오피스 전경"></td>
<td width="50%"><img src="docs/readme/ai-office-visa-desk.webp" alt="체크리스트와 '결정은 출입국 기관이 합니다' 안내가 있는 Yuna의 비자 창구 패널"></td>
</tr>
<tr>
<td><sub>오피스 전경. 캐릭터를 클릭하면 해당 창구가 열립니다.</sub></td>
<td><sub>Yuna의 창구: 출처 링크가 달린 체크리스트. "결정은 출입국 기관이 하며, Yuna는 자격 여부를 판단하지 않습니다."</sub></td>
</tr>
</table>

<details>
<summary>사람·창구 메뉴</summary>

![분야별로 모든 창구를 보여 주는 사람·창구 메뉴](docs/readme/ai-office-people.webp)

</details>

### 5. 관리자·검토자용 도구

관리자 영역(`/admin`, 로그인 필요)에서는 지식 출처, 문서 검토, 공지사항, 번역, AI 오피스, GPU 워커, 사용자와 역할을
관리합니다.

<table>
<tr>
<td width="50%"><img src="docs/final-release/screenshots/translation/autotr-4-draft-for-review.png" alt="번역 검토: 한국어 원문과 인도네시아어 기계 번역 초안을 나란히 표시"></td>
<td width="50%"><img src="docs/final-release/screenshots/translation/autotr-6-student-indonesian.png" alt="학생에게 보이는 승인된 인도네시아어 번역"></td>
</tr>
<tr>
<td><sub><b>번역 검토.</b> 한국어 원문 옆에 TranslateGemma 12B 초안이 표시됩니다. 초안은 승인 전까지 비공개입니다.</sub></td>
<td><sub><b>승인 후.</b> 인도네시아어로 된 학생 화면.</sub></td>
</tr>
<tr>
<td colspan="2"><img src="docs/final-release/screenshots/monitoring/monitoring-4-after-run.png" alt="AI 오피스 운영: 서버 스위치, 긴급 정지, 창구별 결과가 있는 모니터링 탭"></td>
</tr>
<tr>
<td colspan="2"><sub><b>매일 출처 모니터링.</b> 각 창구가 무엇을 확인했고, 무엇을 찾았고, 무엇이 검토를 기다리는지 보여 줍니다.
서버 스위치와 긴급 정지 버튼이 있습니다.</sub></td>
</tr>
</table>

<sub>관리자 화면 스크린숏 세 장은 로컬 테스트 환경에서 찍었습니다(가상의 공지, 모의 웹사이트, 학교 GPU에서 실행한 실제
TranslateGemma 12B 모델). 나머지 스크린숏은 실제 사이트에서 찍었습니다.</sub>

## 작동 방식

### 아키텍처

```mermaid
flowchart LR
    student(["학생"]) --> web
    staff(["관리자 / 검토자"]) --> web
    web["Next.js 웹 앱<br/>(Render)"] -->|REST /api/v1| api["FastAPI API<br/>(Render, 512 MB)"]
    api --> db[("Supabase Postgres<br/>pgvector · 행 수준 보안")]
    api -->|답변 생성에만 사용| gemini["Gemini API"]
    worker["GPU 워커<br/>학교 RTX 4070<br/>TranslateGemma 12B (Ollama)"] -->|바깥쪽으로만 요청| api
    gha["GitHub Actions<br/>매일 예약 작업"] -->|내부 엔드포인트| api
    api -->|허용 목록, robots.txt 준수| sites["공식 웹사이트<br/>SCH · 한국 정부"]
```

* **승인된 내용만 사용합니다.** 학생과 어시스턴트는 승인된 최신 버전만 보여 주는 데이터베이스 뷰에서만 읽습니다.
  나머지는 모두 행 수준 보안(RLS)으로 보호됩니다.
* **GPU 컴퓨터는 인터넷에 노출되지 않습니다.** 학교 PC의 워커가 API에 작업을 가지러 갈 뿐, 외부에서 워커로 접속하는
  경로는 없습니다.
* **브라우저는 서버 비밀 키를 받지 않습니다.** 웹 앱에는 공개용 Supabase 키만 들어 있습니다.

### 질문에 답하는 방식 (RAG)

```mermaid
flowchart LR
    subgraph find["1 · 근거 찾기"]
        direction TB
        q["5개 언어 중 하나로 된 질문"] --> rw["Gemini Flash-Lite로 다시 쓰기:<br/>독립된 질문 +<br/>영어·한국어 검색어"]
        rw --> ret["검색어마다 하이브리드 검색:<br/>e5 벡터 + 전문 검색 + 용어집 연결"]
        ret --> fuse["가중 결합<br/>벡터 1.0 · 키워드 0.35 · 용어집 0.75"]
    end
    subgraph write["2 · 답변 작성과 검증"]
        direction TB
        ev["근거 구절 선택"] --> gen["Gemini가 답변 작성.<br/>출처는 신뢰할 수 없는 텍스트로 표시"]
        gen --> val["모든 인용, 링크, 숫자가<br/>근거 안에 있어야 함"]
        val --> ans["답변 + 출처 링크"]
    end
    find --> write
```

모델 키가 설정되어 있지 않으면 어시스턴트는 작성된 답변 대신 찾은 승인 구절을 보여 줍니다. 하루 요청 한도(방문자별,
사용자별, 사이트 전체)와 긴급 정지로 Gemini 비용을 관리합니다.

### 공지사항이 번역되는 방식

```mermaid
sequenceDiagram
    participant A as 관리자
    participant API as 허브 API
    participant W as GPU 워커 (학교 PC)
    participant R as 검토자
    participant S as 학생
    A->>API: 한국어 공지사항 게시
    API->>API: 영어·인도네시아어 번역 작업을 대기열에 추가
    W->>API: 작업 요청 (바깥쪽으로)
    API-->>W: 작업
    W->>W: TranslateGemma 12B로 초안 작성.<br/>날짜, 시간, 금액, 링크, 이름 확인
    W->>API: 비공개 초안 + 확인 결과
    R->>API: 원문과 비교, 수정, 승인
    S->>API: 공지사항 읽기
    API-->>S: 승인된 번역 + 한국어 원문 링크
```

모델은 프롬프트만으로 사용합니다(파인튜닝 없음). 소유자가 직접 켜지 않는 한(`TRANSLATION_FALLBACK_TO_GEMINI`) 번역이
유료 모델로 넘어가는 일은 없습니다.

### AI 오피스가 공식 웹사이트를 따라가는 방식

```mermaid
flowchart LR
    cron["GitHub Actions,<br/>하루 한 번 (한국 시간)"] --> due{"창구 점검 시간?<br/>긴급 정지<br/>꺼짐?"}
    due -->|예| check["창구에 등록된<br/>공식 웹사이트<br/>확인"]
    check --> queue["새로 생기거나 바뀐 항목은<br/>검토 대기열로"]
    queue -->|관리자 승인| pub["학생에게<br/>공개"]
    queue -->|관리자 거절| drop["폐기"]
```

7개 창구(Robo, Leo, Daniel, Mia, Yuna, Joon, Seo)는 한국 시간 05:00~08:00 사이에 매일 점검 시간이 있습니다. 한 번
성공적으로 확인한 출처는 두 창구가 함께 보고 있더라도 20시간 동안 다시 가져오지 않습니다. 접근을 거부하거나 계속 실패하는
사이트는 점검 간격을 늘립니다. **모니터링은 절대 스스로 아무것도 공개하지 않습니다.** 소유자 안내서:
[docs/owner/MONITORING.md](docs/owner/MONITORING.md).

## 지금까지의 결과

| 항목 | 결과 | 이 결과가 보여 주지 *않는* 것 |
|---|---|---|
| 올바른 문서 찾기. 튜닝에 한 번도 쓰지 않은 5개 언어 질문 100개 | 상위 10개 안에 올바른 문서: **94 %**. 1위: **63 %**. MRR@10 0.736. 하이브리드 순위가 벡터만 쓴 검색보다 MRR이 +0.104 높음(p = 0.0004) | 질문과 정답 표시는 AI 어시스턴트가 초안을 만들었고 아직 사람이 검토하지 않았습니다. "정확도" 수치가 아닙니다 |
| 공지사항 번역. TranslateGemma 12B, 한국어 → 영어 / 인도네시아어, 실제 SCH 공지 | 개발용 초안 52개 중 50개, 평가용 초안 20개 중 20개에서 확인 가능한 사실 오류(날짜, 시간, 금액, 링크, 이름, 용어집 용어)가 없었음 | 자연스러움과 의미는 아직 원어민이 평가하지 않았습니다 |
| 채팅 답변 1회 비용 | 약 US$0.003~0.006. 측정한 토큰 수 × Google 정가로 추정한 값 | 실제 청구 금액이 아닙니다 |
| Gemini 답변 품질 | 아직 측정하지 않음(한도를 정한 평가 실행을 준비해 둠) | |

자세한 내용: [RAG 결과](docs/research/RAG-RESULTS.md), [번역 평가](docs/research/TRANSLATION-EVALUATION.md),
[비용](docs/research/COST-EVALUATION.md), [RAG v2 연구](docs/research/rag-v2/FINAL-REPORT.md). (문서는 영어로 작성되어 있습니다.)

## 현황 (2026년 11월 29일 기준)

| 구성 요소 | 상태 |
|---|---|
| 학생 사이트, 5개 언어 인터페이스 | ✅ 운영 중 |
| 출처가 있는 AI 어시스턴트 (Gemini) | ✅ 운영 중, 하루 한도 적용 |
| AI 지원 오피스, 14개 창구 | ✅ 운영 중 |
| 사람 검토를 거치는 공지사항 번역 (한국어 → 영어 / 인도네시아어) | ✅ 운영 중. 초안은 학교 GPU 워커가 켜져 있을 때만 만들어집니다 |
| 매일 출처 모니터링 | ⚙️ 배포됨. 점검이 결과를 찾으려면 창구별로 공식 웹사이트를 먼저 등록해야 합니다 |
| 학생 지원 연락처 | ⏳ 대학이 연락처를 확인해 줄 때까지 임시 값 |
| 청커 v2, 근거 게이트, 신경망 재순위 | ⏸️ 만들었거나 연구했지만 켜지 않음 |

알려진 한계와 각각의 근거, 제안된 해결책: [docs/final-release/CURRENT-LIMITATIONS.md](docs/final-release/CURRENT-LIMITATIONS.md).
가장 눈에 띄는 것은 다음과 같습니다.

* 짧은 공지에 대해 다른 언어로 질문하면 찾아지는 비율이 낮습니다.
* 긴 문서 속에 묻힌 비자 규정을 놓칠 수 있습니다.
* 시간을 "09.30"처럼 쓰는 인도네시아어 답변에서 날짜 줄이 빠질 수 있습니다(해결책은 준비되었지만 아직 배포하지 않음).

## 기술 스택

| 계층 | 기술 |
|---|---|
| 웹 | Next.js 16 (App Router), React 19, TypeScript, Tailwind CSS 4, next-intl |
| API | FastAPI, Python 3.11, Pydantic |
| 데이터베이스 | Supabase Postgres, pgvector, 전문 검색, 행 수준 보안, SQL 마이그레이션 20개 |
| 검색 | multilingual-e5-small 임베딩(서버에서 int8 ONNX), 가중 하이브리드 순위, 용어집 연결 |
| 답변 | Gemini 3.1 Flash-Lite (대체 모델: Gemini 3.5 Flash-Lite), 2026년 12월 12일 설정 기준 |
| 번역 | 학교 RTX 4070에서 Ollama로 실행하는 TranslateGemma 12B, 바깥쪽으로만 요청하는 워커 |
| 호스팅·자동화 | Render(웹 + API), GitHub Actions(배포 훅, 매일 동기화, 매일 모니터링) |

## 저장소 구조

```
apps/web/            Next.js 사이트: 학생 화면, AI 오피스, 관리자 영역 (src/messages: ko, en, id, vi, zh-CN)
backend/app/         FastAPI: api/, services/ (assistant, retrieval, ingestion, agents, translation, embeddings), gpu_worker/
backend/tests/       단위 테스트와 통합 테스트
supabase/            migrations/ (0001–0020), rollback/ (0013–0020 되돌리기 스크립트), seed.sql, tests/ (SQL 동작 테스트)
scripts/             로컬 스택, 평가·벤치마크, GPU 워커 스크립트, 전체 흐름 테스트
.github/workflows/   render-deploy.yml, scheduled-sync.yml, agent-monitoring.yml
docs/                설치, 아키텍처, 소유자 안내서, 연구 보고서, 최종 릴리스 노트, 발표 자료
render.yaml          Render 블루프린트 (웹 + API)
```

## 로컬에서 실행하기

필요한 것: Node.js 20 이상, Python 3.11 이상, Supabase 프로젝트(무료 플랜으로 충분). Supabase가 없어도 사이트는
시작되며, 가짜 데이터 대신 "설정되지 않음" 화면을 명확히 보여 줍니다.

```bash
# API
cd backend
python3.11 -m venv .venv && source .venv/bin/activate
pip install -r requirements-dev.txt
cp ../.env.example ../.env        # Supabase 값을 채웁니다. 작성된 답변을 쓰려면 LLM_PROVIDER=gemini + LLM_API_KEY
uvicorn app.main:app --reload --port 8000        # http://localhost:8000/docs

# 웹 (두 번째 터미널)
cd apps/web
npm install
cp ../../.env.example .env.local  # NEXT_PUBLIC_* 줄만 남깁니다
npm run dev                                      # http://localhost:3000
```

`supabase/migrations/`의 파일을 파일 이름 순서대로 적용합니다. 마이그레이션 0016–0020은 선택 기능(GPU 워커, 에이전트
운영, AI 예산, 주간 탐색, 매일 모니터링)을 추가하며, 되돌리기 스크립트는 `supabase/rollback/`에 있습니다. 그다음
[docs/setup.md](docs/setup.md)의 설명대로 첫 `super_admin` 계정을 만듭니다.

Supabase 서비스 역할 키나 모델 키를 `NEXT_PUBLIC_*` 변수에 절대 넣지 마세요.

## 테스트

```bash
cd backend  && pytest && ruff check .
cd apps/web && npm run typecheck && npm run lint && npm test && npm run build
PSQL="psql -h localhost -U postgres" ./scripts/run_sql_tests.sh scratch_db   # SQL + 행 수준 보안 테스트. scratch_db를 지우고 다시 만들며, 실제 데이터베이스는 건드리지 않습니다
```

현재 `main` 코드로 마지막으로 전체 테스트를 실행한 결과(2026년 11월 28일): 백엔드 테스트 **1,139**개 통과(68개 건너뜀:
데이터베이스가 필요함), 웹 테스트 **274**개, PostgreSQL 통합 테스트 **118**개, 모니터링 브라우저 시나리오(30/30).
단위 테스트와 통합 테스트는 모의 모델을 쓰므로 Gemini 토큰을 쓰지 않습니다. 전체 보고서:
[docs/final-release/TEST-REPORT.md](docs/final-release/TEST-REPORT.md).

## 문서

문서는 영어로 작성되어 있습니다.

| 주제 | 위치 |
|---|---|
| 여기서 시작 (전체 문서 목차) | [docs/INDEX.md](docs/INDEX.md) |
| 로컬 설치, 아키텍처, API | [docs/setup.md](docs/setup.md), [docs/architecture.md](docs/architecture.md), [docs/api-contract.md](docs/api-contract.md) |
| 어시스턴트 작동 방식 | [docs/assistant.md](docs/assistant.md), [docs/research/RAG-METHODOLOGY.md](docs/research/RAG-METHODOLOGY.md) |
| 소유자 안내서: Render, Supabase, GitHub, 환경 변수 | [docs/owner/](docs/owner/) |
| GPU 워커와 공지사항 번역 | [docs/owner/GPU-ACTIVATION.md](docs/owner/GPU-ACTIVATION.md), [docs/final-release/ANNOUNCEMENT-TRANSLATION.md](docs/final-release/ANNOUNCEMENT-TRANSLATION.md) |
| 매일 출처 모니터링 | [docs/owner/MONITORING.md](docs/owner/MONITORING.md) |
| AI 오피스 설계 | [docs/ai-office/](docs/ai-office/README.md) |
| 시스템 기능, 한계, 릴리스 노트 | [docs/final-release/](docs/final-release/) |
| 연구와 평가 | [docs/research/](docs/research/) |
