#!/bin/bash
set -Eeuo pipefail

NAME="NORD_STAGE4_006_PACKAGED_INTEL_RUNTIME_AND_MIDI_INVENTORY"
PROJECT="/Users/sysop/Projects/Nord Stage 4 Emulator"
RUNNERS="$PROJECT/Runs/Runner"
REPORTS="$PROJECT/Runs/Reports"
RELEASES="$PROJECT/Releases/Intel"
STAMP="$(date '+%Y%m%d-%H%M%S')"
BASE="${NAME}_${STAMP}"
REPORT="$REPORTS/${BASE}_REPORT.txt"
LOG="$REPORTS/${BASE}_BUILD.log"
WORK="$PROJECT/Runs/Work/$BASE"
DMG="$RELEASES/nord-stage-4-emulator-v0.1.1-dev-macos-x86_64.dmg"
SELF="${BASH_SOURCE[0]}"
START=$(date +%s)
STEP=0
TOTAL=8
MOUNTED=0
FINISHED=0
mkdir -p "$RUNNERS" "$REPORTS" "$WORK"
: > "$REPORT"; : > "$LOG"
exec > >(tee -a "$REPORT" "$LOG") 2>&1
printf 'RUNNER=%s\nSTART=%s\nPROJECT=%s\nREPORT=%s\n' "$NAME" "$(date '+%Y-%m-%d %H:%M:%S %z')" "$PROJECT" "$REPORT"

finish() {
  local rc=$?; trap - EXIT ERR INT TERM
  if [ "$MOUNTED" -eq 1 ]; then
    /usr/bin/hdiutil detach "$WORK/mount" -quiet || { echo 'ERROR=DMG detach failed'; rc=1; }
  fi
  if [ "$rc" -eq 0 ] && [ "$FINISHED" -eq 1 ]; then
    echo 'STATUS=PASS'; echo 'FINDER_STATUS=GREEN'
    TAG='Green'
  else
    echo 'STATUS=FAIL'; echo 'FINDER_STATUS=RED'
    TAG='Red'
    [ "$rc" -ne 0 ] || rc=1
  fi
  echo "EXIT_CODE=$rc"
  echo "ELAPSED_SECONDS=$(($(date +%s)-START))"
  echo "REPORT=$REPORT"
  echo "BUILD_LOG=$LOG"
  echo "RUNNER_PATH=$RUNNERS/$(basename "$SELF")"
  /usr/bin/osascript - "$REPORT" "$RUNNERS/$(basename "$SELF")" "$TAG" <<'APPLESCRIPT' >/dev/null 2>&1 || true
on run argv
  tell application "Finder"
    set colorName to item 3 of argv
    if colorName is "Green" then
      set label index of (POSIX file (item 1 of argv) as alias) to 6
      set label index of (POSIX file (item 2 of argv) as alias) to 6
    else
      set label index of (POSIX file (item 1 of argv) as alias) to 2
      set label index of (POSIX file (item 2 of argv) as alias) to 2
    end if
  end tell
end run
APPLESCRIPT
  /usr/bin/open "$REPORTS" >/dev/null 2>&1 || true
  exit "$rc"
}
trap finish EXIT
trap 'echo "ERROR=Command failed near line $LINENO"' ERR
trap 'exit 130' INT
trap 'exit 143' TERM
step() {
  STEP=$((STEP+1))
  local pct=$((STEP*100/TOTAL))
  local elapsed=$(($(date +%s)-START))
  printf '\n[%d/%d | %d%% | %ds] %s\n' "$STEP" "$TOTAL" "$pct" "$elapsed" "$1"
}
require() { command -v "$1" >/dev/null 2>&1 || { echo "ERROR=Missing command $1"; exit 1; }; }

step 'Move runner to project Runner folder'
TARGET="$RUNNERS/$(basename "$SELF")"
if [ "$SELF" != "$TARGET" ]; then
  cp -p "$SELF" "$TARGET"
  chmod +x "$TARGET"
  if [[ "$SELF" == "$HOME/Desktop/"* ]]; then rm -f "$SELF"; fi
fi
echo "RUNNER_STORED=$TARGET"

step 'Check native host, release artifacts, required tools'
[ "$(uname -m)" = x86_64 ] || { echo 'ERROR=Host is not Intel'; exit 1; }
for cmd in hdiutil file lipo sips swift osascript open; do require "$cmd"; done
[ -s "$DMG" ] || { echo "ERROR=Missing DMG $DMG"; exit 1; }
/usr/bin/hdiutil verify "$DMG" >/dev/null
echo 'DMG_VERIFY=PASS'

step 'Mount released DMG read-only'
mkdir -p "$WORK/mount"
/usr/bin/hdiutil attach -readonly -nobrowse -mountpoint "$WORK/mount" "$DMG" >/dev/null
MOUNTED=1
APP="$WORK/mount/Nord Stage 4.app"
[ -d "$APP" ] || { echo "ERROR=Missing app in DMG: $APP"; ls -la "$WORK/mount"; exit 1; }
BIN="$APP/Contents/MacOS/nord-stage4"
[ -x "$BIN" ] || { echo "ERROR=Missing executable: $BIN"; exit 1; }
ARCH="$(/usr/bin/lipo -archs "$BIN")"
[ "$ARCH" = x86_64 ] || { echo "ERROR=Wrong app architecture: $ARCH"; exit 1; }
echo "DMG_APP_ARCH=$ARCH"

step 'Perform shipped-app GUI rendering with screenshot'
PNG="$REPORTS/${BASE}_GUI.png"
"$BIN" --screenshot "$PNG" > "$WORK/gui.log" 2>&1 || { cat "$WORK/gui.log"; echo 'ERROR=Packaged GUI screenshot failed'; exit 1; }
[ -s "$PNG" ] || { echo 'ERROR=GUI PNG is missing or empty'; exit 1; }
/usr/bin/sips -g pixelWidth -g pixelHeight "$PNG"
/usr/bin/file "$PNG"
echo 'PACKAGED_GUI_RENDER=PASS'
echo "GUI_SCREENSHOT=$PNG"

step 'Exercise real CoreAudio callback from shipped app (3 seconds; audible)'
"$BIN" --audio-probe 3 --keys 3 --layers 3 > "$WORK/audio.log" 2>&1 || { cat "$WORK/audio.log"; echo 'ERROR=Packaged CoreAudio callback failed'; exit 1; }
cat "$WORK/audio.log"
echo 'PACKAGED_COREAUDIO_CALLBACK=PASS'

step 'Enumerate CoreMIDI source endpoints (inventory, not an input-play test)'
cat > "$WORK/midi_sources.swift" <<'SWIFT'
import Foundation
import CoreMIDI
let count = MIDIGetNumberOfSources()
print("COREMIDI_SOURCE_COUNT=\(count)")
for i in 0..<count {
  let endpoint = MIDIGetSource(i)
  var name: Unmanaged<CFString>?
  let status = MIDIObjectGetStringProperty(endpoint, kMIDIPropertyDisplayName, &name)
  if status == noErr, let n = name?.takeRetainedValue() {
    print("COREMIDI_SOURCE_\(i)=\(n)")
  } else {
    print("COREMIDI_SOURCE_\(i)=<unnamed status \(status)>")
  }
}
SWIFT
/usr/bin/swift "$WORK/midi_sources.swift" 2>&1 | tee "$REPORTS/${BASE}_MIDI.txt"
echo 'MIDI_SOURCE_ENUMERATION=PASS'
echo 'MIDI_NOTE_INPUT=NOT_TESTED'

step 'Verify release PKG and checksum sidecars remain intact'
PKG="$RELEASES/nord-stage-4-emulator-v0.1.1-dev-macos-x86_64.pkg"
[ -s "$PKG" ] || { echo 'ERROR=Missing released PKG'; exit 1; }
/usr/sbin/pkgutil --check-signature "$PKG" > "$WORK/pkg-signature.log" 2>&1 || true
/usr/bin/xar -tf "$PKG" > "$WORK/pkg-contents.txt"
grep -qx 'Payload' "$WORK/pkg-contents.txt" || { echo 'ERROR=Missing PKG payload'; exit 1; }
for f in "$DMG" "$PKG"; do
  [ -f "$f.sha256" ] || { echo "ERROR=Missing SHA sidecar for $f"; exit 1; }
  ( cd "$RELEASES" && /usr/bin/shasum -a 256 -c "$(basename "$f.sha256")" ) || exit 1
done
echo 'RELEASE_SHA256=PASS'

step 'Record exact completion boundaries'
echo 'MIDI_HARDWARE_INPUT=NOT_TESTED'
echo 'DAW_PLUGIN_LOADING=NOT_TESTED'
echo 'AU_PLUGIN=NOT_IMPLEMENTED'
echo 'NEXT=Live MIDI input test and actual CLAP/VST3 host loading; AUv2 development'
FINISHED=1
