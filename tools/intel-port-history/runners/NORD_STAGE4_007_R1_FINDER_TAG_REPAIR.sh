#!/bin/bash
# Repair and verify Finder labels for Nord Stage 4 RUN 007.
set -Eeuo pipefail
PROJECT="/Users/sysop/Projects/Nord Stage 4 Emulator"
RUNNERS="$PROJECT/Runs/Runner"
REPORTS="$PROJECT/Runs/Reports"
ORIGINAL="$REPORTS/NORD_STAGE4_007_RETRONIKS_FORK_AND_INTEL_BRANCH_PUSH_20261122-042258_REPORT.txt"
ORIGINAL_RUNNER="$RUNNERS/NORD_STAGE4_007_RETRONIKS_FORK_AND_INTEL_BRANCH_PUSH.sh"
NAME="NORD_STAGE4_007_R1_FINDER_TAG_REPAIR"
STAMP="$(date '+%Y%m%d-%H%M%S')"
REPORT="$REPORTS/${NAME}_${STAMP}_REPORT.txt"
SELF="${BASH_SOURCE[0]}"
START="$(date +%s)"
STAGE=0
FINISHED=0
mkdir -p "$RUNNERS" "$REPORTS"
: > "$REPORT"
exec > >(tee -a "$REPORT") 2>&1
label_set_verify() {
  local target="$1" color="$2" value found
  [[ -f "$target" ]] || { echo "ERROR=File missing: $target"; return 1; }
  /usr/bin/osascript - "$target" "$color" <<'APPLESCRIPT'
on run argv
    set targetPath to item 1 of argv
    set labelValue to (item 2 of argv) as integer
    tell application "Finder"
      set theItem to (POSIX file targetPath) as alias
      set label index of theItem to labelValue
      return label index of theItem
    end tell
end run
APPLESCRIPT
  found="$(/usr/bin/osascript - "$target" <<'APPLESCRIPT'
on run argv
    set targetPath to item 1 of argv
    tell application "Finder"
      return label index of ((POSIX file targetPath) as alias)
    end tell
end run
APPLESCRIPT
)"
  [[ "$found" == "$color" ]] || { echo "ERROR=Finder label mismatch expected=$color actual=$found target=$target"; return 1; }
  echo "FINDER_LABEL_VERIFIED=$target INDEX=$found"
}
finish() {
  local code=$?
  trap - EXIT
  set +e
  local saved_runner="$RUNNERS/$(basename "$SELF")"
  if (( code == 0 )); then
    label_set_verify "$saved_runner" 6 || code=1
    label_set_verify "$REPORT" 6 || code=1
  fi
  if (( code == 0 )); then
    echo "STATUS=PASS"
    echo "FINDER_STATUS=GREEN"
  else
    label_set_verify "$REPORT" 2 || true
    label_set_verify "$saved_runner" 2 || true
    echo "STATUS=FAIL"
    echo "FINDER_STATUS=RED"
  fi
  echo "EXIT_CODE=$code"
  echo "ELAPSED_SECONDS=$(($(date +%s)-START))"
  echo "REPORT=$REPORT"
  echo "END=$(date '+%Y-%m-%d %H:%M:%S %z')"
  /usr/bin/open "$REPORTS" || true
  exit "$code"
}

trap finish EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

echo "RUNNER=$NAME"
echo "START=$(date '+%Y-%m-%d %H:%M:%S %z')"
echo "PROJECT=$PROJECT"
echo "REPORT=$REPORT"
echo "[1/4 | 25%] Store runner in project and mark purple"
DEST="$RUNNERS/$(basename "$SELF")"
if [[ "$SELF" != "$DEST" ]]; then
  /bin/cp -p "$SELF" "$DEST"
  /bin/chmod +x "$DEST"
  /bin/rm -- "$SELF"
fi
label_set_verify "$DEST" 5
SELF="$DEST"
echo "[2/4 | 50%] Validate original RUN 007 report and verified success"
[[ -f "$ORIGINAL" ]] || { echo "ERROR=Original report missing"; exit 1; }
/usr/bin/grep -qx 'FORK_BRANCH_PUSH=PASS' "$ORIGINAL"
/usr/bin/grep -qx 'STATUS=PASS' "$ORIGINAL"
/usr/bin/grep -qx 'EXIT_CODE=0' "$ORIGINAL"
/usr/bin/grep -qx 'ALL_REQUIRED_CHECKS=PASS' "$ORIGINAL"
echo "ORIGINAL_RUN_VERIFIED=PASS"
echo "[3/4 | 75%] Apply green Finder label to original report and runner"
label_set_verify "$ORIGINAL" 6
label_set_verify "$ORIGINAL_RUNNER" 6
echo "[4/4 | 100%] Final Finder label readback"
label_set_verify "$ORIGINAL" 6
label_set_verify "$ORIGINAL_RUNNER" 6
echo "ORIGINAL_REPORT_LABEL=GREEN_VERIFIED"
echo "ORIGINAL_RUNNER_LABEL=GREEN_VERIFIED"
