# 원본 문서 (raw)

원본 PDF는 이 저장소에 포함하지 않습니다.

* 관리자가 업로드한 대학·정부 자료이며 재배포 권한을 확인하지 못했습니다. 이 프로젝트는 처음부터 원본을 공개
  저장소에 올리지 않는다는 원칙을 지켜 왔습니다(`research/data/raw_private/`, git 무시 대상).
* 재현에 필요한 것은 PDF에서 추출한 텍스트이며, 이는 `../processed/`에 있습니다. 백엔드의 수집 파이프라인
  (`backend/app/services/ingestion/`)이 PDF → 텍스트 → 청크 과정을 수행하고, 같은 텍스트에서 같은 청크가 나옵니다.
* 원본 7개 파일의 제목, 쪽수, 크기, SHA-256(앞 16자리)은 `../metadata/original_pdfs.json`에 있어, 원본을 구한 경우
  같은 파일인지 확인할 수 있습니다.

## 원본을 구하는 방법

관리자가 업로드할 때 기록한 발행 기관(`../metadata/document_inventory.csv`의 `organization`)은 다음과 같습니다.

| 문서 | 발행 기관 (기록값) |
|---|---|
| 한국 유학생 생활 가이드북, Guide for International Student in Korea, 외국인학생취업관련 정보 | NIIED (국립국제교육원, Study in Korea: https://www.studyinkorea.go.kr) |
| 모집요강, 수강신청 안내, 수강신청 주의사항 | 순천향대학교 국제교육교류처 (https://home.sch.ac.kr) |

PDF의 정확한 다운로드 주소는 업로드 당시 기록되지 않았습니다. 발행 기관에서 같은 제목의 자료를 받은 뒤
`original_pdfs.json`의 SHA-256과 비교하면 같은 판인지 확인할 수 있습니다. 웹페이지 출처 문서의 URL은
`../metadata/document_inventory.csv`의 `source_url` 열에 있습니다.
