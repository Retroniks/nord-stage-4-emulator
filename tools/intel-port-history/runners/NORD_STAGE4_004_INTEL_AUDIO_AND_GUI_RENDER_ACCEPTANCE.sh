#!/bin/bash
set -Eeuo pipefail
PROJECT='/Users/sysop/Projects/Nord Stage 4 Emulator'
REPO="$PROJECT/NORD-STAGE-4-REPO"
RUNNERS="$PROJECT/Runs/Runner"
REPORTS="$PROJECT/Runs/Reports"
TARGET="$REPO/target/x86_64-apple-darwin/release"
STAMP="$(date +%Y%m%d-%H%M%S)"
NAME='NORD_STAGE4_004_INTEL_AUDIO_AND_GUI_RENDER_ACCEPTANCE'
REPORT="$REPORTS/${NAME}_${STAMP}_REPORT.txt"
LOG="$REPORTS/${NAME}_${STAMP}_BUILD.log"
SCREEN="$REPORTS/${NAME}_${STAMP}_GUI.png"
START_EPOCH="$(date +%s)"
STEP=0
TOTAL=7
STATUS=FAIL
mkdir -p "$RUNNERS" "$REPORTS"
exec 3>&1
exec >> "$LOG" 2>&1
finish(){
 local ec=$?; trap - EXIT
 if [ "$ec" -eq 0 ]; then STATUS=OK; else STATUS=FAIL; fi
 {
  printf 'END=%s\n' "$(date '+%F %T %z')"
  printf 'STATUS=%s\n' "$STATUS"
  if [ "$ec" -eq 0 ]; then echo 'FINDER_STATUS=GREEN'; else echo 'FINDER_STATUS=RED'; fi
  printf 'EXIT_CODE=%d\nELAPSED_SECONDS=%d\nREPORT=%s\nBUILD_LOG=%s\n' "$ec" "$(( $(date +%s)-START_EPOCH ))" "$REPORT" "$LOG"
 } | tee -a "$REPORT" >&3
 # Finder: always open the actual report directory, including on failure.
 /usr/bin/open "$REPORTS" >/dev/null 2>&1 || true
 # Apply Finder tag using Finder's native labels; user can inspect even when osascript access blocked.
 local color='red'; [ "$ec" -eq 0 ] && color='green'
 /usr/bin/osascript - "$REPORT" "$color" <<'OSA' >/dev/null 2>&1 || true
on run argv
 set p to item 1 of argv
 set c to item 2 of argv
 tell application "Finder"
  set f to POSIX file p as alias
  if c is "green" then
   set label index of f to 6
  else
   set label index of f to 2
  end if
 end tell
end run
OSA
 exit "$ec"
}
trap finish EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
note(){ printf '%s\n' "$*" | tee -a "$REPORT" >&3; }
step(){ STEP=$((STEP+1)); local elapsed=$(( $(date +%s)-START_EPOCH )); local percent=$(( STEP*100/TOTAL )); note "[$STEP/$TOTAL | ${percent}% | ${elapsed}s] $*"; }
run(){ note "COMMAND=$(printf '%q ' "$@")"; "$@"; }
note "RUNNER=${NAME}_${STAMP}"
note "START=$(date '+%F %T %z')"
note "PROJECT=$PROJECT"
note "REPORT=$REPORT"
step 'Archive all project runners in Runs/Runner'
for f in "$HOME"/Desktop/NORD_STAGE4_*.sh; do
 [ -f "$f" ] || continue
 dest="$RUNNERS/$(basename "$f")"
 if [ "$f" != "$dest" ]; then
  if [ -e "$dest" ] && ! cmp -s "$f" "$dest"; then note "ERROR=Runner name collision: $dest"; exit 1; fi
  mv -f "$f" "$dest"
  note "RUNNER_MOVED=$dest"
 fi
done
step 'Native Intel host and executable validation'
[ "$(uname -m)" = x86_64 ] || { note 'ERROR=Host is not x86_64'; exit 1; }
[ -d "$REPO/.git" ] || { note 'ERROR=Missing repository'; exit 1; }
[ "$(git -C "$REPO" branch --show-current)" = macos-intel ] || { note 'ERROR=Unexpected branch'; exit 1; }
for app in ns4 nord-stage4 nord-plugin-standalone; do
 [ -x "$TARGET/$app" ] || { note "ERROR=Missing executable $app"; exit 1; }
 [[ "$(lipo -archs "$TARGET/$app")" == *x86_64* ]] || { note "ERROR=Wrong architecture $app"; exit 1; }
 note "ARCH_${app}=x86_64"
done
step 'Confirm prior Intel package commit and clean repository'
note "HEAD=$(git -C "$REPO" rev-parse HEAD)"
if [ -n "$(git -C "$REPO" status --porcelain --untracked-files=no)" ]; then
 note 'ERROR=Tracked modifications present; preserving the repository'
 git -C "$REPO" status --short
 exit 1
fi
step 'CLI runtime smoke test'
run "$TARGET/ns4" info
note 'CLI_RUNTIME=PASS'
step 'Native CoreAudio callback probe (5 seconds, makes sound)'
note 'AUDIO_PROBE_SECONDS=5'
run "$TARGET/nord-stage4" --audio-probe 5 --keys 3 --layers 3
note 'COREAUDIO_CALLBACK=PASS'
step 'Off-screen native GUI render and PNG screenshot (max 20s)'
run "$TARGET/nord-stage4" --screenshot "$SCREEN"
[ -s "$SCREEN" ] || { note 'ERROR=Screenshot missing or empty'; exit 1; }
run /usr/bin/sips -g pixelWidth -g pixelHeight "$SCREEN"
note "GUI_SCREENSHOT=$SCREEN"
note 'GUI_RENDER=PASS'
step 'Record validation boundary and handoff'
note 'MIDI_INPUT=NOT_TESTED'
note 'DAW_PLUGIN_LOADING=NOT_TESTED'
note 'DMG_PKG_INSTALLERS=NOT_BUILT'
note 'NEXT=Validate MIDI hardware and add native Intel DMG/PKG packaging'
