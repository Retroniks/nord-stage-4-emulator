#!/bin/bash
set -Eeuo pipefail
PROJECT='/Users/sysop/Projects/Nord Stage 4 Emulator'
NAME='NORD_STAGE4_010_LOGIC_AUV2_INSTRUMENT_ACCEPTANCE'
RUNNERS="$PROJECT/Runs/Runner"
REPORTS="$PROJECT/Runs/Reports"
STAMP=$(date '+%Y%m%d-%H%M%S')
REPORT="$REPORTS/${NAME}_${STAMP}_REPORT.txt"
BUILD_LOG="$REPORTS/${NAME}_${STAMP}_BUILD.log"
SELF="$RUNNERS/$NAME.sh"
AU="$HOME/Library/Audio/Plug-Ins/Components/Nord-Stage-4-Intel-AUv2.component"
CLAP="$HOME/Library/Audio/Plug-Ins/CLAP/nord-plugin.clap"
START=$SECONDS; STEP=0; TOTAL=8
mkdir -p "$RUNNERS" "$REPORTS"
exec 3>&1
exec > >(tee -a "$REPORT" "$BUILD_LOG" >&3) 2>&1
printf 'RUNNER=%s\nSTART=%s\nPROJECT=%s\nREPORT=%s\n' "$NAME" "$(date '+%Y-%m-%d %H:%M:%S %z')" "$PROJECT" "$REPORT"
set_tag() {
  local f="$1" idx="$2" actual
  /usr/bin/osascript - "$f" "$idx" <<'AS'
on run argv
  tell application "Finder"
    set label index of (POSIX file (item 1 of argv) as alias) to (item 2 of argv as integer)
  end tell
end run
AS
  actual=$(/usr/bin/osascript - "$f" <<'AS'
on run argv
  tell application "Finder" to return label index of (POSIX file (item 1 of argv) as alias)
end run
AS
)
  [[ "$actual" == "$idx" ]] || { echo "FINDER_LABEL_READBACK=FAIL PATH=$f EXPECTED=$idx GOT=$actual"; return 1; }
  echo "FINDER_LABEL_VERIFIED=$f INDEX=$idx"
}
finish() {
  local rc=$? idx
  trap - EXIT
  if (( rc == 0 )); then idx=6; else idx=2; fi
  if [[ -e "$SELF" ]]; then set_tag "$SELF" "$idx" || rc=1; fi
  if [[ -e "$REPORT" ]]; then set_tag "$REPORT" "$idx" || rc=1; fi
  if (( rc != 0 )); then
    [[ -e "$SELF" ]] && set_tag "$SELF" 2 || true
    [[ -e "$REPORT" ]] && set_tag "$REPORT" 2 || true
    echo 'STATUS=FAIL'
  else
    echo 'STATUS=PASS'
  fi
  echo "EXIT_CODE=$rc"
  echo "ELAPSED_SECONDS=$((SECONDS-START))"
  echo "END=$(date '+%Y-%m-%d %H:%M:%S %z')"
  echo "REPORT=$REPORT"
  echo "BUILD_LOG=$BUILD_LOG"
  /usr/bin/open "$REPORTS" || true
  exit "$rc"
}
trap finish EXIT
trap 'echo INTERRUPTED=YES; exit 130' INT TERM
stage() { STEP=$((STEP+1)); printf '\n[%d/%d | %d%% | %ds] %s\n' "$STEP" "$TOTAL" "$((STEP*100/TOTAL))" "$((SECONDS-START))" "$1"; }
fail() { echo "ERROR=$*"; exit 1; }
ask() {
  local title="$1" prompt="$2" answer
  answer=$(/usr/bin/osascript - "$title" "$prompt" <<'AS'
on run argv
  set heading to item 1 of argv
  set messageText to item 2 of argv
  tell application "System Events"
    activate
    set theDialog to display dialog messageText with title heading buttons {"FAIL", "ABBRECHEN", "PASS"} default button "FAIL" giving up after 1800
    if gave up of theDialog then return "TIMEOUT"
    return button returned of theDialog
  end tell
end run
AS
) || fail "Dialog failed or cancelled: $title"
  echo "USER_TEST_${title// /_}=$answer"
  [[ "$answer" == 'PASS' ]] || fail "User acceptance not passed: $title ($answer)"
}
stage 'Archive runner immediately; verify PURPLE Finder label'
[[ -f "$0" ]] || fail 'Runner source missing'
if [[ "$0" != "$SELF" ]]; then /bin/cp "$0" "$SELF.tmp" && /bin/mv -f "$SELF.tmp" "$SELF"; fi
/bin/chmod +x "$SELF"
set_tag "$SELF" 5
if [[ "$0" == "$HOME/Desktop/"* && "$0" != "$SELF" ]]; then /bin/rm -f -- "$0"; fi
stage 'Inspect exactly installed Nord AU and CLAP; do not touch third-party plugins'
for bundle in "$AU" "$CLAP"; do
  [[ -d "$bundle" ]] || fail "Missing bundle: $bundle"
  /usr/bin/plutil -lint "$bundle/Contents/Info.plist"
  /usr/bin/codesign --verify --verbose=2 "$bundle" || fail "Invalid code signature: $bundle"
done
for bin in "$AU/Contents/MacOS/nord-plugin" "$CLAP/Contents/MacOS/nord-plugin"; do
  [[ -f "$bin" ]] || fail "Missing executable: $bin"
  /usr/bin/lipo -archs "$bin" | /usr/bin/grep -qw x86_64 || fail "Not x86_64: $bin"
done
/usr/bin/python3 - "$AU/Contents/Info.plist" <<'PY'
import plistlib,sys
with open(sys.argv[1],'rb') as f: info=plistlib.load(f)
aus=info.get('AudioComponents',[])
assert any((a.get('type'),a.get('subtype'),a.get('manufacturer'))==('aumu','gWrp','clAd') for a in aus), 'AU triplet incorrect'
print('AU_BUNDLE_ID='+str(info.get('CFBundleIdentifier')))
print('AU_TRIPLET=aumu/gWrp/clAd')
print('AU_DISPLAY_NAME='+str(next(a.get('name') for a in aus if a.get('type')=='aumu')))
PY
stage 'Check Logic Pro installation and version'
LOGIC_APP=$(/usr/bin/mdfind 'kMDItemCFBundleIdentifier == "com.apple.logic10"' | /usr/bin/head -n 1 || true)
if [[ -z "$LOGIC_APP" || ! -d "$LOGIC_APP" ]]; then
  for candidate in '/Applications/Logic Pro.app' '/Applications/Logic Pro X.app'; do
    [[ -d "$candidate" ]] && LOGIC_APP="$candidate" && break
  done
fi
[[ -n "$LOGIC_APP" && -d "$LOGIC_APP" ]] || fail 'Logic Pro app not found'
echo "LOGIC_APP=$LOGIC_APP"
/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$LOGIC_APP/Contents/Info.plist" | /usr/bin/awk '{print "LOGIC_VERSION=" $0}'
stage 'Launch Logic Pro without modifying existing sessions or project files'
/usr/bin/open -a "$LOGIC_APP" || fail 'Logic could not be launched'
echo 'LOGIC_LAUNCH_REQUEST=PASS'
echo 'OTHER_AU_CRASH=PREVIOUS_INVENTORY_CRASH_IN_Accentize_DialogueEnhance2; NOT_NORD_AU'
stage 'User acceptance: AU instrument visible and opens in Logic'
ask 'Instrument anzeigen' 'In Logic eine Software-Instrument-Spur anlegen. Unter „cleveraudio.org“ bzw. „nord-plugin“ das AU-Instrument (aumu/gWrp/clAd) laden. GUI öffnen. Erst wenn Instrument UND GUI sichtbar funktionieren, PASS klicken. Bei Fehler FAIL.'
stage 'User acceptance: MIDI note and audible stereo playback'
ask 'MIDI und Audio' 'Im Logic-Instrument mehrere MIDI-Noten abspielen (ggf. per Bildschirmkeyboard oder MIDI-Region). Hörbarer Stereo-Ton ohne Crash? PASS nur bei tatsächlich gehörtem Ton; andernfalls FAIL.'
stage 'User acceptance: project save, close and reopen'
ask 'Projekt Roundtrip' 'Ein kleines separates TEST-Projekt in Logic speichern, schließen und wieder öffnen. Nord-Instrument, Einstellung und erneute MIDI-Wiedergabe müssen funktionieren. PASS nur nach erfolgreichem Roundtrip.'
stage 'Record verified result boundaries'
echo 'LOGIC_AU_DISCOVERY=USER_VERIFIED_PASS'
echo 'LOGIC_PLUGIN_GUI=USER_VERIFIED_PASS'
echo 'LOGIC_MIDI_AUDIO=USER_VERIFIED_PASS'
echo 'LOGIC_PROJECT_ROUNDTRIP=USER_VERIFIED_PASS'
echo 'AUTOMATED_DAW_AUDIO_CAPTURE=NOT_PERFORMED'
echo 'EXTERNAL_AU_INVENTORY_CRASH=THIRD_PARTY_ACCENTIZE; NOT_TESTED_IN_THIS_RUN'
echo 'NEXT=Inspect plugin naming and actual Logic usability; investigate DSP callback load separately'
