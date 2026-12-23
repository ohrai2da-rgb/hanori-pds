# Paw Garden — Plan-Do-See 다이어리 (과제 6 → 과제 7 로그인 적용)

> **과제 7 (2026-12-23):** 가입·로그인·로그아웃을 붙여 **로그인한 본인만 자기 기록을 봅니다.** 첫 화면은 로그인 화면입니다.
> 인증 구현 설명서: [`AUTH.md`](AUTH.md) · 차단 시험 기록: [`docs/evidence/block-test-2026-12-23.txt`](docs/evidence/block-test-2026-12-23.txt) · 과제 6 최종 commit: `116a84c`

> **지금 운영 중인 화면은 「6-A」 디자인입니다.** (2026-12-14, `design-6a` 가지를 `main`에 합침)
> ChatGPT와 확정한 Paw Garden 하늘색 미니홈피 디자인에 Plan-Do-See 서버 기능을 연결했습니다. 예전 「오늘도 하노리」 화면은 Git 기록(커밋 08b0d5f까지)에만 남아 있습니다.
> - 기록(계획·고친 이력·할 일·실행·완료·돌아보기·한마디·반려동물 정보·매일 반복 할 일)은 서버 DB(Supabase)에 저장됩니다.
> - 미니공원 캐릭터 배치·프로필 사진·사진첩은 서버에 저장할 표가 없어 그 브라우저에만 저장됩니다.


반려견 하늘이와 함께하는 일상을 **계획(PLAN) → 실제로 한 일(DO) → 돌아보기(SEE)** 로 잇는 다이어리입니다.

- 결과물: https://hanori-pds.vercel.app
- 저장 위치: 서버 데이터베이스 (Supabase PostgreSQL, 표 이름 `pds_*`)
- DB 구조와 날짜 규칙: [`contracts/pds-schema-v3.json`](contracts/pds-schema-v3.json) (과제 6 때 것: `pds-schema-v2.json`)
- DB 만든 SQL: [`supabase/migrations/`](supabase/migrations/)

## 공개 안내

과제 7부터 로그인한 본인만 자기 기록을 볼 수 있습니다. (과제 6 때는 로그인이 없어 링크를 아는 사람은 누구나 볼 수 있었습니다.)

## 파일

| 파일 | 내용 |
| --- | --- |
| `index.html` | 화면 전체 (HTML·CSS·JS 한 파일). Supabase REST API로 읽고 씀 |
| `garden.jpg` | 디자인 시안 그림 (강아지 그림을 잘라 씀) |
| `contracts/pds-schema-v3.json` | 표·항목·관계·날짜 규칙·집계 규칙·인증 규칙 (v2는 과제 6 때 것) |
| `AUTH.md` | 과제 7 인증 구현 설명서 ①~⑥ |
| `check.html` | 시험용 계정 A·B로 접근 차단을 실제로 시험하는 페이지 (비밀번호는 실행할 때 입력) |
| `docs/evidence/` | 차단 시험 원본 기록 (토큰·비밀번호 가림) |
| `supabase/migrations/*.sql` | 실제 DB에 적용한 SQL |

## 보안 메모

- 화면 코드에 들어 있는 키는 Supabase **공개용 키(publishable key)** 뿐입니다. 관리자용 비밀키(service_role)는 어디에도 쓰지 않습니다.
- 사용자가 적은 글자는 모두 `textContent`로만 화면에 넣어서, `<script>` 같은 글자를 저장해도 실행되지 않고 글자 그대로 보입니다.
- 로그인하지 않으면 표·함수에 접근할 수 없습니다(401). 로그인해도 RLS로 내 `user_id` 행만 읽고 넣을 수 있고, 고치기·지우기·완료는 소유자 확인 함수로만 합니다(남의 것은 404). 할 일은 '지움 표시(deleted_at)'만 합니다.
