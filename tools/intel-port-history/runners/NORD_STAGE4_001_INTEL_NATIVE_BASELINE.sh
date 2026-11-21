#!/bin/bash
# Nord Stage 4 Emulator — Native Intel macOS baseline, adapted from MAME workflow.
set -Eeuo pipefail
export LC_ALL=C
PROJECT="$HOME/Projects/Nord Stage 4 Emulator"
REPO="$PROJECT/NORD-STAGE-4-REPO"
RUNS="$PROJECT/Runs"
REPORTS="$RUNS/Reports"
RELEASES="$PROJECT/Releases"
STAMP="$(date '+%Y%m%d-%H%M%S')"
NAME="NORD_STAGE4_001_INTEL_NATIVE_BASELINE_${STAMP}"
REPORT="$REPORTS/${NAME}_REPORT.txt"
BUILDLOG="$REPORTS/${NAME}_BUILD.log"
UPSTREAM="https://github.com/ymatrix1/nord-stage-4-emulator.git"
STEPS=9
STEP=0
START_TS="$(date +%s)"
STATUS=FAIL
EXIT_CODE=1
mkdir -p "$REPORTS" "$RELEASES" "$RUNS/Runner"
# Finder labels: 5 purple / 2 red / 6 green. Errors in AppleEvents are reported, not suppressed.
label_path() {
  local path="$1" idx="$2" kind="${3:-file}"
  /usr/bin/osascript - "$path" "$idx" "$kind" <<'OSA' 2>/dev/null
on run argv
  set thePath to item 1 of argv
  set theIndex to (item 2 of argv) as integer
  set theKind to item 3 of argv
  tell application "Finder"
    if theKind is "folder" then
      set label index of (POSIX file thePath as alias) to theIndex
    else
      set label index of (POSIX file thePath as alias) to theIndex
    end if
  end tell
end run
OSA
}
finish() {
  local rc=$?
  trap - EXIT
  if [ "$rc" -eq 0 ]; then STATUS=OK; EXIT_CODE=0; idx=6; else STATUS=FAIL; EXIT_CODE="$rc"; idx=2; fi
  {
    printf 'END=%s\n' "$(date '+%Y-%m-%d %H:%M:%S %z')"
    printf 'STATUS=%s\nFINDER_STATUS=%s\nEXIT_CODE=%s\n' "$STATUS" "$([ "$rc" -eq 0 ] && echo GREEN || echo RED)" "$EXIT_CODE"
    printf 'ELAPSED_SECONDS=%s\n' "$(( $(date +%s) - START_TS ))"
    printf 'REPORT=%s\nBUILD_LOG=%s\nREPO=%s\n' "$REPORT" "$BUILDLOG" "$REPO"
  } | tee -a "$REPORT"
  label_path "$REPORT" "$idx" file || printf 'FINDER_LABEL=FAILED (Finder automation permission?)\n' | tee -a "$REPORT"
  label_path "$0" "$idx" file || true
  /usr/bin/open "$REPORTS" || true
  exit "$rc"
}
trap finish EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
: > "$REPORT"
: > "$BUILDLOG"
label_path "$0" 5 file || true
label_path "$REPORT" 5 file || true
step() {
  STEP=$((STEP+1))
  local now elapsed remaining eta
  now="$(date +%s)"; elapsed=$((now - START_TS))
  remaining=$((STEPS - STEP))
  eta=unknown
  if [ "$STEP" -gt 1 ]; then eta="$(( elapsed * remaining / (STEP-1) ))s"; fi
  printf '\n[%s/%s | %s%% | %ss | ETA %s] %s\n' "$STEP" "$STEPS" "$((100*STEP/STEPS))" "$elapsed" "$eta" "$1" | tee -a "$REPORT"
}
run() {
  printf 'COMMAND=' >> "$REPORT"; printf '%q ' "$@" >> "$REPORT"; printf '\n' >> "$REPORT"
  "$@" 2>&1 | tee -a "$BUILDLOG"
}
fail() { printf 'ERROR=%s\n' "$*" | tee -a "$REPORT"; exit 1; }
printf 'RUNNER=%s\nSTART=%s\nPROJECT=%s\nUPSTREAM=%s\nREPORT=%s\n' "$NAME" "$(date '+%Y-%m-%d %H:%M:%S %z')" "$PROJECT" "$UPSTREAM" "$REPORT" | tee -a "$REPORT"
step 'Host and Intel architecture'
run uname -a
run sw_vers
[ "$(uname -m)" = "x86_64" ] || fail 'This runner must be executed natively on Intel macOS (x86_64).'
printf 'ARCH=x86_64\n' | tee -a "$REPORT"
step 'Required tools (non-destructive preflight)'
for cmd in git xcrun clang cargo rustc python3 file lipo; do
  command -v "$cmd" >/dev/null 2>&1 || fail "Missing tool: $cmd"
  printf 'TOOL_%s=%s\n' "$cmd" "$(command -v "$cmd")" | tee -a "$REPORT"
done
run xcrun --find clang
run rustc --version
run cargo --version
step 'Free disk capacity'
df -h "$HOME" | tee -a "$REPORT"
FREE_KB=$(df -Pk "$HOME" | awk 'NR==2 {print $4}')
[ "${FREE_KB:-0}" -ge 8388608 ] || fail 'Less than 8 GiB free: avoid a large Rust build.'
step 'Clone/fetch official upstream; local macos-intel branch'
if [ ! -d "$REPO/.git" ]; then
  [ ! -e "$REPO" ] || fail "Target exists without .git: $REPO"
  run git clone "$UPSTREAM" "$REPO"
fi
cd "$REPO"
ACTUAL_REMOTE="$(git remote get-url origin)"
case "$ACTUAL_REMOTE" in "$UPSTREAM"|git@github.com:ymatrix1/nord-stage-4-emulator.git) ;; *) fail "Unrecognized upstream remote: $ACTUAL_REMOTE" ;; esac
if [ -n "$(git status --porcelain)" ]; then
  fail 'Working tree has local modifications; preserving them. Clean or stash before rerunning.'
fi
run git fetch --tags origin
if git show-ref --verify --quiet refs/heads/macos-intel; then
  run git switch macos-intel
else
  run git switch -c macos-intel origin/main
fi
printf 'HEAD=%s\nBRANCH=%s\n' "$(git rev-parse HEAD)" "$(git branch --show-current)" | tee -a "$REPORT"
step 'Toolchain and target availability'
if command -v rustup >/dev/null 2>&1; then
  run rustup target add x86_64-apple-darwin
else
  printf 'RUSTUP=not installed; attempting with existing native Rust target\n' | tee -a "$REPORT"
fi
run rustc -vV
step 'Build CLI (native x86_64)'
run cargo build --release --locked --target x86_64-apple-darwin -p nord-core --bin ns4
step 'CLI executable verification'
BIN="$REPO/target/x86_64-apple-darwin/release/ns4"
[ -x "$BIN" ] || fail "Missing CLI executable: $BIN"
run file "$BIN"
run lipo -archs "$BIN"
[ "$(lipo -archs "$BIN")" = 'x86_64' ] || fail 'CLI is not pure x86_64 Mach-O.'
run "$BIN" info
step 'Build native GUI'
run cargo build --release --locked --target x86_64-apple-darwin -p nord-gui --bin nord-stage4
GUI="$REPO/target/x86_64-apple-darwin/release/nord-stage4"
[ -x "$GUI" ] || fail 'Missing GUI binary.'
run file "$GUI"
[ "$(lipo -archs "$GUI")" = 'x86_64' ] || fail 'GUI is not pure x86_64 Mach-O.'
step 'Build standalone plugin host and bundles'
run cargo build --release --locked --target x86_64-apple-darwin -p nord-plugin --bin nord-plugin-standalone
run cargo xtask bundle nord-plugin --release --locked --target x86_64-apple-darwin
printf 'CLI=%s\nGUI=%s\n' "$BIN" "$GUI" | tee -a "$REPORT"
printf 'NEXT=Inspect plugin bundles, runtime GUI/audio/MIDI, then packaging and host validation.\n' | tee -a "$REPORT"
