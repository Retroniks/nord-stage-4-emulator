#!/bin/bash
# Nord Stage 4 Emulator – establish verified Retroniks fork and push Intel branch
set -Eeuo pipefail
PROJECT='/Users/sysop/Projects/Nord Stage 4 Emulator'
REPO="$PROJECT/NORD-STAGE-4-REPO"
RUNNERS="$PROJECT/Runs/Runner"
REPORTS="$PROJECT/Runs/Reports"
NAME='NORD_STAGE4_007_RETRONIKS_FORK_AND_INTEL_BRANCH_PUSH'
STAMP="$(date +%Y%m%d-%H%M%S)"
REPORT="$REPORTS/${NAME}_${STAMP}_REPORT.txt"
LOG="$REPORTS/${NAME}_${STAMP}_BUILD.log"
UPSTREAM='https://github.com/ymatrix1/nord-stage-4-emulator.git'
FORK='https://github.com/Retroniks/nord-stage-4-emulator.git'
CURRENT_STEP=0
TOTAL=8
START=$(date +%s)
mkdir -p "$RUNNERS" "$REPORTS"
touch "$REPORT" "$LOG"
exec > >(tee -a "$REPORT" "$LOG") 2>&1
printf 'RUNNER=%s\nSTART=%s\nPROJECT=%s\nREPORT=%s\n' "$NAME" "$(date '+%Y-%m-%d %H:%M:%S %z')" "$PROJECT" "$REPORT"

finder_label() {
  local file="$1" idx="$2" actual
  /usr/bin/osascript - "$file" "$idx" <<'APPLESCRIPT'
on run argv
    set thePath to item 1 of argv
    set theLabel to (item 2 of argv) as integer
    tell application "Finder"
      set label index of (POSIX file thePath as alias) to theLabel
      return label index of (POSIX file thePath as alias)
    end tell
end run
APPLESCRIPT
}
STEP_MSG='' 
step() {
  CURRENT_STEP=$((CURRENT_STEP+1))
  local elapsed=$(( $(date +%s) - START ))
  printf '\n[%d/%d | %d%% | %ds] %s\n' "$CURRENT_STEP" "$TOTAL" "$((CURRENT_STEP*100/TOTAL))" "$elapsed" "$1"
}
finalize() {
  local ec=$?
  trap - EXIT INT TERM
  if [[ -n "${STORED:-}" && -f "${STORED:-}" ]]; then
    if [[ $ec == 0 ]]; then
      if ! finder_label "$STORED" 6 >/dev/null 2>&1; then echo 'ERROR=Unable to apply GREEN Finder label'; ec=1; fi
    fi
    if [[ $ec != 0 ]]; then finder_label "$STORED" 2 >/dev/null 2>&1 || echo 'ERROR=Unable to apply RED Finder label'; fi
  fi
  printf '\nEND=%s\nSTATUS=%s\nFINDER_STATUS=%s\nEXIT_CODE=%s\nELAPSED_SECONDS=%s\nREPORT=%s\nRUNNER_PATH=%s\n' \
    "$(date '+%Y-%m-%d %H:%M:%S %z')" "$([[ $ec == 0 ]] && echo PASS || echo FAIL)" "$([[ $ec == 0 ]] && echo GREEN || echo RED)" "$ec" "$(( $(date +%s) - START ))" "$REPORT" "${STORED:-UNKNOWN}"
  /usr/bin/open "$REPORTS" || true
  exit "$ec"
}
trap finalize EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

step 'Store current runner and mark PURPLE immediately'
SRC="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
STORED="$RUNNERS/$(basename "$0")"
if [[ "$SRC" != "$STORED" ]]; then
  /bin/mv -f "$SRC" "$STORED"
fi
label_seen=$(finder_label "$STORED" 5) || { echo 'ERROR=Unable to apply PURPLE Finder label'; exit 1; }
[[ "$label_seen" == '5' ]] || { echo "ERROR=PURPLE Finder label mismatch: $label_seen"; exit 1; }
echo "RUNNER_STORED=$STORED"
echo 'RUNNER_START_LABEL=PURPLE'

step 'Verify existing local branch, repository and commits'
[[ -d "$REPO/.git" ]] || { echo 'ERROR=Local git checkout missing'; exit 1; }
cd "$REPO"
[[ "$(git branch --show-current)" == 'macos-intel' ]] || { echo "ERROR=Expected macos-intel, got $(git branch --show-current)"; exit 1; }
[[ -z "$(git status --porcelain --untracked-files=no)" ]] || { echo 'ERROR=Working tree has uncommitted tracked changes; refusing push'; git status --short; exit 1; }
echo "HEAD_BEFORE=$(git rev-parse HEAD)"
echo "BRANCH=$(git branch --show-current)"

step 'Check GitHub CLI authentication and destination account type'
command -v gh >/dev/null || { echo 'ERROR=GitHub CLI gh is not installed; cannot securely create fork'; exit 1; }
gh auth status || { echo 'ERROR=gh authentication missing'; exit 1; }
OWNER_TYPE="$(gh api users/Retroniks --jq .type)"
[[ "$OWNER_TYPE" == 'User' || "$OWNER_TYPE" == 'Organization' ]] || { echo "ERROR=Unexpected Retroniks owner type: $OWNER_TYPE"; exit 1; }
LOGIN="$(gh api user --jq .login)"
echo "AUTH_LOGIN=$LOGIN"
echo "FORK_OWNER_TYPE=$OWNER_TYPE"
if [[ "$OWNER_TYPE" == 'User' && "$(printf %s "$LOGIN" | tr "[:upper:]" "[:lower:]")" != 'retroniks' ]]; then
  echo 'ERROR=Authenticated GitHub account is not Retroniks; cannot fork into someone else user account'
  exit 1
fi

step 'Create fork if absent, or verify existing fork parent'
if gh repo view Retroniks/nord-stage-4-emulator --json nameWithOwner >/dev/null 2>&1; then
  echo 'FORK_ALREADY_EXISTS=YES'
else
  if [[ "$OWNER_TYPE" == 'Organization' ]]; then
    gh repo fork ymatrix1/nord-stage-4-emulator --org Retroniks --clone=false
  else
    gh repo fork ymatrix1/nord-stage-4-emulator --clone=false
  fi
  echo 'FORK_CREATED=YES'
fi
PARENT="$(gh api repos/Retroniks/nord-stage-4-emulator --jq '.parent.full_name // ""')"
[[ "$(printf %s "$PARENT" | tr "[:upper:]" "[:lower:]")" == 'ymatrix1/nord-stage-4-emulator' ]] || { echo "ERROR=Destination is not the expected fork; parent=$PARENT"; exit 1; }
echo "FORK_PARENT=$PARENT"

step 'Configure protected upstream and own origin remotes'
for rem in origin upstream; do
  if git remote get-url "$rem" >/dev/null 2>&1; then
    existing="$(git remote get-url "$rem")"
    case "$rem:$existing" in
      origin:*ymatrix1/nord-stage-4-emulator*|origin:*Retroniks/nord-stage-4-emulator*|upstream:*ymatrix1/nord-stage-4-emulator*) : ;;
      *) echo "ERROR=Unexpected remote $rem=$existing"; exit 1 ;;
    esac
  fi
done
if git remote get-url upstream >/dev/null 2>&1; then
  git remote set-url upstream "$UPSTREAM"
else
  git remote add upstream "$UPSTREAM"
fi
if git remote get-url origin >/dev/null 2>&1; then
  git remote set-url origin "$FORK"
else
  git remote add origin "$FORK"
fi
echo "ORIGIN=$(git remote get-url origin)"
echo "UPSTREAM=$(git remote get-url upstream)"

step 'Push the native Intel development branch to verified fork'
# No force-push: reject divergence rather than overwrite someone else's commits.
git push -u origin macos-intel
echo "LOCAL_HEAD=$(git rev-parse HEAD)"

step 'Verify remote branch head matches local commit'
REMOTE_SHA="$(git ls-remote origin refs/heads/macos-intel | awk '{print $1}')"
LOCAL_SHA="$(git rev-parse HEAD)"
[[ "$REMOTE_SHA" == "$LOCAL_SHA" ]] || { echo "ERROR=Remote SHA mismatch local=$LOCAL_SHA remote=$REMOTE_SHA"; exit 1; }
echo "REMOTE_HEAD=$REMOTE_SHA"
echo 'FORK_BRANCH_PUSH=PASS'

step 'Record AUv2 preparation and final handoff'
echo 'AUV2_STRATEGY=CLAP via free-audio/clap-wrapper'
echo 'AUV2_COMPONENT=NOT_BUILT'
echo 'DAW_LOGIC_VALIDATION=NOT_TESTED'
echo 'NEXT=AUv2 wrapper preflight, pinned SDK/CMake build, auval and Logic test'
echo 'ALL_REQUIRED_CHECKS=PASS'
