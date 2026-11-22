#!/bin/bash
set -Eeuo pipefail
PROJECT='/Users/sysop/Projects/Nord Stage 4 Emulator'
NAME='NORD_STAGE4_009_AUV2_USER_INSTALL_AND_AUVAL'
RUNNERS="$PROJECT/Runs/Runner"
REPORTS="$PROJECT/Runs/Reports"
RELEASES="$PROJECT/Releases/Intel"
REPO="$PROJECT/NORD-STAGE-4-REPO"
STAMP=$(date '+%Y%m%d-%H%M%S')
REPORT="$REPORTS/${NAME}_${STAMP}_REPORT.txt"
LOG="$REPORTS/${NAME}_${STAMP}_BUILD.log"
SELF="$RUNNERS/$NAME.sh"
STEP=0; TOTAL=9
mkdir -p "$RUNNERS" "$REPORTS"
exec 3>&1
exec > >(tee -a "$REPORT" "$LOG" >&3) 2>&1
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
  [[ "$actual" == "$idx" ]] || { echo "FINDER_LABEL_READBACK_FAIL=$f EXPECTED=$idx ACTUAL=$actual"; return 1; }
  echo "FINDER_LABEL_VERIFIED=$f INDEX=$idx"
}
finish() {
  local rc=$? idx
  trap - EXIT
  (( rc == 0 )) && idx=6 || idx=2
  set_tag "$SELF" "$idx" || rc=1
  set_tag "$REPORT" "$idx" || rc=1
  if (( rc )); then
    set_tag "$SELF" 2 || true
    set_tag "$REPORT" 2 || true
    echo 'STATUS=FAIL'
  else
    echo 'STATUS=PASS'
  fi
  echo "EXIT_CODE=$rc"
  echo "END=$(date '+%Y-%m-%d %H:%M:%S %z')"
  echo "REPORT=$REPORT"
  /usr/bin/open "$REPORTS" || true
  exit "$rc"
}
trap finish EXIT
trap 'echo "INTERRUPTED=YES"; exit 130' INT TERM
stage() { STEP=$((STEP+1)); echo; printf '[%s/%s | %s%%] %s\n' "$STEP" "$TOTAL" "$((STEP*100/TOTAL))" "$1"; }
fail() { echo "ERROR=$*"; exit 1; }
sha_equal() {
  local a="$1" b="$2" h1 h2
  h1=$(/usr/bin/shasum -a 256 "$a" | /usr/bin/awk '{print $1}')
  h2=$(/usr/bin/shasum -a 256 "$b" | /usr/bin/awk '{print $1}')
  [[ "$h1" == "$h2" ]]
}
stage 'Archive runner and verify PURPLE Finder label'
[[ -f "$0" ]] || fail 'Missing runner source'
if [[ "$0" != "$SELF" ]]; then /bin/cp "$0" "$SELF.tmp" && /bin/mv -f "$SELF.tmp" "$SELF"; fi
/bin/chmod +x "$SELF"
set_tag "$SELF" 5
if [[ "$0" == "$HOME/Desktop/"* && "$0" != "$SELF" ]]; then /bin/rm -f -- "$0"; fi
stage 'Verify Intel host, staged AUv2 binary and source CLAP'
[[ $(uname -m) == x86_64 ]] || fail 'Intel macOS required'
AU="$RELEASES/Nord-Stage-4-Intel-AUv2.component"
CLAP="$REPO/target/bundled/nord-plugin.clap"
AU_BINARY="$AU/Contents/MacOS/nord-plugin"
CLAP_BINARY="$CLAP/Contents/MacOS/nord-plugin"
[[ -f "$AU_BINARY" && -f "$CLAP_BINARY" ]] || fail 'Missing AUv2 or CLAP binary'
for f in "$AU_BINARY" "$CLAP_BINARY"; do
  /usr/bin/lipo -archs "$f" | /usr/bin/grep -qw x86_64 || fail "Not Intel: $f"
done
/usr/bin/plutil -lint "$AU/Contents/Info.plist"
/usr/bin/plutil -lint "$CLAP/Contents/Info.plist"
echo "SOURCE_AU=$AU"
echo "SOURCE_CLAP=$CLAP"
stage 'Inspect Audio Unit registration metadata before installation'
/usr/bin/python3 - "$AU/Contents/Info.plist" <<'PY'
import plistlib,sys
with open(sys.argv[1],'rb') as f: p=plistlib.load(f)
print('BUNDLE_ID='+str(p.get('CFBundleIdentifier')))
entries=p.get('AudioComponents',[])
if not entries: raise SystemExit('FAIL: No AudioComponents metadata')
for i,e in enumerate(entries):
    print('AU_ENTRY_%d=%s' % (i,repr(e)))
if not any(e.get('type')=='aumu' and e.get('subtype')=='gWrp' and e.get('manufacturer')=='clAd' for e in entries):
    raise SystemExit('FAIL: Unexpected AU component identity')
PY
stage 'Check user plugin destinations for conflicts without modifying them'
USER_COMPONENTS="$HOME/Library/Audio/Plug-Ins/Components"
USER_CLAPS="$HOME/Library/Audio/Plug-Ins/CLAP"
DEST_AU="$USER_COMPONENTS/Nord-Stage-4-Intel-AUv2.component"
DEST_CLAP="$USER_CLAPS/nord-plugin.clap"
# An AU with the same triplet and a different name must not be silently overridden.
/usr/bin/python3 - "$USER_COMPONENTS" "$DEST_AU" <<'PY'
import pathlib,plistlib,sys
root=pathlib.Path(sys.argv[1]); target=pathlib.Path(sys.argv[2])
if root.exists():
 for path in root.glob('*.component'):
  if path==target: continue
  plist=path/'Contents/Info.plist'
  try:
   with plist.open('rb') as f: data=plistlib.load(f)
  except Exception: continue
  for e in data.get('AudioComponents',[]):
   if (e.get('type'),e.get('subtype'),e.get('manufacturer'))==('aumu','gWrp','clAd'):
    raise SystemExit('FAIL: Duplicate AU identity at '+str(path))
print('AU_IDENTITY_CONFLICT=NONE_IN_USER_COMPONENTS')
PY
if [[ -e "$DEST_AU" ]]; then
  [[ -f "$DEST_AU/Contents/MacOS/nord-plugin" ]] && sha_equal "$AU_BINARY" "$DEST_AU/Contents/MacOS/nord-plugin" || fail "Conflicting existing AU: $DEST_AU"
  echo 'AU_INSTALL=ALREADY_IDENTICAL'
fi
if [[ -e "$DEST_CLAP" ]]; then
  [[ -f "$DEST_CLAP/Contents/MacOS/nord-plugin" ]] && sha_equal "$CLAP_BINARY" "$DEST_CLAP/Contents/MacOS/nord-plugin" || fail "Conflicting existing CLAP: $DEST_CLAP"
  echo 'CLAP_INSTALL=ALREADY_IDENTICAL'
fi
stage 'Install CLAP and AUv2 in user plugin directories only'
/bin/mkdir -p "$USER_COMPONENTS" "$USER_CLAPS"
if [[ ! -e "$DEST_CLAP" ]]; then
  /usr/bin/ditto "$CLAP" "$DEST_CLAP.tmp-$STAMP"
  /bin/mv "$DEST_CLAP.tmp-$STAMP" "$DEST_CLAP"
  echo 'CLAP_INSTALL=NEW'
fi
if [[ ! -e "$DEST_AU" ]]; then
  /usr/bin/ditto "$AU" "$DEST_AU.tmp-$STAMP"
  /bin/mv "$DEST_AU.tmp-$STAMP" "$DEST_AU"
  echo 'AU_INSTALL=NEW'
fi
sha_equal "$AU_BINARY" "$DEST_AU/Contents/MacOS/nord-plugin" || fail 'Installed AU hash mismatch'
sha_equal "$CLAP_BINARY" "$DEST_CLAP/Contents/MacOS/nord-plugin" || fail 'Installed CLAP hash mismatch'
echo 'INSTALLED_BINARY_SHA256=PASS'
stage 'Verify code signatures, architectures and executable paths'
/usr/bin/lipo -archs "$DEST_AU/Contents/MacOS/nord-plugin"
/usr/bin/lipo -archs "$DEST_CLAP/Contents/MacOS/nord-plugin"
/usr/bin/codesign --verify --deep "$DEST_AU" && echo 'AU_CODESIGN_VERIFY=PASS' || echo 'AU_CODESIGN_VERIFY=UNSIGNED_OR_FAILED'
/usr/bin/codesign --verify --deep "$DEST_CLAP" && echo 'CLAP_CODESIGN_VERIFY=PASS' || echo 'CLAP_CODESIGN_VERIFY=UNSIGNED_OR_FAILED'
stage 'Refresh Audio Unit registration without shutting down Logic'
if /usr/bin/pgrep -x 'Logic Pro' >/dev/null 2>&1; then echo 'LOGIC_RUNNING=YES'; echo 'REGISTRAR_REFRESH=SKIPPED_LOGIC_RUNNING'; else
  /usr/bin/killall AudioComponentRegistrar >/dev/null 2>&1 || true
  echo 'REGISTRAR_REFRESH=REQUESTED'
fi
stage 'Run official Apple auval instrument validation with 120-second timeout'
AUVAL=$(/usr/bin/xcrun -f auval 2>/dev/null) || fail 'xcrun cannot find auval'
echo "AUVAL_TOOL=$AUVAL"
/usr/bin/python3 - "$AUVAL" "$REPORTS/${NAME}_${STAMP}_AUVAL.txt" <<'PY'
import subprocess,sys
cmd=[sys.argv[1],'-v','aumu','gWrp','clAd']
print('AUVAL_COMMAND='+' '.join(cmd),flush=True)
try:
 result=subprocess.run(cmd,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True,timeout=120)
 with open(sys.argv[2],'w') as f:f.write(result.stdout)
 print(result.stdout[-8000:],flush=True)
 print('AUVAL_EXIT_CODE='+str(result.returncode),flush=True)
 if result.returncode: raise SystemExit(result.returncode)
except subprocess.TimeoutExpired as e:
 with open(sys.argv[2],'w') as f:f.write((e.stdout or b'').decode('utf-8','replace') if isinstance(e.stdout,bytes) else (e.stdout or ''))
 print('AUVAL_TIMEOUT_SECONDS=120',flush=True)
 raise SystemExit(124)
PY
stage 'Record completion boundary and Logic manual-acceptance requirement'
echo 'AUV2_INSTALL=PASS'
echo 'AUVAL=PASS'
echo 'LOGIC_PRO_INSTRUMENT_TEST=NOT_TESTED'
echo "AU_COMPONENT=$DEST_AU"
echo "CLAP_PLUGIN=$DEST_CLAP"
echo "AUVAL_LOG=$REPORTS/${NAME}_${STAMP}_AUVAL.txt"
echo 'NEXT=Logic Pro instrument insertion, MIDI note and audio output test; then AU metadata/branding refinement'
