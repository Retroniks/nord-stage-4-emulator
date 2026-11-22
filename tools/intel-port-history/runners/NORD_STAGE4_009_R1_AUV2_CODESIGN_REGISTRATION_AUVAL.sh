#!/bin/bash
set -Eeuo pipefail
PROJECT='/Users/sysop/Projects/Nord Stage 4 Emulator'
NAME='NORD_STAGE4_009_R1_AUV2_CODESIGN_REGISTRATION_AUVAL'
RUNNERS="$PROJECT/Runs/Runner"
REPORTS="$PROJECT/Runs/Reports"
RELEASES="$PROJECT/Releases/Intel"
STAMP=$(date '+%Y%m%d-%H%M%S')
REPORT="$REPORTS/${NAME}_${STAMP}_REPORT.txt"
BUILD_LOG="$REPORTS/${NAME}_${STAMP}_BUILD.log"
AUVAL_LOG="$REPORTS/${NAME}_${STAMP}_AUVAL.txt"
SELF="$RUNNERS/$NAME.sh"
START=$SECONDS
STEP=0; TOTAL=9
mkdir -p "$RUNNERS" "$REPORTS" "$PROJECT/Runs/Work/AUv2"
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
  echo "AUVAL_LOG=$AUVAL_LOG"
  /usr/bin/open "$REPORTS" || true
  exit "$rc"
}
trap finish EXIT
trap 'echo "INTERRUPTED=YES"; exit 130' INT TERM
stage() { STEP=$((STEP+1)); echo; printf '[%d/%d | %d%% | %ds] %s\n' "$STEP" "$TOTAL" "$((STEP*100/TOTAL))" "$((SECONDS-START))" "$1"; }
fail() { echo "ERROR=$*"; exit 1; }
sha() { /usr/bin/shasum -a 256 "$1" | /usr/bin/awk '{print $1}'; }
stage 'Store runner in project and verify PURPLE Finder label'
[[ -f "$0" ]] || fail 'Runner source missing'
if [[ "$0" != "$SELF" ]]; then /bin/cp "$0" "$SELF.tmp" && /bin/mv -f "$SELF.tmp" "$SELF"; fi
/bin/chmod +x "$SELF"
set_tag "$SELF" 5
if [[ "$0" == "$HOME/Desktop/"* && "$0" != "$SELF" ]]; then /bin/rm -f -- "$0"; fi
stage 'Validate installed AU and source identity, CLAP runtime and native x86_64'
SRC="$RELEASES/Nord-Stage-4-Intel-AUv2.component"
DST="$HOME/Library/Audio/Plug-Ins/Components/Nord-Stage-4-Intel-AUv2.component"
CLAP="$HOME/Library/Audio/Plug-Ins/CLAP/nord-plugin.clap"
SRC_BIN="$SRC/Contents/MacOS/nord-plugin"
DST_BIN="$DST/Contents/MacOS/nord-plugin"
CLAP_BIN="$CLAP/Contents/MacOS/nord-plugin"
for f in "$SRC_BIN" "$DST_BIN" "$CLAP_BIN"; do [[ -f "$f" ]] || fail "Missing executable: $f"; /usr/bin/lipo -archs "$f" | /usr/bin/grep -qw x86_64 || fail "Not native Intel: $f"; done
[[ "$(sha "$SRC_BIN")" == "$(sha "$DST_BIN")" ]] || fail 'Installed AU binary differs from release, refusing replacement'
/usr/bin/plutil -lint "$DST/Contents/Info.plist" "$CLAP/Contents/Info.plist"
/usr/bin/python3 - "$SRC/Contents/Info.plist" "$DST/Contents/Info.plist" <<'PY'
import plistlib,sys
with open(sys.argv[1],'rb') as f: a=plistlib.load(f)
with open(sys.argv[2],'rb') as f: b=plistlib.load(f)
for k in ('CFBundleIdentifier','CFBundleExecutable','AudioComponents'):
 if a.get(k)!=b.get(k):raise SystemExit('FAIL: Installed plist differs for '+k)
assert any((e.get('type'),e.get('subtype'),e.get('manufacturer'))==('aumu','gWrp','clAd') for e in b.get('AudioComponents',[])), 'AU triplet missing'
print('AU_METADATA_MATCH=PASS')
print('BUNDLE_ID='+str(b.get('CFBundleIdentifier')))
print('PACKAGE_TYPE='+str(b.get('CFBundlePackageType')))
PY
stage 'Record existing signing state and preserve installed AU backup'
/usr/bin/codesign -dv --verbose=2 "$DST" 2>&1 || true
BACKUP="$PROJECT/Runs/Work/AUv2/installed-au-before-009-r1-$STAMP.component"
/usr/bin/ditto "$DST" "$BACKUP"
[[ "$(sha "$BACKUP/Contents/MacOS/nord-plugin")" == "$(sha "$DST_BIN")" ]] || fail 'Backup binary SHA mismatch'
echo "ORIGINAL_AU_BACKUP=$BACKUP"
stage 'Stage identical AU copy for ad-hoc code signing (never alter release copy)'
WORK="$PROJECT/Runs/Work/AUv2/009-r1-$STAMP"
/bin/mkdir -p "$WORK"
CANDIDATE="$WORK/Nord-Stage-4-Intel-AUv2.component"
/usr/bin/ditto "$SRC" "$CANDIDATE"
/usr/bin/codesign --force --sign - --timestamp=none "$CANDIDATE"
/usr/bin/codesign --verify --verbose=2 "$CANDIDATE"
SIGNED_SHA=$(sha "$CANDIDATE/Contents/MacOS/nord-plugin")
echo "SIGNED_EXECUTABLE_SHA256=$SIGNED_SHA"
echo 'ADHOC_CODESIGN=PASS'
stage 'Replace only our verified matching user AU with signed copy'
TARGET_TEMP="$HOME/Library/Audio/Plug-Ins/Components/.Nord-Stage-4-Intel-AUv2-$STAMP.component"
/usr/bin/ditto "$CANDIDATE" "$TARGET_TEMP"
/usr/bin/codesign --verify --verbose=2 "$TARGET_TEMP"
[[ "$(sha "$TARGET_TEMP/Contents/MacOS/nord-plugin")" == "$SIGNED_SHA" ]] || fail 'Signed staging executable mismatch'
# The existing component was verified identical to the release copy above.
/bin/mv "$DST" "$WORK/unsigned-installed.component"
if ! /bin/mv "$TARGET_TEMP" "$DST"; then
  /bin/mv "$WORK/unsigned-installed.component" "$DST" || true
  fail 'Could not install signed component; original restored if possible'
fi
/usr/bin/codesign --verify --verbose=2 "$DST"
echo "SIGNED_COMPONENT=$DST"
stage 'Inspect code-signing trust and Audio Unit registration inventory'
/usr/bin/codesign -dv --verbose=2 "$DST" 2>&1 || true
/usr/bin/codesign --verify --verbose=2 "$CLAP" && echo 'CLAP_CODESIGN=PASS' || echo 'CLAP_CODESIGN=WARNING'
if /usr/bin/pgrep -x 'Logic Pro' >/dev/null 2>&1; then
  echo 'LOGIC_RUNNING=YES: registrar will not be killed; restart Logic after the test if necessary'
else
  /usr/bin/killall AudioComponentRegistrar >/dev/null 2>&1 || true
  echo 'REGISTRAR_REFRESH=REQUESTED'
fi
stage 'Enumerate AU registrations before validation'
AUVAL=$(/usr/bin/xcrun -f auval 2>/dev/null) || fail 'auval not found'
echo "AUVAL=$AUVAL"
/usr/bin/python3 - "$AUVAL" "$REPORTS/${NAME}_${STAMP}_AU_INVENTORY.txt" <<'PY'
import subprocess,sys
try:
 r=subprocess.run([sys.argv[1],'-a'],stdout=subprocess.PIPE,stderr=subprocess.STDOUT,timeout=40,text=True,errors='replace')
 with open(sys.argv[2],'w') as f:f.write(r.stdout)
 print('AU_INVENTORY_EXIT='+str(r.returncode))
 print('AU_EXPECTED_IDENTITY_VISIBLE='+('gWrp' in r.stdout and 'clAd' in r.stdout).__str__().upper())
 print('AU_INVENTORY_LOG='+sys.argv[2])
except subprocess.TimeoutExpired:
 print('AU_INVENTORY_TIMEOUT=YES')
PY
stage 'Validate AUv2 instrument with timeout, retain complete output'
/usr/bin/python3 - "$AUVAL" "$AUVAL_LOG" <<'PY'
import subprocess,sys
cmd=[sys.argv[1],'-v','aumu','gWrp','clAd']
print('AUVAL_COMMAND='+' '.join(cmd),flush=True)
try:
 r=subprocess.run(cmd,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,timeout=120,text=True,errors='replace')
 with open(sys.argv[2],'w') as f:f.write(r.stdout)
 print(r.stdout[-9000:],flush=True)
 print('AUVAL_EXIT_CODE='+str(r.returncode),flush=True)
 if r.returncode:raise SystemExit(r.returncode)
except subprocess.TimeoutExpired as e:
 raw=e.stdout or b''
 if isinstance(raw,bytes):raw=raw.decode('utf-8','replace')
 with open(sys.argv[2],'w') as f:f.write(raw)
 print('AUVAL_TIMEOUT_SECONDS=120',flush=True)
 raise SystemExit(124)
PY
stage 'Record validated AU state and remaining Logic acceptance'
echo 'AUV2_CODESIGN=PASS'
echo 'AUVAL=PASS'
echo 'LOGIC_PRO_INSTRUMENT_TEST=NOT_TESTED'
echo 'NEXT=Open Logic Pro, insert nord-plugin instrument, test MIDI notes/audio/GUI and save/reopen project'
