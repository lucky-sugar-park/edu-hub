# EduHub 요구사항

## 개요
임직원이 사내 교육과정을 조회·신청하고, 정원이 차면 대기자로 등록되는 시스템.
- 사용자: 임직원(수강생), 교육 담당자(관리자)

## 기술 스택
- 백엔드: Java 21, Spring Boot 3, Spring Data JPA, Flyway, springdoc-openapi, MariaDB
- 프론트엔드: React 18 + TypeScript, Module Federation(shell, course-mfe, enrollment-mfe), MUI, Axios
- 빌드: Gradle(Kotlin DSL), npm workspaces

## 기능 요구사항 (무엇을 하는가)

| ID | 요구사항 | 사용자 | 우선순위 | 주차 |
|---|---|---|---|---|
| FR-01 | 교육과정 목록을 조회하고 제목·분류로 검색한다 (페이지 단위) | 임직원 | 필수 | 2 |
| FR-02 | 과정 상세와 회차(일정, 장소, 정원, 남은 자리)를 조회한다 | 임직원 | 필수 | 2 |
| FR-03 | 관리자는 과정과 회차를 등록·수정·종료한다 | 관리자 | 필수 | 2 |
| FR-04 | 회차에 수강 신청한다. 같은 회차에 중복 신청할 수 없다 | 임직원 | 필수 | 3 |
| FR-05 | 정원이 차면 대기자로 등록되고 대기 순번을 알려 준다 | 임직원 | 필수 | 3 |
| FR-06 | 신청을 취소하면 대기 1순위가 자동으로 신청 확정된다 | 임직원 | 필수 | 3 |
| FR-07 | 내 신청 내역(확정, 대기, 취소, 수료)을 조회한다 | 임직원 | 필수 | 4 |
| FR-08 | 관리자는 회차별 신청자·대기자 명단을 보고 수료 처리한다 | 관리자 | 보통 | 4 |
| FR-09 | 신청 확정·대기 승급 시 알림을 남긴다 (처음에는 로그·DB 기록) | 임직원 | 선택 | 5 |



## 비기능 요구사항 (얼마나 잘, 어떤 제약 아래서)
| ID | 분류 | 요구사항 | 확인 방법 |
|---|---|---|---|
| NFR-01 | \*\*정합성\*\* | 동시에 100명이 마지막 1자리에 신청해도 정원을 넘지 않는다 | 동시성 테스트 |
| NFR-02 | \*\*성능\*\* | 과정 목록 API는 데이터 1만 건에서 응답 300ms 이내, N+1 쿼리 없음 | 쿼리 로그, 성능 테스트 |
| NFR-03 | \*\*보안\*\* | 로그인한 사용자만 신청 가능, 본인 신청만 취소 가능, 비밀 정보는 저장소에 두지 않음 | 테스트, 비밀 검사 |
| NFR-04 | \*\*API 계약\*\* | 모든 API는 OpenAPI 문서가 있고, 프론트 클라이언트는 스펙에서 생성한다 | Swagger UI, 생성 스크립트 |
| NFR-05 | \*\*품질\*\* | 서비스 계층 테스트 커버리지 70% 이상, CI에서 빌드·테스트·포맷 검사 | CI 결과 |
| NFR-06 | \*\*운영성\*\* | 개발·테스트·운영 설정 분리, 사람이 직접 실행할 수 있는 빌드·배포·롤백 절차 문서 | 런북, 핫픽스 훈련 |
| NFR-07 | \*\*유지보수성\*\* | 도메인별 패키지(course, enrollment), 계층 규칙 준수, 화면은 MFE로 분리 | 리뷰, 아키텍처 테스트 |
| NFR-08 | \*\*이해도\*\* | 팀원 누구나 AI 없이 구조와 핵심 파일의 역할을 설명할 수 있다 | 발표 시 확인 |

## 결정 사항
| ID | 주제 | 결정 | 관련 요구사항 |
|---|---|---|---|
| D-01 | 대기자 취소 | 승급 없이 뒤 순번만 당겨진다 | FR-06 |
| D-02 | 정원 증가 | 늘어난 자리만큼 대기자가 순번대로 자동 승급한다 | FR-03, FR-06 |
| D-03 | 정원 감소 | 초과 인원은 가장 늦게 확정된 사람부터 대기로 바뀐다. 이들은 기존 대기자보다 앞 순번이며, 먼저 확정된 사람이 앞선다 | FR-03, FR-05 |
| D-04 | 회차 종료 | 회차 종료는 교육 완료를 뜻한다 | FR-03 |
| D-05 | 재신청 | 취소 후 같은 회차에 다시 신청할 수 있다. 자리가 있으면 바로 확정하고, 없으면 대기 맨 뒤로 간다 | FR-04, FR-05 |
| D-06 | 다른 회차 신청 | 같은 과정의 다른 회차에 동시에 신청할 수 있다 | FR-04 |
| D-07 | 취소·승급 기한 | 취소와 자동 승급은 교육 시작 전까지만 가능하다 | FR-06 |
| D-08 | 시작 후 변경 | 교육 시작 후에는 신규 신청과 정원 변경을 막는다 | FR-03, FR-04 |
| D-09 | 시작 후 대기자 | 교육 시작 후 남은 대기자는 대기 상태로 두고 승급 대상에서 제외한다 | FR-05, FR-07 |
| D-10 | 수료 처리 | 수료 처리는 회차 종료 후에만 가능하다. 수료하지 못한 확정자는 확정 상태로 두며, 별도의 미수료 상태는 두지 않는다 | FR-07, FR-08 |
| D-11 | 인증 방식 | Spring Security와 JWT 검증 구조로 시작하고, 개발 환경에서만 쓰는 로그인을 둔다. 사내 SSO는 나중에 연동한다 | NFR-03 |
| D-12 | 성능 측정 기준 | 로컬 MariaDB, 데이터 1만 건에서 p95 300ms 이내를 기준으로 한다 | NFR-02 |
| D-13 | CI·배포 환경 | CI는 GitHub Actions를 쓴다. 배포 대상은 확인이 필요하며, 정해질 때까지 Docker 이미지 빌드까지를 기준으로 한다 | NFR-05, NFR-06 |
| D-14 | DB와 실행 환경 | Docker를 쓰지 않고 Windows에서 실행하며, DB는 로컬 MariaDB를 쓴다 | NFR-01, NFR-02, NFR-06 |
| D-15 | 과정 종료 | 과정 종료는 모집 종료를 뜻한다. 종료된 과정은 수정하거나 회차를 추가할 수 없다. 등록된 회차는 그대로 두고 교육이 끝난 뒤 회차별로 종료한다. 종료된 과정의 회차에는 신규 신청을 받지 않는다 | FR-03, FR-04 |
| D-16 | 회차 종료 시점 | 회차는 교육 시작 후에만 종료할 수 있다(D-04). 열리지 않을 회차를 취소하는 기능은 나중에 정한다 | FR-03 |
| D-17 | 시작 후 회차 수정 | 교육 시작 후에는 정원과 시작 시각을 바꿀 수 없고 장소만 바꿀 수 있다. 시작 전에도 시작 시각을 현재보다 앞으로 바꿀 수 없다. 정원 변경에 따른 D-02, D-03 처리는 수강 신청(3주차)에서 구현한다 | FR-03 |
| D-18 | 관리자 API와 화면 경로 | 관리자 API는 `/api/v1/admin` 아래에 두고 인증(D-11)을 붙일 때 관리자 권한을 건다. 화면 경로는 react-router로 `/`(목록), `/admin`(관리), `/courses/:id`(상세)로 나눈다 | FR-02, FR-03, NFR-03 |
| D-19 | 중복 신청 방지 | MariaDB에는 부분 인덱스가 없으므로, 활성 신청(`CONFIRMED`, `WAITING`)일 때만 회차 id를 갖는 생성 컬럼 `active_session_id`와 사번에 유일 제약을 건다. 취소 등 비활성 신청은 제약에서 빠져 재신청(D-05)이 가능하다 | FR-04, D-05 |
| D-20 | 신청 동시성 | 신청 트랜잭션은 첫 쿼리로 회차 행에 비관적 쓰기 락을 잡고(과정 행은 잠그지 않음), 격리 수준은 `READ_COMMITTED`로 둔다. 락 대기는 3초이며 넘으면 503 `LOCK_TIMEOUT`을 돌려준다 | FR-04, NFR-01 |
| D-21 | 정원 초과와 신청자 식별 | 확정 수가 정원보다 적고 **대기자가 없을 때만** `CONFIRMED`로 저장한다. 그 밖에는 FR-04에서도 `WAITING`으로 저장해, 새 신청자가 기존 대기자를 앞지르지 않게 한다(정원 증가 후 승급 D-02가 들어오기 전에도). 대기 순번은 FR-05에서 부여한다. 인증(NFR-03) 전까지 신청자 사번은 요청 헤더 `X-Employee-Id`(문자열, 최대 20자)로 받는다 (사번·관리자 판단의 임시 방식은 D-30으로 대체) | FR-04, FR-05, NFR-03 |
| D-22 | 남은 자리 | 남은 자리는 `정원 - 확정 수`(0 미만이면 0)다. 회차 목록의 확정 수는 한 번의 집계 쿼리로 구한다. `course`가 `enrollment`에 의존하지 않도록 `course`에 확정 수 조회 인터페이스를 두고 `enrollment`가 구현한다 | FR-02, FR-04, NFR-02, NFR-07 |
| D-23 | 대기 순서 표현 | 대기자에게 정렬 키 `waiting_key`를 저장하고(작을수록 앞, 회차 안에서 유일), 대기 순번은 조회할 때 "키가 더 작은 대기자 수 + 1"로 계산한다. 새 대기자는 최댓값 + 1, 강등자는 최솟값보다 작은 키를 받는다. 대기에서 벗어나면 키를 지우므로 취소(D-01) 때 다른 행을 고치지 않는다. 내 순번은 `GET /api/v1/sessions/{sessionId}/enrollments/me`로 다시 볼 수 있고, 교육 시작 후에도 보여 준다 | FR-05, D-01, D-03, D-05, D-09 |
| D-24 | 정원 감소 강등과 정원 변경 락 | 관리자 회차 수정과 회차 종료도 회차 행 비관적 락을 첫 쿼리로 잡고 `READ_COMMITTED`로 실행한다(회차 행을 바꾸는 쓰기는 모두 같은 락, 3초 초과 시 503 `LOCK_TIMEOUT`). 정원이 확정 수보다 작아지면 `confirmed_at`이 가장 늦은 사람부터(동률은 id가 큰 쪽) 강등하고, 강등자끼리는 먼저 확정된 사람이 앞이 되도록 키를 준다. `course`는 `SessionCapacityChangeHandler` 인터페이스로 `enrollment`에 알린다. 정원 증가 승급(D-02)은 FR-06에서 같은 인터페이스에 추가한다 | FR-03, FR-05, D-02, D-03, D-20 |
| D-25 | 신청 취소 | 본인 신청 취소는 `POST /api/v1/sessions/{sessionId}/enrollments/me/cancel`로 하고, 행을 지우지 않고 `CANCELLED`와 `cancelled_at`을 남긴다. 확정·대기 모두 교육 시작 전까지만 취소할 수 있다(D-07, 시작 후 409 `SESSION_STARTED`). 과정이 종료(D-15)됐어도 시작 전이면 취소할 수 있다. 활성 신청이 없으면(이미 취소 포함) 404다. 응답에 승급자 정보는 넣지 않는다. 신청자 식별은 D-21의 임시 헤더를 따른다 | FR-06, D-05, D-07, D-15, NFR-03 |
| D-26 | 빈자리 채우기(승급) | 교육 시작 전 회차에서 확정 수가 정원보다 적으면 대기 키 오름차순으로 빈자리만큼 확정한다. 확정자 취소(FR-06)와 정원 증가(D-02)가 이 규칙을 같이 쓰고, 대기자 취소는 빈자리를 만들지 않아 승급이 없다(D-01). 또한 신청·취소·정원 변경은 모두 회차 락을 잡은 직후 빈자리부터 채운다(자기 복구). 그래서 승급 없이 정원만 늘었던 이전 데이터(FR-05 기간)도 다음 요청 때 정리되어, 빈자리가 있는데 대기자가 남는 상태가 오래 남지 않는다. 승급자의 `confirmed_at`은 승급 시각이다. 취소·승급도 회차 행 락을 첫 쿼리로 잡고 `READ_COMMITTED`로 실행한다. 승급 알림은 FR-09에서 붙인다 | FR-06, D-01, D-02, D-07, D-09, D-20, NFR-01 |
| D-27 | 내 신청 목록 | 내 신청 목록은 `GET /api/v1/me/enrollments`(상태 필터 선택, 페이지)로 조회하고 신청 일시 내림차순(같으면 id 내림차순)으로 고정한다. 대기 순번은 D-23의 식을 같은 조회 쿼리 안에서 계산해 목록 조회를 쿼리 1~2개로 끝낸다. 사번은 `common/CurrentEmployee` 리졸버에서 받으며, 인증(D-11) 전에는 D-21의 임시 헤더를 읽는다. 수료(`COMPLETED`)는 FR-08에서 상태에 추가한다 (사번·관리자 판단의 임시 방식은 D-30으로 대체) | FR-07, NFR-02, NFR-03, D-21, D-23 |
| D-28 | 수료 처리 | 수료는 `CONFIRMED → COMPLETED`만 있고 회차가 종료(CLOSED)된 뒤에만 한다(시작 전 409 `SESSION_NOT_STARTED`, 시작 후 미종료 409 `SESSION_NOT_CLOSED`). 관리자가 사번 목록으로 `POST /api/v1/admin/sessions/{sessionId}/completions`를 부르면 회차 행 락을 첫 쿼리로 잡고(`READ_COMMITTED`) 처리하며, 수료할 수 없는 사원은 상태를 바꾸지 않고 사유(`NOT_CONFIRMED`, `ALREADY_COMPLETED`, `CANCELLED`, `NOT_ENROLLED`)로 돌려준다. 수료 시각 `completed_at`을 남기고 수료 취소는 두지 않는다. 남은 자리는 확정과 수료를 모두 자리를 차지한 신청으로 센다. 명단은 `GET /api/v1/admin/sessions/{sessionId}/roster`로 확정·수료와 대기(키 순)를 보여 주고 취소자는 넣지 않는다 | FR-08, D-04, D-09, D-10, D-22, D-23 |
| D-29 | 관리자 권한(임시) | 인증(D-11) 전까지 관리자는 환경 변수 `EDUHUB_ADMIN_EMPLOYEE_IDS`(쉼표 구분, 기본값 없음 = 관리자 없음)의 사번 목록으로 정한다. `@CurrentAdmin` 리졸버가 `X-Employee-Id` 헤더의 사번이 목록에 없으면 403 `FORBIDDEN`을 낸다. FR-08의 새 엔드포인트에만 적용하고 기존 관리자 API는 인증 도입 때 함께 건다. 헤더 위조 위험(W2)은 남는다 (사번·관리자 판단의 임시 방식은 D-30으로 대체) | FR-08, NFR-03, D-11, D-18, D-21, D-27 |
| D-30 | 인증 | Spring Security 리소스 서버가 HS256 JWT를 검증한다. 서명 키는 환경 변수 `EDUHUB_JWT_SECRET`(Base64 32바이트 이상)로만 받고, dev·test에서 비어 있으면 기동 시 무작위 키를 쓰며 그 밖의 프로필에서는 기동을 실패시킨다. dev·test 프로필에만 `POST /api/v1/dev/login`(사번만, 비밀번호 없음)이 토큰(`sub`=사번, `roles`, 8시간)을 발급하고, 관리자 역할은 `EDUHUB_ADMIN_EMPLOYEE_IDS` 목록으로 정한다. 임시 헤더 `X-Employee-Id`와 `@CurrentAdmin`을 없애고, 사번은 토큰에서만 읽으며 `/api/v1/admin/**` 전체에 ADMIN 역할을 요구한다. 401은 `UNAUTHORIZED`, 403은 `FORBIDDEN`이다. 프런트는 토큰을 sessionStorage에 두고 Axios 인터셉터로 붙인다. 사내 SSO는 발급자만 바꿔 연동한다 (dev 로그인·사번 `sub`·`roles`·8시간·관리자 사번 목록은 D-33으로 대체) | NFR-03, D-11, D-18, D-21, D-27, D-29 |
| D-31 | 신청·내 신청·명단 화면 | 화면 경로에 `/login`, `/me/enrollments`(로그인 필요), `/admin/sessions/:sessionId/roster`(관리자)를 더한다. 신청·취소는 과정 상세의 회차 표에서 하고, 내 신청 상태는 `GET /me/enrollments?size=100` 한 번으로 회차에 맞춘다. 명단 화면은 확정자만 골라 수료 처리하고 결과(성공·실패 사유)를 보여 준다. 화면을 위해 내 신청 목록 응답에 `courseId`, 명단 응답에 과정 제목·회차 일시·장소를 더한다 | FR-04~08, D-18, D-27, D-28, D-30 |
| D-32 | 확정·승급 알림 기록 | 신청 즉시 확정(`APPLIED`)과 대기자 승급(`PROMOTED`)마다 `EnrollmentConfirmedEvent`를 발행한다. 발행 지점은 `EnrollmentCommandService.enroll`(확정 저장 시)과 `VacancyFiller`(승급 시) 두 곳이다. `notification/NotificationListener`가 `BEFORE_COMMIT`으로 **같은 트랜잭션 안에서** `notification` 테이블에 1행(type `ENROLLMENT_CONFIRMED`·`WAITING_PROMOTED`, 회차 id만 담은 메시지)을 저장하고 INFO 로그를 남긴다. 롤백된 트랜잭션에서는 실행되지 않는다. 알림 저장이 실패하면 그 트랜잭션도 롤백된다(유실 없음). `AFTER_COMMIT` + `REQUIRES_NEW`는 커밋 뒤 커넥션을 하나 더 요구해 동시 요청에서 커넥션 풀 교착을 일으키므로 쓰지 않는다. 강등·취소·수료 알림과 실제 발송은 하지 않는다 | FR-09, D-20, D-24, D-26 |
| D-33 | 사원 계정과 비밀번호 로그인 | `employee` 테이블(`employee_no` 유일, BCrypt `password_hash`, `role` EMPLOYEE·ADMIN)을 두고, 모든 프로필에서 `POST /api/auth/login {employeeNo, password}`가 토큰을 발급한다. 사번이 없거나 비밀번호가 틀리면 구분 없이 401 `UNAUTHORIZED`다. 토큰은 HS256(`EDUHUB_JWT_SECRET`, 키 처리는 D-30 유지), 60분, `sub`=사원 ID, `employee_no`, `role` 클레임이다. `GET /api/me`는 토큰 클레임으로 현재 사용자를 돌려준다. 컨트롤러는 `CurrentUser.from(Jwt)`로 사용자를 꺼내고, 신청·알림에는 지금처럼 사번을 저장하며 외래 키는 걸지 않는다. 관리자 판단은 `role`이 맡고 `EDUHUB_ADMIN_EMPLOYEE_IDS`와 dev 로그인(`/api/v1/dev/login`)은 없앤다. 과정 쓰기 API는 `/api/v1/admin/**`에 두고, `/api/admin/**`와 GET 외의 `/api/v1/courses/**`도 ADMIN으로 막는다. dev 프로필에서만 개발용 계정 3개(E1001·E1002 사원, A0001 관리자)를 비밀번호 환경 변수 `EDUHUB_DEV_PASSWORD`로 만든다. 프런트 로그인은 이 변경 뒤 프런트 작업 전까지 동작하지 않는다 | NFR-03, D-11, D-18, D-30 |
| D-34 | CI 검증 | `.github/workflows/ci.yml`이 PR과 main push마다 backend 잡(`./gradlew spotlessCheck test jacocoTestCoverageVerification`)과 frontend 잡(`npm ci` → `npm run lint` → `npm test -- --ci` → `npm run build`)을 돌린다. 테스트 DB는 CI에서만 MariaDB 서비스 컨테이너(`eduhub_test`, localhost:3306)로 띄우고, 로컬은 D-14대로 로컬 MariaDB를 쓴다(Testcontainers는 쓰지 않는다). 서비스 계층(이름이 `*Service`인 클래스와 `VacancyFiller`)의 합친 줄 커버리지가 70% 미만이면 실패한다(JaCoCo). 프런트 `lint`는 `prettier --check`이며 생성 코드는 뺀다. 배포·배포용 빌드는 하지 않는다 | NFR-05, D-13, D-14 |
| D-35 | 프로필 분리 | 프로필은 `dev`(로컬 개발, `.env` 읽음), `test`(로컬·CI 테스트), `staging`, `prod` 네 개다. `staging`·`prod`는 DB 접속(`DB_URL`, `DB_USERNAME`, `DB_PASSWORD`)과 `EDUHUB_JWT_SECRET`을 서버 환경 변수로만 받고 기본값을 두지 않으며 `.env`를 읽지 않는다. 무작위 JWT 키를 허용하지 않고, API 문서(Swagger UI와 `/v3/api-docs`)를 끄며, 로그 레벨은 INFO다. `application-prod.yml`은 사람이 PR로만 수정한다. 저장소에는 비밀번호처럼 보이는 문자열을 두지 않는다: 테스트 비밀번호는 실행할 때 만들고, CI DB는 잡마다 사라지는 컨테이너의 빈 root 비밀번호를 쓴다. 프런트 테스트의 가짜 입력값(예: `pw-value`)은 API를 흉내 낸 값이라 예외로 둔다 | NFR-03, NFR-06, D-14, D-33, D-34 |
| D-36 | 스테이징 백엔드 배포 | `.github/workflows/deploy-backend.yml`이 main에 `backend/**`가 바뀌어 병합되면 jar를 한 번 빌드해(ubuntu, `eduhub-<SHA 앞 12자리>.jar`, 결과물 30일) environment `staging`의 승인 뒤 스테이징 PC의 self-hosted 러너(`eduhub-staging`)에서 `scripts/staging/deploy-backend.ps1`로 배포하고 `/api/health`·`/api/v1/courses`로 스모크 테스트한다. 수동 실행은 main에서만 한다. 입력이 없으면 main 최신 커밋을 빌드해 배포하고(보관된 버전이 없는 첫 배포도 이 방법), `rollback`(직전 버전, 한 단계만)이나 `version`(보관된 버전)은 빌드 없이 배포한다. 워크플로의 `shell: powershell` 블록(Windows PowerShell 5.1)은 러너가 만든 BOM 없는 UTF-8 임시 스크립트를 CP949로 읽어 한글이 깨지고 줄이 망가질 수 있으므로 ASCII만 쓴다(한글은 BOM이 있는 `scripts/staging/*.ps1` 안에서만). 배포는 동시에 하나만 하고 중간에 끊지 않는다. 스테이징 PC는 저장소의 `run\`(git 제외) 아래에 러너 `run\action-runner`, 백엔드 `run\staging-backend`(`BACKEND_ROOT`, 러너 폴더 밖), 스테이징 전용 화면 `run\staging-web`(`EDUHUB_WEB_ROOT`)을 둔다. 러너가 실행하는 스크립트는 `scripts/staging/`에만 두고(배포 잡은 이 폴더만 받는다), 개발자가 로컬에서 쓰는 스크립트는 `scripts/local/`(예: `deploy-frontend.ps1`, 대상 `run\web`)에 두어 서로 섞지 않는다. `run\web`은 dev 프로필 백엔드의 화면 폴더라 스테이징이 쓰지 않는다. `<BACKEND_ROOT>`에는 `current.jar`, `releases\`(최근 5개, 실행 중·직전 버전은 남김), `state\deploy-state.json`(current·previous), `state\deploy-history.log`(교체를 시도한 배포마다 시각·방식·버전·이전 버전·결과·실행 계정 한 줄), `config\application.properties`를 두고, 작업 스케줄러 작업 `EduHubBackend`(`scripts/staging/register-backend-task.ps1`, 작업 폴더 `<BACKEND_ROOT>`)가 `java -jar current.jar --spring.profiles.active=staging`을 실행한다. health가 응답하지 않으면 이전 jar와 이전 설정으로 자동 복구하고 배포는 실패로 끝난다. 앱을 멈춘 뒤에도 health 포트(이 PC 주소일 때)를 다른 프로세스가 쓰고 있으면 교체하지 않고 멈춘다. 같은 PC의 다른 앱이 `/api/health`에 200을 주면 배포가 성공한 것처럼 보이기 때문이다(실제로 8080을 다른 프로젝트가 쓰던 일이 있었다). D-35의 "서버 환경 변수"는 스테이징 PC에서 environment 비밀 값(`DB_URL`, `DB_USERNAME`, `DB_PASSWORD`, `EDUHUB_JWT_SECRET`)과 변수 `EDUHUB_WEB_ROOT`를 배포 스크립트가 `config\application.properties`(git 제외, 관리자·러너·작업 계정만 접근)로 써서 주는 것으로 대신한다. 값이 넘어오지 않으면 기존 파일을 그대로 쓰고, 일부만 넘어오면 멈춘다. 롤백은 jar만 되돌린다. 운영 배포와 Docker는 다루지 않는다 | NFR-06, D-13, D-34, D-35 |
| D-37 | 스테이징 화면 배포 | `.github/workflows/deploy-frontend.yml`이 main에 `frontend/**`가 바뀌어 병합되면 `changes` 잡(ubuntu)이 `scripts/staging/changed-frontend-apps.sh`로 push 직전 커밋과 비교해 바뀐 앱을 정하고, `build` 잡(ubuntu, 앱별 matrix)이 `npm ci` → 그 앱의 `npm test` → `npm run build:deploy`로 만든 `dist`를 `frontend-<앱>`(30일)으로 올린다. environment `staging`의 승인 뒤 스테이징 PC의 러너가 `scripts/staging/deploy-frontend.ps1 -WebRoot <FRONTEND_WEB_ROOT>`로 앱마다 배포하고 `/`, `/courses`, `/mfe/course/remoteEntry.js`, `/mfe/enrollment/remoteEntry.js`, `/api/v1/courses`로 스모크 테스트한다. 앱 판단: `frontend/apps/<앱>/**`는 그 앱, `packages/`·루트 `package.json`·`package-lock.json`·`tsconfig.base.json`·`openapitools.json`과 모르는 파일은 셋 다, 루트 `*.md`·prettier 설정은 무시, 비교 기준이 없거나 이력에 없으면 셋 다다. 앱 사이 파일 이동은 양쪽 앱으로 본다. 배포 순서는 remote(course-mfe, enrollment-mfe) 먼저, shell 마지막이다. build가 하나라도 실패하면 아무 앱도 배포하지 않는다. 수동 실행은 main에서만, `app`(all·앱 하나)을 다시 빌드·배포하거나 `rollback`이면 빌드 없이 앱마다 한 단계 되돌린다. 배포는 동시에 하나만 하고 중간에 끊지 않는다(백엔드 배포와는 따로). `FRONTEND_WEB_ROOT`는 백엔드의 `EDUHUB_WEB_ROOT`와 같은 `run\staging-web`이며, 비어 있으면 배포하지 않는다(스크립트 기본값이 로컬 개발 폴더이므로) | NFR-06, D-34, D-36 |
