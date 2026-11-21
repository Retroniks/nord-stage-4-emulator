#!/bin/bash
# Nord Stage 4: Intel runtime smoke + plugin structural validation. No install or repo modification.
set -Eeuo pipefail
export LC_ALL=C
PROJECT="$HOME/Projects/Nord Stage 4 Emulator"
REPO="$PROJECT/NORD-STAGE-4-REPO"
REPORTS="$PROJECT/Runs/Reports"
STAMP="$(date '+%Y%m%d-%H%M%S')"
NAME="NORD_STAGE4_002_INTEL_RUNTIME_AND_PLUGIN_AUDIT_${STAMP}"
REPORT="$REPORTS/${NAME}_REPORT.txt"
LOG="$REPORTS/${NAME}_BUILD.log"
START=$(date +%s)
STEPS=7; STEP=0; STATUS=FAIL
mkdir -p "$REPORTS"
: > "$REPORT"; : > "$LOG"
label() {
  /usr/bin/osascript - "$1" "$2" <<'OSA' 2>/dev/null
on run argv
  tell application "Finder"
    set label index of (POSIX file (item 1 of argv) as alias) to ((item 2 of argv) as integer)
  end tell
end run
OSA
}
finish() {
  local rc=$?; trap - EXIT
  local color=RED idx=2
  if [ "$rc" -eq 0 ]; then color=GREEN; idx=6; STATUS=OK; fi
  printf '\nEND=%s\nSTATUS=%s\nFINDER_STATUS=%s\nEXIT_CODE=%s\nELAPSED_SECONDS=%s\nREPORT=%s\nBUILD_LOG=%s\n' "$(date '+%Y-%m-%d %H:%M:%S %z')" "$STATUS" "$color" "$rc" "$(($(date +%s)-START))" "$REPORT" "$LOG" | tee -a "$REPORT"
  if ! label "$REPORT" "$idx"; then printf 'REPORT_FINDER_LABEL=FAILED\n' | tee -a "$REPORT"; fi
  label "$0" "$idx" || true
  /usr/bin/open "$REPORTS" || true
  exit "$rc"
}
trap finish EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
label "$0" 5 || true
label "$REPORT" 5 || true
note() { printf '%s\n' "$*" | tee -a "$REPORT"; }
step() {
 STEP=$((STEP+1)); local elapsed=$(($(date +%s)-START))
 note "[$STEP/$STEPS | $((STEP*100/STEPS))% | ${elapsed}s | ETA $((elapsed*(STEPS-STEP)/(STEP>1?STEP-1:1)))s] $1"
}
run() { printf 'COMMAND=' >> "$REPORT"; printf '%q ' "$@" >> "$REPORT"; printf '\n' >> "$REPORT"; "$@" 2>&1 | tee -a "$LOG"; }
fail() { note "ERROR=$*"; exit 1; }
note "RUNNER=$NAME"
note "START=$(date '+%Y-%m-%d %H:%M:%S %z')"
note "PROJECT=$PROJECT"
note "REPORT=$REPORT"
step 'Intel host and checkout preflight'
[ "$(uname -s)" = Darwin ] && [ "$(uname -m)" = x86_64 ] || fail 'Run on native Intel macOS.'
[ -d "$REPO/.git" ] || fail "Missing repo: $REPO"
cd "$REPO"
note "HEAD=$(git rev-parse HEAD)"
note "BRANCH=$(git branch --show-current)"
[ "$(git branch --show-current)" = macos-intel ] || fail 'Expected macos-intel branch.'
step 'Locate native release executables'
R="$REPO/target/x86_64-apple-darwin/release"
for bin in ns4 nord-stage4 nord-plugin-standalone; do
  [ -x "$R/$bin" ] || fail "Missing executable: $R/$bin"
  archs="$(/usr/bin/lipo -archs "$R/$bin" 2>/dev/null)" || fail "Invalid Mach-O: $bin"
  note "EXECUTABLE_${bin}=$R/$bin"
  note "ARCH_${bin}=$archs"
  [ "$archs" = x86_64 ] || fail "Not pure Intel: $bin"
done
step 'CLI runtime smoke test'
run "$R/ns4" info
step 'Locate and validate CLAP/VST3 bundles'
found_clap=0; found_vst3=0
while IFS= read -r -d '' bundle; do
  case "$bundle" in *.clap) found_clap=1 ;; *.vst3) found_vst3=1 ;; esac
  note "BUNDLE=$bundle"
  module="$bundle/Contents/MacOS/nord-plugin"
  [ -f "$module" ] || fail "Missing Mach-O module: $module"
  archs="$(/usr/bin/lipo -archs "$module" 2>/dev/null)" || fail "Invalid module: $module"
  note "BUNDLE_ARCH=$archs"
  [ "$archs" = x86_64 ] || fail "Non-Intel plugin module: $module"
  [ -f "$bundle/Contents/Info.plist" ] || fail "Missing Info.plist: $bundle"
  /usr/bin/plutil -lint "$bundle/Contents/Info.plist" 2>&1 | tee -a "$LOG"
done < <(/usr/bin/find "$R" -type d \( -name 'nord-plugin.clap' -o -name 'nord-plugin.vst3' \) -print0 -prune)
[ "$found_clap" -eq 1 ] && [ "$found_vst3" -eq 1 ] || fail "Missing CLAP or VST3 bundle in $R"
step 'Inspect plugin exported entry symbols'
while IFS= read -r -d '' module; do
  case "$module" in
    *.clap/Contents/MacOS/nord-plugin) symbol=clap_entry ;;
    *.vst3/Contents/MacOS/nord-plugin) symbol=GetPluginFactory ;;
    *) continue ;;
  esac
  note "CHECK_SYMBOL=$symbol MODULE=$module"
  /usr/bin/nm -gU "$module" 2>>"$LOG" | grep -Eq "(^|[[:space:]_])_?${symbol}$" || fail "Missing export $symbol in $module"
done < <(/usr/bin/find "$R" -type f -path '*/nord-plugin.*/Contents/MacOS/nord-plugin' -print0)
step 'Native GUI launch and process-liveness smoke test'
GUI_LOG="$REPORTS/${NAME}_GUI.log"
: > "$GUI_LOG"
"$R/nord-stage4" >"$GUI_LOG" 2>&1 &
pid=$!
note "GUI_PID=$pid GUI_LOG=$GUI_LOG"
sleep 6
if kill -0 "$pid" 2>/dev/null; then
  note 'GUI_LAUNCH=PROCESS_ALIVE_AFTER_6S'
  kill "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
else
  set +e; wait "$pid"; rc=$?; set -e
  note "GUI_LAUNCH=EXITED_EARLY EXIT_CODE=$rc"
  tail -n 35 "$GUI_LOG" | tee -a "$REPORT"
  fail 'GUI stopped before 6-second runtime smoke test.'
fi
step 'Record follow-up host tests'
note 'CLI_RUNTIME=PASS'
note 'PLUGIN_BUNDLE_ARCH=PASS'
note 'GUI_PROCESS_LIVENESS=PASS'
note 'AUDIO_OUTPUT=NOT_TESTED'
note 'MIDI_INPUT=NOT_TESTED'
note 'DAW_PLUGIN_LOADING=NOT_TESTED'
note 'NEXT=Manual GUI/audio/MIDI acceptance; then package Intel release and validate DAW hosts.'
