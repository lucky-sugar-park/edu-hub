#!/usr/bin/env bash
# scripts/test/test-changed-frontend-apps.sh — scripts/staging/changed-frontend-apps.sh를 여러 경우로 시험한다(D-37)
# 사용 (저장소 루트에서): bash scripts/test/test-changed-frontend-apps.sh
# 임시 폴더에 작은 git 저장소를 만들고 경우마다 커밋을 쌓아 실제 git diff로 확인한다. 결과는 마크다운 표로 출력하고, 실패가 있으면 1로 끝난다.
set -euo pipefail

target="$(cd "$(dirname "$0")/.." && pwd)/staging/changed-frontend-apps.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"

git init -q -b main .
git config user.name test
git config user.email test@example.invalid
git config core.autocrlf false

put() { mkdir -p "$(dirname "$1")"; echo "$RANDOM $2" >>"$1"; }
for f in frontend/apps/shell/src/App.tsx frontend/apps/course-mfe/src/List.tsx frontend/apps/enrollment-mfe/src/My.tsx \
  frontend/packages/api-client/src/index.ts frontend/package.json frontend/package-lock.json frontend/tsconfig.base.json \
  frontend/openapitools.json frontend/.prettierrc frontend/.prettierignore frontend/CLAUDE.md backend/build.gradle.kts; do
  put "$f" init
done
git add -A && git commit -q -m init

ALL='["course-mfe","enrollment-mfe","shell"]'
rows=()
pass=0
fail=0

# 경우 이름, 기대값, base, head로 대상 스크립트를 실행해 표에 한 줄을 남긴다
check() {
  local name=$1 expected=$2 base=$3 head=${4:-HEAD} actual reason
  actual=$(bash "$target" "$base" "$head" 2>"$work/.reason") || actual="(종료 코드 $?)"
  reason=$(tr '\n' ' ' <"$work/.reason" | sed 's/ *$//')
  if [[ $actual == "$expected" ]]; then
    pass=$((pass + 1)); rows+=("| $name | \`$expected\` | \`$actual\` | ${reason:--} | PASS |")
  else
    fail=$((fail + 1)); rows+=("| $name | \`$expected\` | \`$actual\` | ${reason:--} | FAIL |")
  fi
}

# 파일을 고친 커밋 하나를 만들고 직전 커밋과 비교한다
case_commit() {
  local name=$1 expected=$2
  shift 2
  for f in "$@"; do put "$f" "$name"; done
  git add -A && git commit -q -m "$name"
  check "$name" "$expected" "$(git rev-parse HEAD~1)"
}

case_commit "shell만" '["shell"]' frontend/apps/shell/src/App.tsx
case_commit "course-mfe만" '["course-mfe"]' frontend/apps/course-mfe/src/List.tsx
case_commit "enrollment-mfe만" '["enrollment-mfe"]' frontend/apps/enrollment-mfe/src/My.tsx
case_commit "remote 둘 (순서 확인)" '["course-mfe","enrollment-mfe"]' frontend/apps/enrollment-mfe/src/My.tsx frontend/apps/course-mfe/src/List.tsx
case_commit "앱 셋 (shell 마지막)" "$ALL" frontend/apps/shell/src/App.tsx frontend/apps/enrollment-mfe/src/My.tsx frontend/apps/course-mfe/src/List.tsx
case_commit "packages/ 변경" "$ALL" frontend/packages/api-client/src/index.ts
case_commit "루트 package.json" "$ALL" frontend/package.json
case_commit "package-lock.json" "$ALL" frontend/package-lock.json
case_commit "tsconfig.base.json" "$ALL" frontend/tsconfig.base.json
case_commit "openapitools.json" "$ALL" frontend/openapitools.json
case_commit "모르는 루트 파일 (frontend/vite.shared.ts)" "$ALL" frontend/vite.shared.ts
case_commit "앱 밖 새 폴더 (frontend/tools/x.js)" "$ALL" frontend/tools/x.js
case_commit "문서만 (frontend/CLAUDE.md)" '[]' frontend/CLAUDE.md
case_commit "prettier 설정만" '[]' frontend/.prettierrc frontend/.prettierignore
case_commit "백엔드만" '[]' backend/build.gradle.kts
case_commit "백엔드 + shell" '["shell"]' backend/build.gradle.kts frontend/apps/shell/src/App.tsx
case_commit "문서 + course-mfe" '["course-mfe"]' frontend/CLAUDE.md frontend/apps/course-mfe/src/List.tsx
case_commit "앱 안의 문서 (shell/README.md)" '["shell"]' frontend/apps/shell/README.md

# 파일 삭제
git rm -q frontend/apps/enrollment-mfe/src/My.tsx && git commit -q -m delete
check "앱 파일 삭제 (enrollment-mfe)" '["enrollment-mfe"]' "$(git rev-parse HEAD~1)"

# 앱 사이 파일 이동: 옛 앱과 새 앱 모두
git mv frontend/apps/shell/src/App.tsx frontend/apps/course-mfe/src/App.tsx && git commit -q -m move
check "앱 사이 파일 이동 (shell → course-mfe)" '["course-mfe","shell"]' "$(git rev-parse HEAD~1)"

# 커밋 여러 개를 한 번에 push한 경우: base는 push 전 끝 커밋
before=$(git rev-parse HEAD)
put frontend/apps/shell/src/Nav.tsx a && git add -A && git commit -q -m a
put frontend/apps/enrollment-mfe/src/My.tsx b && git add -A && git commit -q -m b
check "커밋 여러 개 push (shell, enrollment-mfe)" '["enrollment-mfe","shell"]' "$before"

# 비교 기준이 없는 경우
check "base 없음 (빈 값)" "$ALL" ""
check "base 0000… (새 브랜치 push)" "$ALL" 0000000000000000000000000000000000000000
check "base가 이력에 없음 (강제 push 등)" "$ALL" 1234567890abcdef1234567890abcdef12345678
check "base = head (바뀐 것 없음)" '[]' "$(git rev-parse HEAD)"
check "head가 없는 커밋" "(종료 코드 1)" "$before" fedcba0987654321fedcba0987654321fedcba09

echo "| 경우 | 기대 | 실제 | 판단 근거(stderr) | 결과 |"
echo "|---|---|---|---|---|"
printf '%s\n' "${rows[@]}"
echo
echo "결과: $pass / $((pass + fail)) 통과"
[[ $fail -eq 0 ]]
