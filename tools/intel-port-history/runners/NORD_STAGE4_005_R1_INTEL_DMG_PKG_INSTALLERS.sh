#!/bin/bash
# Native Intel macOS DMG + PKG from previously verified binaries. Bash 3.2 compatible.
set -Eeuo pipefail
PROJECT="/Users/sysop/Projects/Nord Stage 4 Emulator"
REPO="$PROJECT/NORD-STAGE-4-REPO"
RUNNERS="$PROJECT/Runs/Runner"
REPORTS="$PROJECT/Runs/Reports"
RELEASES="$PROJECT/Releases/Intel"
TRIPLE="x86_64-apple-darwin"
BIN="$REPO/target/$TRIPLE/release"
BUNDLED="$REPO/target/bundled"
NAME="NORD_STAGE4_005_R1_INTEL_DMG_PKG_INSTALLERS"
STAMP="$(date +%Y%m%d-%H%M%S)"
REPORT="$REPORTS/${NAME}_${STAMP}_REPORT.txt"
LOG="$REPORTS/${NAME}_${STAMP}_BUILD.log"
WORK="$PROJECT/Runs/Work/${NAME}_${STAMP}"
DMG="$RELEASES/nord-stage-4-emulator-v0.1.1-dev-macos-x86_64.dmg"
PKG="$RELEASES/nord-stage-4-emulator-v0.1.1-dev-macos-x86_64.pkg"
STATUS=FAIL
START_EPOCH=$(date +%s)
STEP=0
TOTAL=8
mkdir -p "$RUNNERS" "$REPORTS" "$RELEASES" "$WORK"
printf 'RUNNER=%s\nSTART=%s\nPROJECT=%s\nREPORT=%s\n' "$NAME" "$(date '+%F %T %z')" "$PROJECT" "$REPORT" > "$REPORT"
: > "$LOG"
record(){ printf '%s\n' "$*" | tee -a "$REPORT"; }
run(){ record "COMMAND=$*"; "$@" >> "$LOG" 2>&1 || { tail -n 25 "$LOG" | tee -a "$REPORT"; return 1; }; }
step(){ STEP=$((STEP+1)); ELAPSED=$(($(date +%s)-START_EPOCH)); record "[$STEP/$TOTAL | $((STEP*100/TOTAL))% | ${ELAPSED}s] $*"; }
label_report(){
  local index="$1"
  /usr/bin/osascript - "$REPORT" "$index" <<'OSA' >> "$LOG" 2>&1 || return 1
on run argv
 set fp to item 1 of argv
 set idx to (item 2 of argv) as integer
 tell application "Finder"
  set label index of (POSIX file fp as alias) to idx
 end tell
end run
OSA
}
finish(){
  local code=$?
  trap - EXIT
  if [ "$STATUS" = OK ] && [ "$code" -eq 0 ] && [ "$STEP" -eq "$TOTAL" ]; then
    record 'STATUS=OK'; record 'FINDER_STATUS=GREEN'; record 'EXIT_CODE=0'
    label_report 6 || record 'FINDER_TAG_VERIFICATION=FAIL'
  else
    record 'STATUS=FAIL'; record 'FINDER_STATUS=RED'; record "EXIT_CODE=$((code==0 ? 1 : code))"
    label_report 2 || record 'FINDER_TAG_VERIFICATION=FAIL'
    code=1
  fi
  record "END=$(date '+%F %T %z')"
  record "ELAPSED_SECONDS=$(($(date +%s)-START_EPOCH))"
  record "REPORT=$REPORT"
  record "BUILD_LOG=$LOG"
  /usr/bin/open "$REPORTS" >/dev/null 2>&1 || true
  exit "$code"
}
trap finish EXIT
trap 'record "ERROR=Interrupted at step $STEP"; exit 130' INT TERM
trap 'record "ERROR=Command failed at step $STEP (line $LINENO)"' ERR

step 'Store the runner in project Runs/Runner'
if [ -f "$0" ]; then
  SRC=$(cd "$(dirname "$0")" && pwd)/$(basename "$0")
  DEST="$RUNNERS/$(basename "$0")"
  if [ "$SRC" != "$DEST" ]; then
    cp -p "$SRC" "$DEST"; record "RUNNER_STORED=$DEST"
    case "$SRC" in "$HOME/Desktop"/*) rm -f "$SRC"; record "DESKTOP_RUNNER_REMOVED=$SRC" ;; esac
  else record "RUNNER_STORED=$SRC"; fi
fi

step 'Confirm host and existing native Intel binaries'
[ "$(uname -m)" = x86_64 ] || { record 'ERROR=Expected native Intel host'; exit 1; }
for name in ns4 nord-stage4 nord-plugin-standalone; do
  [ -f "$BIN/$name" ] || { record "ERROR=Missing $name"; exit 1; }
  /usr/bin/lipo -archs "$BIN/$name" | grep -qw x86_64 || { record "ERROR=Wrong architecture $name"; exit 1; }
  record "ARCH_$name=x86_64"
done
for format in clap vst3; do
  mod="$BUNDLED/nord-plugin.$format/Contents/MacOS/nord-plugin"
  [ -f "$mod" ] || { record "ERROR=Missing $format module"; exit 1; }
  /usr/bin/lipo -archs "$mod" | grep -qw x86_64 || { record "ERROR=Wrong architecture $format"; exit 1; }
  /usr/bin/plutil -lint "$BUNDLED/nord-plugin.$format/Contents/Info.plist" >> "$LOG" 2>&1
  record "ARCH_$format=x86_64"
done

step 'Create verified standalone .app bundle and plugin staging'
APP="$WORK/dmg/Nord Stage 4.app"
mkdir -p "$APP/Contents/MacOS" "$WORK/dmg" "$WORK/pkgroot/Applications" "$WORK/pkgroot/usr/local/bin" \
 "$WORK/pkgroot/Library/Audio/Plug-Ins/VST3" "$WORK/pkgroot/Library/Audio/Plug-Ins/CLAP"
cp -p "$BIN/nord-stage4" "$APP/Contents/MacOS/nord-stage4"
/usr/bin/python3 - "$APP/Contents/Info.plist" <<'PY'
import plistlib,sys
p={'CFBundleDevelopmentRegion':'en','CFBundleExecutable':'nord-stage4','CFBundleIdentifier':'org.retroniks.nord-stage-4.intel','CFBundleInfoDictionaryVersion':'6.0','CFBundleName':'Nord Stage 4','CFBundlePackageType':'APPL','CFBundleShortVersionString':'0.1.1','CFBundleVersion':'1','LSMinimumSystemVersion':'10.15','NSHighResolutionCapable':True}
with open(sys.argv[1],'wb') as f:plistlib.dump(p,f)
PY
/usr/bin/plutil -lint "$APP/Contents/Info.plist" >> "$LOG" 2>&1
cp -R "$BUNDLED/nord-plugin.clap" "$WORK/dmg/nord-plugin.clap"
cp -R "$BUNDLED/nord-plugin.vst3" "$WORK/dmg/nord-plugin.vst3"
cp -p "$BIN/ns4" "$WORK/dmg/ns4"
cp -p "$BIN/nord-plugin-standalone" "$WORK/dmg/nord-plugin-standalone"
cat > "$WORK/dmg/INSTALL_README.txt" <<'EOF'
Intel x86_64 development build — Nord Stage 4 Emulator.
App: copy Nord Stage 4.app to /Applications.
VST3: copy nord-plugin.vst3 to ~/Library/Audio/Plug-Ins/VST3/ or /Library/Audio/Plug-Ins/VST3/.
CLAP: copy nord-plugin.clap to ~/Library/Audio/Plug-Ins/CLAP/ or /Library/Audio/Plug-Ins/CLAP/.
The PKG installs the app, both plugins and CLI binaries system-wide.
Unsigned development build. DAW plugin loading and MIDI hardware acceptance still pending.
Logic Pro requires Audio Units; this repository currently only bundles VST3/CLAP.
EOF
cp -R "$APP" "$WORK/pkgroot/Applications/"
cp -R "$BUNDLED/nord-plugin.clap" "$WORK/pkgroot/Library/Audio/Plug-Ins/CLAP/"
cp -R "$BUNDLED/nord-plugin.vst3" "$WORK/pkgroot/Library/Audio/Plug-Ins/VST3/"
cp -p "$BIN/ns4" "$WORK/pkgroot/usr/local/bin/ns4"
cp -p "$BIN/nord-plugin-standalone" "$WORK/pkgroot/usr/local/bin/nord-plugin-standalone"

step 'Create unsigned native Intel DMG'
run /usr/bin/hdiutil create -volname 'Nord Stage 4 Intel' -srcfolder "$WORK/dmg" -ov -format UDZO "$DMG"
[ -s "$DMG" ] || exit 1

step 'Build native Intel installation PKG'
run /usr/bin/pkgbuild --root "$WORK/pkgroot" --identifier org.retroniks.nordstage4.intel --version 0.1.1 --install-location / "$PKG"
[ -s "$PKG" ] || exit 1

step 'Verify DMG integrity, PKG structure and bundle architectures'
run /usr/bin/hdiutil verify "$DMG"
run /usr/bin/xar -tf "$PKG"
PKGUTIL="$(command -v pkgutil || true)"
if [ -z "$PKGUTIL" ] || [ ! -x "$PKGUTIL" ]; then
  for candidate in /usr/sbin/pkgutil /usr/bin/pkgutil; do
    if [ -x "$candidate" ]; then PKGUTIL="$candidate"; break; fi
  done
fi
[ -n "$PKGUTIL" ] && [ -x "$PKGUTIL" ] || { record 'ERROR=pkgutil unavailable'; exit 1; }
record "PKGUTIL=$PKGUTIL"
run "$PKGUTIL" --expand "$PKG" "$WORK/pkg-expanded"
[ -f "$WORK/pkg-expanded/PackageInfo" ] || { record 'ERROR=Missing PackageInfo'; exit 1; }
[ -f "$WORK/pkg-expanded/Payload" ] || { record 'ERROR=Missing Payload'; exit 1; }
for src in "$WORK/pkgroot/Applications/Nord Stage 4.app/Contents/MacOS/nord-stage4" "$WORK/pkgroot/Library/Audio/Plug-Ins/VST3/nord-plugin.vst3/Contents/MacOS/nord-plugin" "$WORK/pkgroot/Library/Audio/Plug-Ins/CLAP/nord-plugin.clap/Contents/MacOS/nord-plugin"; do
 /usr/bin/lipo -archs "$src" | grep -qw x86_64 || exit 1
done
record 'INSTALLER_CONTENT_VERIFICATION=PASS'

step 'SHA256 checksum generation and verification from release directory'
(cd "$RELEASES" && /usr/bin/shasum -a 256 "$(basename "$DMG")" > "$(basename "$DMG").sha256" && /usr/bin/shasum -a 256 "$(basename "$PKG")" > "$(basename "$PKG").sha256") || exit 1
(cd "$RELEASES" && /usr/bin/shasum -a 256 -c "$(basename "$DMG").sha256" && /usr/bin/shasum -a 256 -c "$(basename "$PKG").sha256") >> "$LOG" 2>&1 || { record 'ERROR=SHA256 mismatch'; exit 1; }
record 'SHA256_VERIFICATION=PASS'

step 'Record final status and remaining hardware/DAW acceptance'
record "DMG=$DMG"
record "PKG=$PKG"
record 'MIDI_INPUT=NOT_TESTED'
record 'DAW_PLUGIN_LOADING=NOT_TESTED'
record 'AU_PLUGIN=NOT_IMPLEMENTED'
record 'NEXT=MIDI hardware acceptance, VST3/CLAP host validation, then AUv2 development'
STATUS=OK
