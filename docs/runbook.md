# EduHub 런북 (빌드·배포·롤백·핫픽스)

사람이 AI 없이 이 문서만 보고 따라 할 수 있게 쓴 절차다(NFR-06). 배포 구조의 결정은 `docs/requirements.md`의 D-34(CI), D-35(프로필), D-36(백엔드 배포), D-37(화면 배포)에 있다.

- 모든 명령은 셸 종류를 블록에 적었다. `powershell`은 **Windows PowerShell 5.1**(작업 표시줄의 "Windows PowerShell"), `bash`는 **Git Bash**다.
- Windows PowerShell 5.1에서는 `&&`를 쓸 수 없으므로 명령을 한 줄씩 실행한다.
- 이 문서에는 비밀 값이 없다. 비밀 값은 **GitHub → Settings → Environments → staging → Environment secrets**에만 있다.
- 스테이징 PC는 저장소 폴더 `D:\Source\claude-code\Projects\edu-hub`가 있는 PC 한 대다. 운영(production) 배포는 이 문서의 범위가 아니다.

## 0. 증상 → 어느 절

| 증상 | 먼저 볼 절 |
|---|---|
| PR의 CI(`CI` 워크플로)가 실패했다 | [1. 로컬 빌드·테스트](#1-로컬-빌드테스트) |
| backend를 main에 병합했는데 스테이징에 반영되지 않았다 / 배포 승인 요청이 왔다 | [2. 백엔드 스테이징 배포](#2-백엔드-스테이징-배포) |
| 배포 잡이 "Waiting for a runner"에서 멈춰 있다 | [2. 실패하면](#실패하면) (러너) |
| 배포 로그에 `포트 8080를 다른 프로세스가 쓰고 있다` | [2. 실패하면](#실패하면) (포트) |
| 배포 로그에 `EduHubBackend 이 응답 전에 끝났다` / `health 응답도 없다` | [2. 실패하면](#실패하면) (기동 실패) |
| 배포 로그에 `staging environment variable ... is not set` / `설정 값 일부만 넘어왔다` | [2. 실패하면](#실패하면) (변수·비밀) |
| 새 백엔드 버전 배포 뒤 API 오류(5xx), 기능 오동작 | [3. 백엔드 롤백](#3-백엔드-롤백) |
| 첫 화면이 하얗다 / "과정 화면을(를) 불러오지 못했습니다" / "신청 화면을(를) 불러오지 못했습니다" | [4. 프런트 배포와 롤백](#4-프런트화면-폴더-배포와-롤백) → [4.2 판단 기준](#42-판단-기준-롤백할까-고칠까) |
| frontend를 main에 병합했는데 화면이 바뀌지 않았다 | [4.1 평소 배포](#41-평소-배포) |
| 롤백으로 해결되지 않거나, 원인이 분명한 작은 수정으로 빨리 고쳐야 한다 | [5. 수동 핫픽스](#5-수동-핫픽스) |
| 승인 버튼이 없다 / 변수·비밀을 바꿀 수 없다 / 작업을 등록할 수 없다 | [6. 필요한 권한과 승인자](#6-필요한-권한과-승인자) |

## 스테이징 한눈에 보기

| 항목 | 값 |
|---|---|
| 접속 주소 (`APP_URL`) | `http://localhost:8080` (화면·MFE·API를 백엔드 하나가 제공) |
| 백엔드 실행 | 작업 스케줄러 작업 `EduHubBackend` (실행 계정 LOCAL SERVICE): `java -jar current.jar --spring.profiles.active=staging`, 작업 폴더 `run\staging-backend` |
| 배포 러너 | `run\action-runner`, 서비스 `actions.runner.lucky-sugar-park-edu-hub.eduhub-staging` (계정 NETWORK SERVICE, 라벨 `eduhub-staging`) |
| 워크플로 | `CI`(`.github/workflows/ci.yml`), `Deploy backend (staging)`(`deploy-backend.yml`), `Deploy frontend (staging)`(`deploy-frontend.yml`), `Runner check`(`runner-check.yml`) |
| 스크립트 | 러너가 실행: `scripts\staging\` / 로컬 개발용: `scripts\local\` / 시험: `scripts\test\` |
| environment `staging` 변수 | `APP_URL`, `BACKEND_ROOT`, `EDUHUB_WEB_ROOT`, `FRONTEND_WEB_ROOT` |
| environment `staging` 비밀 | `DB_URL`, `DB_USERNAME`, `DB_PASSWORD`, `EDUHUB_JWT_SECRET` (값은 GitHub에만) |

스테이징 PC 폴더 구조(모두 git 제외 폴더 `run\` 아래):

```text
D:\Source\claude-code\Projects\edu-hub\run\
├─ action-runner\              ← self-hosted 러너 (작업 폴더 _work\, 진단 로그 _diag\)
├─ staging-backend\            ← BACKEND_ROOT
│   ├─ current.jar             ← 실행 중인 jar (EduHubBackend가 실행)
│   ├─ releases\eduhub-<커밋 SHA 앞 12자리>.jar   ← 최근 5개 보관 (실행 중·직전 버전은 항상 남김)
│   ├─ state\deploy-state.json ← { current: 실행 중 버전, previous: 직전 버전 }
│   ├─ state\deploy-history.log← 배포 이력 (한 줄에 한 번)
│   └─ config\application.properties(.prev)  ← 비밀 값. 관리자·SYSTEM·러너·작업 계정만 읽을 수 있다
├─ staging-web\                ← EDUHUB_WEB_ROOT = FRONTEND_WEB_ROOT (스테이징 화면)
│   ├─ shell\  (shell.prev\, shell.broken\)
│   └─ mfe\course\, mfe\enrollment\  (각각 .prev\, .broken\)
└─ web\                        ← 로컬 개발용 화면 폴더(dev 백엔드 8085). 스테이징이 쓰지 않는다
```

---

## 1. 로컬 빌드·테스트

**언제**: PR을 올리기 전, CI가 실패했을 때, 핫픽스를 만들 때.

**누가·어디서**: 개발자, 자기 PC의 저장소 폴더. 로컬 MariaDB에 `eduhub_test` 스키마가 있어야 하고(D-14), DB 계정은 `backend\.env` 또는 저장소 루트 `.env`에 둔다(변수 이름은 `.env.example`). 비밀 값은 커밋하지 않는다.

**명령**

백엔드 — CI와 같은 검증(포맷·테스트·서비스 계층 커버리지 70%):

```powershell
cd D:\Source\claude-code\Projects\edu-hub\backend
.\gradlew.bat spotlessCheck test jacocoTestCoverageVerification
```

포맷이 틀렸다고 나오면 고친 뒤 다시 실행한다:

```powershell
cd D:\Source\claude-code\Projects\edu-hub\backend
.\gradlew.bat spotlessApply
```

배포용 jar 만들기(직접 배포할 때만):

```powershell
cd D:\Source\claude-code\Projects\edu-hub\backend
.\gradlew.bat bootJar
```

프런트 — CI와 같은 순서:

```powershell
cd D:\Source\claude-code\Projects\edu-hub\frontend
npm ci
npm run lint
npm test -- --ci
npm run build
```

앱 하나만 시험·배포용 빌드(배포 잡과 같은 명령):

```powershell
cd D:\Source\claude-code\Projects\edu-hub\frontend
npm test -w apps/course-mfe
npm run build:deploy -w apps/course-mfe
```

배포 스크립트 시험(스테이징 배포 스크립트를 이 PC에서 실제로 실행, 관리자 불필요, 실제 `EduHubBackend`와 DB는 건드리지 않음):

```powershell
cd D:\Source\claude-code\Projects\edu-hub
.\scripts\test\verify-backend-release.ps1
```

바뀐 앱 판단 규칙 시험:

```bash
cd /d/Source/claude-code/Projects/edu-hub
bash scripts/test/test-changed-frontend-apps.sh
```

**확인 방법**

- 백엔드: 마지막 줄이 `BUILD SUCCESSFUL`. 리포트는 `backend\build\reports\tests\test\index.html`, 커버리지는 `backend\build\reports\jacoco\test\html\index.html`.
- 프런트: 네 명령 모두 오류 없이 끝나고 `npm run lint`가 `All matched files use Prettier code style!`.
- 배포 스크립트 시험: 마지막에 `결과: 12 / 12 통과`. 표는 `%TEMP%\eduhub-backend-release-test.md`.
- 바뀐 앱 판단 시험: 마지막에 `결과: 26 / 26 통과`.

**실패하면**

| 메시지 | 할 일 |
|---|---|
| `spotlessCheck` 실패 | `.\gradlew.bat spotlessApply` 뒤 다시 실행 |
| DB 연결 오류(`Connection refused`, `Access denied`) | 로컬 MariaDB가 켜져 있는지, `eduhub_test` 스키마가 있는지, `.env`의 `DB_USERNAME`·`DB_PASSWORD`가 맞는지 확인 |
| `jacocoTestCoverageVerification` 실패 | 서비스 계층(`*Service`, `VacancyFiller`) 테스트를 보강. 기준(70%)을 낮추지 않는다 |
| `could not resolve plugin artifact` | 사내망 TLS 문제. `%USERPROFILE%\.gradle\gradle.properties`에 `systemProp.javax.net.ssl.trustStoreType=Windows-ROOT` (backend/CLAUDE.md 참고) |
| `npm run lint` 실패 | `cd D:\Source\claude-code\Projects\edu-hub\frontend` 뒤 `npx prettier --write .` 실행, 생성 코드는 손대지 않는다 |
| `테스트 작업 EduHubBackend-Test 이 이미 있다` | 지난 시험이 중간에 끊긴 것. 아래 실행 뒤 다시 시험 |

```powershell
Unregister-ScheduledTask -TaskName EduHubBackend-Test -Confirm:$false
```

---

## 2. 백엔드 스테이징 배포

**언제**

- 평소: `backend/**`를 바꾼 PR이 main에 병합되면 `Deploy backend (staging)`이 자동으로 시작된다.
- 수동(다시 배포, 첫 배포): 아래 "수동 실행".

**누가·어디서**

- 병합: 저장소 쓰기 권한이 있는 개발자, GitHub 웹.
- 승인: environment `staging`의 필수 승인자, GitHub 웹(6절).
- 실제 배포: 스테이징 PC의 러너(자동). 사람이 직접 할 때는 스테이징 PC의 **관리자 PowerShell**.

흐름: `plan`(GitHub 호스팅, 입력 검사) → `build`(GitHub 호스팅, `bootJar` → 결과물 `backend-jar`, 30일 보관) → **승인** → `deploy`(스테이징 PC 러너: `scripts\staging\deploy-backend.ps1` → 스모크 테스트 `/api/health`, `/api/v1/courses`).

`deploy-backend.ps1`이 하는 일: jar를 `releases\`에 보관 → 비밀 값이 넘어오면 `config\application.properties`를 새로 씀(이전 파일은 `.prev`) → `EduHubBackend` 멈춤 → 포트를 다른 프로세스가 쓰면 중단 → `current.jar` 교체 → 시작 → `/api/health` 최대 120초 확인 → 응답이 없으면 이전 jar·이전 설정으로 자동 복구하고 실패로 끝남 → `state\deploy-history.log`에 한 줄 기록.

**명령**

수동 실행(main 최신 커밋을 빌드해 배포):

1. GitHub → Actions → **Deploy backend (staging)** → **Run workflow**
2. Branch: `main`, `rollback` 체크 해제, `version` 비움 → **Run workflow**

승인:

1. 실행 화면 위쪽 **Review deployments** → `staging` 체크 → **Approve and deploy**

사람이 직접 배포(Actions·러너를 쓸 수 없을 때). 스테이징 PC의 관리자 PowerShell에서:

1) 배포할 jar 준비 — 둘 중 하나.

(가) Actions 실행 화면 아래 **Artifacts**의 `backend-jar`를 내려받아 푼다(파일 이름 `eduhub-<SHA 12자리>.jar`):

```powershell
Expand-Archive -Path $env:USERPROFILE\Downloads\backend-jar.zip -DestinationPath D:\Source\claude-code\Projects\edu-hub\run\manual -Force
Get-ChildItem D:\Source\claude-code\Projects\edu-hub\run\manual
```

(나) main을 직접 빌드하고 버전 이름으로 바꾼다:

```powershell
cd D:\Source\claude-code\Projects\edu-hub
git switch main
git pull
$sha = git rev-parse --short=12 HEAD
cd backend
.\gradlew.bat bootJar
New-Item -ItemType Directory -Force D:\Source\claude-code\Projects\edu-hub\run\manual | Out-Null
Get-ChildItem build\libs\*.jar | Where-Object { $_.Name -notlike '*-plain.jar' } | Copy-Item -Destination "D:\Source\claude-code\Projects\edu-hub\run\manual\eduhub-$sha.jar"
Get-ChildItem D:\Source\claude-code\Projects\edu-hub\run\manual
```

2) 배포 — 비밀 값을 넘기지 않으므로 기존 설정 파일을 그대로 쓴다. `<SHA 12자리>`를 1)에서 본 파일 이름으로 바꾼다:

```powershell
cd D:\Source\claude-code\Projects\edu-hub
.\scripts\staging\deploy-backend.ps1 -Root D:\Source\claude-code\Projects\edu-hub\run\staging-backend -Jar D:\Source\claude-code\Projects\edu-hub\run\manual\eduhub-<SHA 12자리>.jar -HealthUrl http://localhost:8080/api/health
```

**확인 방법**

- 배포 로그에 `[deploy-backend] 완료: <버전> 실행 중`, 스모크 테스트에 `/api/health -> 200`, `/api/v1/courses -> 200`.
- 스테이징 PC에서(일반 PowerShell):

```powershell
Get-Content D:\Source\claude-code\Projects\edu-hub\run\staging-backend\state\deploy-state.json
Get-Content D:\Source\claude-code\Projects\edu-hub\run\staging-backend\state\deploy-history.log -Tail 3
Invoke-WebRequest -UseBasicParsing http://localhost:8080/api/health | Select-Object StatusCode, Content
```

- 응답하는 앱이 EduHub인지 확인(다른 앱도 `/api/health`에 200을 줄 수 있다). `True`가 나와야 한다:

```powershell
(Invoke-WebRequest -UseBasicParsing http://localhost:8080/).Content -match 'EduHub'
```

### 실패하면

| 증상·메시지 | 원인 | 할 일 |
|---|---|---|
| 잡이 `Waiting for a runner ...`에서 멈춤 | 러너 서비스가 꺼짐 | 관리자 PowerShell에서 아래 "러너 확인" 실행, 꺼져 있으면 시작. 그 뒤 GitHub → Actions → **Runner check** → Run workflow로 확인 |
| `포트 8080를 다른 프로세스가 쓰고 있다: PID <번호> (<이름>)` | 같은 PC의 다른 앱이 8080을 씀. EduHub가 포트를 못 잡는다 | 아래 "포트 확인"으로 프로세스를 보고, EduHub가 아니면 그 앱을 끈다. 그 뒤 수동 실행으로 다시 배포 |
| `EduHubBackend 이 응답 전에 끝났다` → `이전 버전으로 복구했다` | 새 버전만 기동 실패 | 3절 롤백은 이미 자동으로 됐다. 아래 "기동 오류 보기"로 원인을 찾고 5절 핫픽스 |
| `이전 버전으로 복구했지만 health 응답도 없다` | 새·이전 버전 모두 기동 실패 → 설정·환경 문제 | 아래 "기동 오류 보기". 흔한 원인은 바로 아래 줄들 |
| 기동 오류 `eduhub.auth.jwt-secret이 올바른 Base64가 아닙니다` | `EDUHUB_JWT_SECRET`이 표준 Base64가 아님(`-`, `_`가 든 URL-safe 값, 따옴표 포함 등) | 아래 "JWT 키 만들기"로 새 키를 만들어 environment secret을 바꾼 뒤 다시 배포 |
| 기동 오류에 DB 연결(`Connection refused`, `Access denied`, `Unknown database`) | `DB_URL`·`DB_USERNAME`·`DB_PASSWORD` 또는 스테이징 DB 문제 | DB가 켜져 있는지, 스키마가 있는지 확인하고 environment secrets를 고친 뒤 다시 배포 |
| `staging environment variable BACKEND_ROOT is not set` (또는 `APP_URL`) | environment **variables**에 없음(secrets에 넣었거나 이름 오타) | Settings → Environments → staging → **Environment variables**에 추가 |
| `설정 값 일부만 넘어왔다(빠진 것: ...)` | 비밀 값 일부가 없음 | 빠진 이름을 **Environment secrets**에, `EDUHUB_WEB_ROOT`는 variables에 추가 |
| `작업 스케줄러 작업 EduHubBackend 이 없다` | 작업이 등록되지 않음 | 아래 "작업 등록" (관리자) |
| `수동 배포는 main에서만 실행한다` | Run workflow에서 다른 브랜치를 고름 | Branch를 `main`으로 |
| 승인 요청이 오지 않음 / Approve 버튼이 없음 | 승인자가 아님 | 6절의 승인자에게 요청 |

러너 확인(관리자 PowerShell):

```powershell
Get-Service actions.runner.*
Start-Service actions.runner.lucky-sugar-park-edu-hub.eduhub-staging
```

포트 확인(일반 PowerShell). 나온 PID의 프로그램 이름·경로를 본다:

```powershell
Get-NetTCPConnection -LocalPort 8080 -State Listen | ForEach-Object { Get-CimInstance Win32_Process -Filter "ProcessId=$($_.OwningProcess)" | Select-Object ProcessId, Name, CommandLine }
```

기동 오류 보기 — 앱 로그 파일이 없으므로 작업과 같은 명령을 앞에서 실행해 오류를 본다. **관리자 PowerShell**(설정 파일을 읽을 수 있어야 한다). 오류 끝의 `APPLICATION FAILED TO START`·`Caused by:`를 읽는다. 정상으로 뜨면(`Started ...`) Ctrl+C로 끈다(켜 둔 채 두면 다음 배포가 포트 충돌로 멈춘다):

```powershell
cd D:\Source\claude-code\Projects\edu-hub\run\staging-backend
java -jar current.jar --spring.profiles.active=staging
```

JWT 키 만들기 — 32바이트 무작위 키를 표준 Base64로 만들어 클립보드에 복사한다(화면에 출력하지 않음). GitHub → Settings → Environments → staging → Environment secrets → `EDUHUB_JWT_SECRET` → Update에 따옴표 없이 붙여 넣는다:

```powershell
$b = New-Object byte[] 32; [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($b); [Convert]::ToBase64String($b) | Set-Clipboard
```

작업 등록(처음 한 번, 또는 작업을 지운 뒤). 관리자 PowerShell:

```powershell
cd D:\Source\claude-code\Projects\edu-hub
.\scripts\staging\register-backend-task.ps1 -Root .\run\staging-backend -WebRoot .\run\staging-web
```

이미 있는 작업을 다시 등록하려면 먼저 지운다(관리자 PowerShell):

```powershell
Stop-ScheduledTask -TaskName EduHubBackend
Unregister-ScheduledTask -TaskName EduHubBackend -Confirm:$false
```

---

## 3. 백엔드 롤백

**언제**: 새 백엔드 버전 배포 뒤 API 오류(5xx), 기능 오동작이 생겼고 원인이 새 버전으로 보일 때. (기동 자체가 실패한 경우는 배포 스크립트가 이미 자동 복구했다 → 2절 "실패하면".)

**누가·어디서**: 개발자가 실행, environment `staging` 승인자가 승인(방법 1·2). Actions를 쓸 수 없으면 스테이징 PC의 관리자 PowerShell(방법 3).

**되돌릴 버전 찾기** (스테이징 PC, 일반 PowerShell)

직전 버전(`previous`)과 지금 버전(`current`):

```powershell
Get-Content D:\Source\claude-code\Projects\edu-hub\run\staging-backend\state\deploy-state.json
```

배포 이력 최근 10줄. 열은 탭으로 나뉜다: `시각  방식(deploy|version|rollback)  대상 버전  from=배포 전 버전  결과  by=실행 계정  메모`. 결과가 `success`인 줄의 버전이 실제로 떠서 health 응답까지 확인된 버전이다:

```powershell
Get-Content D:\Source\claude-code\Projects\edu-hub\run\staging-backend\state\deploy-history.log -Tail 10
```

결과 값: `success`(배포 성공), `failed-restored`(응답이 없어 이전 버전으로 자동 복구), `failed-not-recovered`(복구했지만 응답 없음, 사람 확인 필요), `failed-no-previous`(첫 배포라 복구 불가), `refused-port-in-use`(다른 프로세스가 포트 사용), `failed-stop`(작업을 멈추지 못함).

지금 배포할 수 있는 보관 버전(최근 5개):

```powershell
Get-ChildItem D:\Source\claude-code\Projects\edu-hub\run\staging-backend\releases | Sort-Object LastWriteTime -Descending | Select-Object Name, LastWriteTime
```

버전(커밋 SHA 앞 12자리)이 어떤 변경인지:

```powershell
cd D:\Source\claude-code\Projects\edu-hub
git fetch origin
git log --oneline -1 <SHA 12자리>
```

**명령**

방법 1 — 직전 버전으로(한 단계만): GitHub → Actions → **Deploy backend (staging)** → Run workflow → Branch `main`, **`rollback` 체크**, `version` 비움 → Run → 승인.

방법 2 — 보관된 특정 버전으로: Run workflow → Branch `main`, `rollback` 체크 해제, **`version`에 SHA 12자리**(예: `eb9ab9cf8ce8`) → Run → 승인.

방법 3 — 스테이징 PC에서 직접(관리자 PowerShell). 직전 버전으로:

```powershell
cd D:\Source\claude-code\Projects\edu-hub
.\scripts\staging\deploy-backend.ps1 -Root D:\Source\claude-code\Projects\edu-hub\run\staging-backend -Rollback -HealthUrl http://localhost:8080/api/health
```

보관된 특정 버전으로(`<SHA 12자리>`를 바꾼다):

```powershell
cd D:\Source\claude-code\Projects\edu-hub
.\scripts\staging\deploy-backend.ps1 -Root D:\Source\claude-code\Projects\edu-hub\run\staging-backend -Version <SHA 12자리> -HealthUrl http://localhost:8080/api/health
```

롤백은 **jar만** 되돌린다. 설정 파일(`config\application.properties`)은 그대로 둔다.

**확인 방법**

- 로그에 `[deploy-backend] 완료: <되돌린 버전> 실행 중`.
- `deploy-state.json`의 `current`가 되돌린 버전. `-Rollback`(방법 1·3)이면 `previous`가 비어 있다(다음 롤백은 방법 2로).
- `deploy-history.log` 마지막 줄이 `rollback ... success` 또는 `version ... success`.
- 2절 "확인 방법"의 health·EduHub 확인.

**실패하면**

| 메시지 | 할 일 |
|---|---|
| `되돌릴 직전 버전이 없다 (롤백은 한 단계만 된다)` | 이미 한 번 롤백해 `previous`가 비었다. 이력에서 `success` 버전을 골라 방법 2(또는 3의 `-Version`) |
| `보관된 버전이 없다: ...` | 최근 5개 밖이라 지워졌다. 아래 "오래된 버전 다시 만들기"로 jar를 만들어 2절 "사람이 직접 배포"의 `-Jar`로 배포 |
| `EduHubBackend 이 응답 전에 끝났다` | 되돌린 버전이 지금 DB와 맞지 않을 수 있다(아래 "롤백 후 반드시" 3번). 2절 "기동 오류 보기" |
| `포트 8080를 다른 프로세스가 쓰고 있다` | 2절 "실패하면"의 포트 확인 |

오래된 버전 다시 만들기(관리자 PowerShell, `<SHA 12자리>`를 바꾼다). 다 쓰면 마지막 줄로 정리한다:

```powershell
cd D:\Source\claude-code\Projects\edu-hub
git fetch origin
git worktree add D:\Source\claude-code\Projects\edu-hub\run\rebuild <SHA 12자리>
cd D:\Source\claude-code\Projects\edu-hub\run\rebuild\backend
.\gradlew.bat bootJar
New-Item -ItemType Directory -Force D:\Source\claude-code\Projects\edu-hub\run\manual | Out-Null
Get-ChildItem build\libs\*.jar | Where-Object { $_.Name -notlike '*-plain.jar' } | Copy-Item -Destination "D:\Source\claude-code\Projects\edu-hub\run\manual\eduhub-<SHA 12자리>.jar"
cd D:\Source\claude-code\Projects\edu-hub
git worktree remove D:\Source\claude-code\Projects\edu-hub\run\rebuild
```

**롤백 후 반드시**

1. **main에서 원인 커밋을 되돌린다.** 그대로 두면 다음 backend 병합 때 main 최신 커밋(문제 포함)이 다시 배포된다. 5절의 브랜치·PR 절차로 `git revert <병합 커밋>`을 올리거나 핫픽스를 올린다.
2. **설정을 확인한다.** 롤백은 jar만 되돌린다. 문제가 설정·비밀 값 변경 때문이었다면 environment secrets/variables를 되돌린 뒤 수동 실행으로 다시 배포한다.
3. **DB 마이그레이션을 확인한다.** 롤백은 Flyway 마이그레이션을 되돌리지 않는다. 문제 버전이 새 마이그레이션을 적용했다면, 이전 버전이 그 스키마에서 정상인지 확인한다(`ddl-auto: validate`라 맞지 않으면 기동하지 않는다). 스키마를 손으로 되돌리지 말고, 새 마이그레이션 버전으로 고친다(마이그레이션 규칙).
4. **이력을 남긴다.** 팀 채널에 롤백 시각, 되돌린 버전(from → to), 원인, 후속 PR을 적는다. `deploy-history.log`의 해당 줄을 그대로 붙여도 된다.
5. 방법 1·3을 썼다면 `previous`가 비었으므로, 다음 문제 때는 방법 2로 되돌려야 함을 기억한다.

---

## 4. 프런트(화면 폴더) 배포와 롤백

화면은 앱 3개다. 주소별 담당 앱:

| 앱 | 화면(주소) | 불러오지 못하면 보이는 문구 |
|---|---|---|
| `shell` | 전체 틀, 메뉴, 로그인(`/login`) | 첫 화면이 하얗게 나오거나 아무것도 안 뜸 |
| `course-mfe` | 과정 목록 `/courses`, 과정 상세 `/courses/<id>`, 관리자 `/admin`, 과정 등록 `/admin/courses/new` | "과정 화면을(를) 불러오지 못했습니다. 잠시 후 다시 시도해 주세요." |
| `enrollment-mfe` | 내 신청 `/me/enrollments`, 명단 `/admin/sessions/<id>/roster`, 과정 상세의 신청 버튼 | "신청 화면을(를) 불러오지 못했습니다. 잠시 후 다시 시도해 주세요." |

파일 위치: `run\staging-web\shell\`, `run\staging-web\mfe\course\`, `run\staging-web\mfe\enrollment\`. 배포 때마다 이전 버전은 같은 이름 뒤에 `.prev`로 한 단계 남고, 롤백하면 문제 버전은 `.broken`으로 남는다.

### 4.1 평소 배포

**언제**: `frontend/**`를 바꾼 PR이 main에 병합되면 `Deploy frontend (staging)`이 자동으로 시작된다. 바뀐 앱만 빌드·배포한다(규칙: `scripts/staging/changed-frontend-apps.sh`, D-37). 문서·prettier 설정만 바뀌었으면 아무것도 배포하지 않는다.

**누가·어디서**: 병합은 개발자(GitHub 웹), 승인은 environment `staging` 승인자, 배포는 스테이징 PC 러너.

흐름: `changes`(바뀐 앱 판단) → `build`(앱별: `npm ci` → `npm test -w apps/<앱>` → `npm run build:deploy -w apps/<앱>` → 결과물 `frontend-<앱>`, 30일) → **승인** → `deploy`(앱마다 `scripts\staging\deploy-frontend.ps1`, 순서는 course-mfe → enrollment-mfe → shell) → 스모크 테스트. 빌드가 하나라도 실패하면 아무 앱도 배포하지 않는다.

**명령**

수동 실행(main으로 다시 빌드·배포): GitHub → Actions → **Deploy frontend (staging)** → Run workflow → Branch `main`, `app`(`all` 또는 앱 하나), `rollback` 체크 해제 → Run → **Review deployments**에서 승인.

사람이 직접 배포(Actions·러너를 쓸 수 없을 때). 결과물 `frontend-<앱>`을 내려받아 풀고(또는 1절 명령으로 `build:deploy`), 스테이징 PC PowerShell에서. 앱 이름과 폴더를 바꿔 앱마다 실행하고, 여러 앱이면 **remote 먼저, shell 마지막**:

```powershell
Expand-Archive -Path $env:USERPROFILE\Downloads\frontend-course-mfe.zip -DestinationPath D:\Source\claude-code\Projects\edu-hub\run\manual\frontend-course-mfe -Force
cd D:\Source\claude-code\Projects\edu-hub
.\scripts\staging\deploy-frontend.ps1 -App course-mfe -Source D:\Source\claude-code\Projects\edu-hub\run\manual\frontend-course-mfe -WebRoot D:\Source\claude-code\Projects\edu-hub\run\staging-web
```

`-WebRoot`는 반드시 적는다. 빼면 로컬 개발 폴더(`run\web`)에 배포된다.

**확인 방법**

- 스모크 테스트 로그에 5줄 모두 200: `/`, `/courses`, `/mfe/course/remoteEntry.js`, `/mfe/enrollment/remoteEntry.js`, `/api/v1/courses`.
- 브라우저로 `http://localhost:8080` → 과정 목록이 보이고, 과정 상세에 신청 버튼이 보인다. 개발자 도구(F12) Console에 빨간 오류가 없다.
- 배포 시각 확인:

```powershell
Get-ChildItem D:\Source\claude-code\Projects\edu-hub\run\staging-web\shell, D:\Source\claude-code\Projects\edu-hub\run\staging-web\mfe | Select-Object FullName, LastWriteTime
```

**실패하면**

| 메시지 | 할 일 |
|---|---|
| `staging environment variable FRONTEND_WEB_ROOT is not set` | environment **variables**에 `FRONTEND_WEB_ROOT` = `D:\Source\claude-code\Projects\edu-hub\run\staging-web` 추가 |
| build 잡의 `npm test` 실패 | 1절로 그 앱 테스트를 로컬에서 재현해 고친다(배포는 되지 않았다) |
| 스모크 `/` 또는 `/api/v1/courses`가 200이 아님 | 백엔드가 떠 있지 않거나 8080을 다른 앱이 씀 → 2절 "실패하면"(포트·기동) |
| 스모크 `/mfe/.../remoteEntry.js`가 404 | 위 "배포 시각 확인"으로 파일이 있는지 보고, 2절 "포트 확인"으로 8080이 EduHub인지 확인 |
| `빌드 결과가 없습니다: ...` (직접 배포) | `-Source`가 결과물 폴더(안에 `remoteEntry.js` 또는 shell은 `index.html`)를 가리키는지 확인 |

### 4.2 판단 기준: 롤백할까, 고칠까

| 상황 | 판단 |
|---|---|
| 첫 화면이 하얗다, 로그인할 수 없다 | **즉시 롤백** `shell` |
| "과정 화면을(를) 불러오지 못했습니다" | **즉시 롤백** `course-mfe` |
| "신청 화면을(를) 불러오지 못했습니다" | **즉시 롤백** `enrollment-mfe` |
| 화면은 뜨지만 데이터가 이상하거나 API 오류(4xx·5xx) | 화면 문제가 아닐 수 있다. 브라우저 개발자 도구 Network에서 `/api/...` 응답을 보고, API 문제면 3절 |
| 배포 직후 여러 앱이 같이 깨졌다 | 이번 배포에 포함된 앱을 모두 롤백(`app: all`) |
| 원인이 분명하고 수정이 작으며, 쓰지 못하는 사용자가 없다 | 롤백하지 않고 5절 핫픽스 |
| 판단이 서지 않는다 | **먼저 롤백**하고 원인은 나중에 본다. 롤백은 한 단계 되돌리기라 빠르고 안전하다 |

### 4.3 롤백 A·B·C

| 방법 | 언제 | 무엇을 되돌리나 |
|---|---|---|
| **A. 워크플로 롤백** (기본) | Actions와 러너가 정상일 때 | 지정한 앱을 `.prev`로 한 단계 |
| **B. 스크립트 직접 롤백** | Actions·러너를 쓸 수 없거나 급할 때 | A와 같음(스테이징 PC에서 직접) |
| **C. revert 후 재배포** | `.prev`가 없을 때(이미 롤백함, 연속 배포로 원하는 버전이 지나감), 그리고 A·B 뒤 main을 바로잡을 때 | main의 원인 커밋을 되돌려 새로 빌드·배포 |

**A. 워크플로 롤백**

- 누가·어디서: 개발자가 실행, 승인자가 승인. GitHub 웹.
- 명령: Actions → **Deploy frontend (staging)** → Run workflow → Branch `main`, `app`(깨진 앱 또는 `all`), **`rollback` 체크** → Run → 승인. 빌드 없이 바로 되돌린다.
- 확인: 배포 로그에 `롤백 완료: <앱> <- 이전 버전`, 스모크 5줄 200, 브라우저 확인(4.1).

**B. 스크립트 직접 롤백**

- 누가·어디서: 스테이징 PC, PowerShell(저장소 폴더 쓰기 권한이 있는 계정).
- 명령(`-App`을 깨진 앱으로 바꾼다. 여러 앱이면 앱마다 실행):

```powershell
cd D:\Source\claude-code\Projects\edu-hub
.\scripts\staging\deploy-frontend.ps1 -App course-mfe -WebRoot D:\Source\claude-code\Projects\edu-hub\run\staging-web -Rollback
```

- 확인: `롤백 완료: course-mfe <- 이전 버전 (...)` 출력, 브라우저 확인(4.1). 문제 버전은 `run\staging-web\mfe\course.broken`에 남는다.

**C. revert 후 재배포**

- 누가·어디서: 개발자, 자기 PC 저장소 폴더 → GitHub PR. 병합되면 4.1의 평소 배포가 돈다.
- 명령(`<설명>`과 `<원인 커밋>`을 바꾼다. 병합 커밋이면 `git revert -m 1 <병합 커밋>`):

```powershell
cd D:\Source\claude-code\Projects\edu-hub
git switch main
git pull
git switch -c revert/<설명>
git revert <원인 커밋>
git push -u origin revert/<설명>
```

  그 뒤 `https://github.com/lucky-sugar-park/edu-hub/pull/new/revert/<설명>`에서 PR을 만들고, CI 통과 뒤 병합 → 승인.
- 확인: 배포 잡에서 대상 앱이 맞는지(`changes` 잡 로그의 `대상 앱: [...]`), 스모크 5줄 200, 브라우저 확인.

**실패하면**

| 메시지 | 할 일 |
|---|---|
| `되돌릴 이전 버전이 없습니다: ...\<앱>.prev` | 이미 롤백했거나 그 앱을 배포한 적이 없다 → C |
| 롤백 뒤에도 같은 오류 | 원인이 그 앱이 아니다. 4.2 표를 다시 보고 다른 앱 또는 백엔드(3절) |
| 롤백한 remote와 shell이 맞지 않아 다른 화면이 깨짐 | 같은 배포에 들어간 앱을 모두 롤백(A에서 `app: all`), 안 되면 C |

**롤백 후 반드시**

1. **C로 main을 바로잡는다.** A·B만 하면 다음 frontend 병합 때 문제 버전이 다시 빌드·배포된다.
2. **`.broken` 폴더를 보존한다.** 원인 분석에 쓴다. 다음 롤백 때 지워진다.
3. **한 단계만 되돌릴 수 있음을 기억한다.** 롤백한 앱은 `.prev`가 없어졌으므로, 다음 문제 때는 C를 써야 한다(다음 배포가 들어오면 다시 `.prev`가 생긴다).
4. **세 앱이 서로 맞는지 확인한다.** 브라우저로 과정 목록 → 상세(신청 버튼) → 내 신청 → (관리자) 명단까지 연다.
5. **브라우저를 새로 고친다.** `remoteEntry.js`·`index.html`은 매번 확인(no-cache)하고 나머지 파일은 이름에 해시가 있어 보통 새로 고침으로 충분하다. 이상하면 Ctrl+F5.
6. **이력을 남긴다.** 팀 채널에 시각, 앱, 방법(A·B·C), 원인, 후속 PR을 적는다.

---

## 5. 수동 핫픽스

**언제**: 롤백으로 해결되지 않거나(예: 롤백하면 DB와 맞지 않음), 원인이 분명하고 수정이 작아 고쳐서 내보내는 편이 빠를 때. 사용자가 쓰지 못하는 상태면 **먼저 롤백(3·4절)하고** 핫픽스는 그다음이다.

**누가·어디서**: 개발자가 자기 PC에서 고치고, 리뷰어가 PR을 승인하고, environment `staging` 승인자가 배포를 승인한다. main에는 **PR로만** 병합한다(긴급해도 직접 push하지 않는다).

**명령**

1) main에서 핫픽스 브랜치를 만든다(`<설명>`을 바꾼다. 예: `hotfix/enroll-button-crash`):

```powershell
cd D:\Source\claude-code\Projects\edu-hub
git switch main
git pull
git switch -c hotfix/<설명>
```

2) 고친 뒤 1절의 검증을 돌린다(백엔드는 `spotlessCheck test jacocoTestCoverageVerification`, 화면은 그 앱의 `npm test`·`npm run lint`).

3) 커밋하고 올린다(Conventional Commits, 한국어 설명. 비밀 값·`.env`는 넣지 않는다):

```powershell
cd D:\Source\claude-code\Projects\edu-hub
git status
git add <고친 파일>
git commit -m "fix: <무엇을 고쳤는지 한국어로>"
git push -u origin hotfix/<설명>
```

4) `https://github.com/lucky-sugar-park/edu-hub/pull/new/hotfix/<설명>`에서 PR을 만들고, PR 설명에 증상·원인·확인 방법을 적는다. CI 통과와 리뷰 승인 뒤 병합한다.

5) 병합되면 바뀐 경로에 따라 `Deploy backend (staging)`·`Deploy frontend (staging)`이 시작된다 → 승인.

Actions·러너를 쓸 수 없을 정도로 급하면: PR은 그대로 올리고, 핫픽스 브랜치에서 만든 jar·결과물을 2절 "사람이 직접 배포"·4.1 "사람이 직접 배포"로 먼저 내보낸다. 이 경우 PR이 병합된 뒤 Actions로 한 번 더 배포해 main과 스테이징을 맞춘다.

**확인 방법**

- PR의 CI가 초록색.
- 배포 잡의 스모크 테스트 통과(2절·4.1 "확인 방법"), 증상이 사라졌는지 직접 재현해 본다.
- 백엔드라면 `deploy-history.log` 마지막 줄이 핫픽스 병합 커밋 버전의 `success`.

**실패하면**

| 상황 | 할 일 |
|---|---|
| CI 실패 | 1절 "실패하면" |
| 배포 후 증상이 그대로이거나 새 오류 | 백엔드는 3절, 화면은 4.3으로 되돌리고 원인을 다시 본다 |
| 리뷰어·승인자를 구할 수 없음 | 6절의 승인자에게 연락. 승인 없이 병합·배포하지 않는다 |

---

## 6. 필요한 권한과 승인자

| 할 일 | 필요한 권한 | 어디서 확인·요청 |
|---|---|---|
| PR 병합 | 저장소 Write 이상, 리뷰 승인 | GitHub → 저장소 → Settings → Collaborators / 브랜치 보호 규칙 |
| 워크플로 수동 실행(Run workflow) | 저장소 Write 이상 | GitHub → Actions |
| **배포 승인**(Review deployments) | environment `staging`의 **Required reviewers**에 등록된 사람 | GitHub → Settings → Environments → staging → Deployment protection rules |
| environment 변수·비밀 추가·변경 | 저장소 Admin | GitHub → Settings → Environments → staging |
| 스테이징 PC에서 작업 등록·삭제, 직접 백엔드 배포·롤백, 기동 오류 보기, 러너 서비스 시작 | 스테이징 PC **관리자** | 관리자 PowerShell(작업 표시줄 → Windows PowerShell 우클릭 → 관리자 권한으로 실행) |
| 스테이징 PC에서 화면 직접 배포·롤백(B), 상태·이력 파일 보기, health 확인 | 저장소 폴더에 쓸 수 있는 PC 사용자 | 일반 PowerShell |
| 러너 등록·제거 | 저장소 Admin(등록 토큰) + PC 관리자 | GitHub → Settings → Actions → Runners |

자동으로 쓰이는 계정:

| 계정 | 쓰임 | 가진 권한 |
|---|---|---|
| NT AUTHORITY\NETWORK SERVICE | 러너 서비스(배포 잡 실행) | `run\staging-backend` 수정, `EduHubBackend` 작업 보기·시작·중지(수정 불가), 설정 파일 읽기·쓰기 |
| NT AUTHORITY\LOCAL SERVICE | `EduHubBackend` 작업(백엔드 실행) | `run\staging-backend`·`run\staging-web` 읽기, 설정 파일 읽기 |

비밀 값이 있는 곳: GitHub environment `staging`의 Environment secrets, 그리고 스테이징 PC의 `run\staging-backend\config\application.properties`(관리자·SYSTEM·위 두 계정만 접근, git 제외). 이 문서와 저장소에는 비밀 값을 두지 않는다(D-35).
