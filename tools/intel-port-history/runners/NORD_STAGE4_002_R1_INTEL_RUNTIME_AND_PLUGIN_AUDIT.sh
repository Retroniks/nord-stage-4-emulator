#!/bin/bash
# Nord Stage 4 Emulator: corrected Intel runtime audit and runner organization.
set -Eeuo pipefail
export LC_ALL=C
PROJECT="$HOME/Projects/Nord Stage 4 Emulator"
REPO="$PROJECT/NORD-STAGE-4-REPO"
RUNNERS="$PROJECT/Runs/Runner"
REPORTS="$PROJECT/Runs/Reports"
STAMP="$(date '+%Y%m%d-%H%M%S')"
NAME="NORD_STAGE4_002_R1_INTEL_RUNTIME_AND_PLUGIN_AUDIT_${STAMP}"
REPORT="$REPORTS/${NAME}_REPORT.txt"
LOG="$REPORTS/${NAME}_BUILD.log"
GUI_LOG="$REPORTS/${NAME}_GUI.log"
START=$(date +%s)
STEPS=7; STEP=0; STATUS=FAIL
mkdir -p "$RUNNERS" "$REPORTS"
: > "$REPORT"; : > "$LOG"
SELF="$0"
label() {
  /usr/bin/osascript - "$1" "$2" <<'OSA' 2>/dev/null
on run argv
  tell application "Finder"
    set label index of (POSIX file (item 1 of argv) as alias) to ((item 2 of argv) as integer)
  end tell
end run
OSA
}
note() { printf '%s\n' "$*" | tee -a "$REPORT"; }
finish() {
  local rc=$?; trap - EXIT
  local color=RED idx=2
  if [ "$rc" -eq 0 ]; then color=GREEN; idx=6; STATUS=OK; fi
  printf '\nEND=%s\nSTATUS=%s\nFINDER_STATUS=%s\nEXIT_CODE=%s\nELAPSED_SECONDS=%s\nREPORT=%s\nBUILD_LOG=%s\nRUNNER_PATH=%s\n' "$(date '+%Y-%m-%d %H:%M:%S %z')" "$STATUS" "$color" "$rc" "$(($(date +%s)-START))" "$REPORT" "$LOG" "$SELF" | tee -a "$REPORT"
  label "$REPORT" "$idx" || note 'REPORT_FINDER_LABEL=FAILED'
  [ -f "$SELF" ] && label "$SELF" "$idx" || true
  /usr/bin/open "$REPORTS" || true
  exit "$rc"
}
trap finish EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
fail() { note "ERROR=$*"; exit 1; }
step() { STEP=$((STEP+1)); local elapsed=$(( $(date +%s)-START )); note "[$STEP/$STEPS | $((STEP*100/STEPS))% | ${elapsed}s] $1"; }
run() { printf 'COMMAND=' >> "$REPORT"; printf '%q ' "$@" >> "$REPORT"; printf '\n' >> "$REPORT"; "$@" >> "$LOG" 2>&1 || { tail -n 35 "$LOG" | tee -a "$REPORT"; fail "Command failed: $1"; }; }
note "RUNNER=$NAME"
note "START=$(date '+%Y-%m-%d %H:%M:%S %z')"
note "PROJECT=$PROJECT"
note "REPORT=$REPORT"
step 'Store project runners in Runs/Runner'
# Move only known Nord Stage 4 runner scripts from the Desktop. Never overwrite files.
for src in "$HOME"/Desktop/NORD_STAGE4_*.sh; do
  [ -f "$src" ] || continue
  dest="$RUNNERS/$(basename "$src")"
  if [ -e "$dest" ]; then note "RUNNER_ALREADY_STORED=$dest"; continue; fi
  if /bin/mv -n "$src" "$dest"; then note "RUNNER_MOVED=$dest"; fi
done
# If this script was launched elsewhere, keep an exact copy in Runs/Runner.
if [ -f "$0" ]; then
  dest="$RUNNERS/$(basename "$0")"
  if [ "$0" != "$dest" ] && [ ! -e "$dest" ]; then /bin/cp -p "$0" "$dest"; fi
  if [ -f "$dest" ]; then SELF="$dest"; note "RUNNER_STORED=$SELF"; fi
fi
label "$SELF" 5 || true
label "$REPORT" 5 || true
step 'Intel host and checkout preflight'
[ "$(uname -s)" = Darwin ] && [ "$(uname -m)" = x86_64 ] || fail 'Requires native Intel macOS.'
[ -d "$REPO/.git" ] || fail "Missing repository: $REPO"
cd "$REPO"
note "HEAD=$(git rev-parse HEAD)"
note "BRANCH=$(git branch --show-current)"
[ "$(git branch --show-current)" = macos-intel ] || fail 'Expected macos-intel branch.'
step 'Verify three native executables'
R="$REPO/target/x86_64-apple-darwin/release"
for bin in ns4 nord-stage4 nord-plugin-standalone; do
  [ -x "$R/$bin" ] || fail "Missing executable: $R/$bin"
  archs="$(/usr/bin/lipo -archs "$R/$bin" 2>/dev/null)" || fail "Invalid Mach-O: $bin"
  note "EXECUTABLE_${bin}=$R/$bin"
  note "ARCH_${bin}=$archs"
  [ "$archs" = x86_64 ] || fail "Unexpected architecture: $bin ($archs)"
done
step 'CLI runtime smoke test'
run "$R/ns4" info
note 'CLI_RUNTIME=PASS'
step 'Discover actual cargo-xtask bundle output and validate both plugin bundles'
# nih-plug xtask normally emits bundles in target/bundled/, not target/<triple>/release/.
# Check all target output roots to avoid assumptions across crate versions.
found_clap=0; found_vst3=0
for kind in clap vst3; do
  match=''
  for root in "$REPO/target/bundled" "$REPO/target/x86_64-apple-darwin/bundled" "$R"; do
    candidate="$root/nord-plugin.$kind"
    if [ -d "$candidate" ]; then match="$candidate"; break; fi
  done
  if [ -z "$match" ]; then
    while IFS= read -r -d '' candidate; do
      [ -d "$candidate" ] || continue
      match="$candidate"; break
    done < <(/usr/bin/find "$REPO/target" -type d -name "nord-plugin.$kind" -print0 -prune 2>>"$LOG")
  fi
  [ -n "$match" ] || fail "Missing $kind bundle anywhere under target/; inspect 001 build log."
  note "BUNDLE_${kind}=$match"
  module="$match/Contents/MacOS/nord-plugin"
  [ -f "$module" ] || fail "Missing plugin module: $module"
  archs="$(/usr/bin/lipo -archs "$module" 2>/dev/null)" || fail "Invalid Mach-O: $module"
  note "BUNDLE_ARCH_${kind}=$archs"
  case " $archs " in *' x86_64 '*) ;; *) fail "Plugin is not Intel: $module" ;; esac
  [ -f "$match/Contents/Info.plist" ] || fail "Missing Info.plist: $match"
  run /usr/bin/plutil -lint "$match/Contents/Info.plist"
  if [ "$kind" = clap ]; then CLAP_MODULE="$module"; found_clap=1; else VST3_MODULE="$module"; found_vst3=1; fi
done
[ "$found_clap" = 1 ] && [ "$found_vst3" = 1 ] || fail 'Incomplete plugin bundles.'
step 'Verify plugin exports'
for spec in "$CLAP_MODULE:clap_entry" "$VST3_MODULE:GetPluginFactory"; do
  module="${spec%:*}"; symbol="${spec##*:}"
  note "CHECK_SYMBOL=$symbol MODULE=$module"
  if ! /usr/bin/nm -gU "$module" 2>>"$LOG" | /usr/bin/grep -Eq "[[:space:]]_?${symbol}$"; then
    fail "Missing export: $symbol ($module)"
  fi
  note "EXPORT_${symbol}=PASS"
done
step 'GUI launch and bounded process-liveness test'
: > "$GUI_LOG"
"$R/nord-stage4" >"$GUI_LOG" 2>&1 &
pid=$!
note "GUI_PID=$pid GUI_LOG=$GUI_LOG"
sleep 6
if kill -0 "$pid" 2>/dev/null; then
  note 'GUI_PROCESS_LIVENESS=PASS'
  kill "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
else
  set +e; wait "$pid"; rc=$?; set -e
  note "GUI_PROCESS_LIVENESS=FAIL EARLY_EXIT=$rc"
  tail -n 35 "$GUI_LOG" | tee -a "$REPORT"
  fail 'GUI exited during process-liveness smoke test.'
fi
note 'CLI_RUNTIME=PASS'
note 'PLUGIN_BUNDLE_ARCH=PASS'
note 'PLUGIN_EXPORTS=PASS'
note 'AUDIO_OUTPUT=NOT_TESTED'
note 'MIDI_INPUT=NOT_TESTED'
note 'DAW_PLUGIN_LOADING=NOT_TESTED'
note 'NEXT=Interactive GUI/audio/MIDI acceptance; Intel release packaging and DAW validation.'
