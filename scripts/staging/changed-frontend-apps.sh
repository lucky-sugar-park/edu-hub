#!/usr/bin/env bash
# scripts/staging/changed-frontend-apps.sh — 두 커밋 사이에 바뀐 프런트 앱을 JSON 배열로 출력한다(D-37)
# 스테이징 화면 배포 잡(.github/workflows/deploy-frontend.yml)의 changes 잡이 쓴다.
# 사용: scripts/staging/changed-frontend-apps.sh <base 커밋> [head 커밋, 기본 HEAD]   (저장소 루트에서, 이력이 있는 checkout)
# 규칙:
#   frontend/apps/<앱>/**                                         → 그 앱
#   frontend/packages/**, 루트 package.json·package-lock.json,
#   tsconfig.base.json·openapitools.json, 그 밖에 모르는 파일      → 셋 다 (모든 앱 빌드에 영향)
#   루트 *.md, .prettierrc, .prettierignore                       → 무시 (빌드에 영향 없음)
#   base가 비었거나 0000…이거나 이력에 없으면                     → 셋 다 (비교 기준 없음)
# 순서는 remote 먼저, shell 마지막: ["course-mfe","enrollment-mfe","shell"]. 바뀐 앱이 없으면 []
# 판단 이유는 stderr로 쓴다(stdout은 JSON 한 줄만).
set -euo pipefail

ORDER=(course-mfe enrollment-mfe shell)
ALL='["course-mfe","enrollment-mfe","shell"]'

all() {
  echo "셋 다: $1" >&2
  echo "$ALL"
  exit 0
}

base=${1:-}
head=${2:-HEAD}

if [[ -z $base || $base =~ ^0+$ ]]; then all "비교 기준이 없다(base='${base}')"; fi
if ! git cat-file -e "${base}^{commit}" 2>/dev/null; then all "비교 기준 커밋이 이력에 없다($base)"; fi
git cat-file -e "${head}^{commit}" 2>/dev/null || { echo "head 커밋이 없다: $head" >&2; exit 1; }

# --no-renames: 앱 사이로 파일을 옮기면 옛 경로(삭제)와 새 경로(추가)가 모두 나오게 한다
mapfile -t files < <(git diff --name-only --no-renames "$base" "$head" -- frontend/)

declare -A hit=()
for f in "${files[@]}"; do
  case "$f" in
    frontend/apps/course-mfe/*) hit[course-mfe]=1 ;;
    frontend/apps/enrollment-mfe/*) hit[enrollment-mfe]=1 ;;
    frontend/apps/shell/*) hit[shell]=1 ;;
    frontend/.prettierrc | frontend/.prettierignore) echo "무시: $f" >&2 ;;
    frontend/*/*) all "$f" ;;            # packages/ 등 앱 밖 폴더
    frontend/*.md) echo "무시: $f" >&2 ;;
    frontend/*) all "$f" ;;              # package.json, package-lock.json, tsconfig.base.json, openapitools.json, 새 루트 파일
  esac
done

out=()
for app in "${ORDER[@]}"; do
  if [[ -n ${hit[$app]:-} ]]; then out+=("\"$app\""); fi
done
(
  IFS=,
  echo "[${out[*]}]"
)
