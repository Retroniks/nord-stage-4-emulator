#!/bin/bash
set -Eeuo pipefail
PROJECT='/Users/sysop/Projects/Nord Stage 4 Emulator'
REPO="$PROJECT/NORD-STAGE-4-REPO"
RUNNERS="$PROJECT/Runs/Runner"
REPORTS="$PROJECT/Runs/Reports"
WORK="$PROJECT/Runs/Work/AUv2"
RELEASES="$PROJECT/Releases/Intel"
STAMP=$(date '+%Y%m%d-%H%M%S')
NAME=NORD_STAGE4_008_R1_AUV2_CXX20_BUILD
REPORT="$REPORTS/${NAME}_${STAMP}_REPORT.txt"
LOG="$REPORTS/${NAME}_${STAMP}_BUILD.log"
SELF="$RUNNERS/${NAME}.sh"
STEP=0
TOTAL=9
STATUS=FAIL
mkdir -p "$RUNNERS" "$REPORTS" "$WORK" "$RELEASES"
exec 3>&1
exec > >(tee -a "$REPORT" "$LOG" >&3) 2>&1
printf 'RUNNER=%s\nSTART=%s\nPROJECT=%s\nREPORT=%s\n' "$NAME" "$(date '+%Y-%m-%d %H:%M:%S %z')" "$PROJECT" "$REPORT"
set_tag() {
  local f="$1" color="$2" idx
  case "$color" in PURPLE) idx=5;; GREEN) idx=6;; RED) idx=2;; *) return 1;; esac
  /usr/bin/osascript - "$f" "$idx" <<'APPLESCRIPT'
on run argv
  tell application "Finder"
    set label index of (POSIX file (item 1 of argv) as alias) to (item 2 of argv as integer)
  end tell
end run
APPLESCRIPT
  local actual
  actual=$(/usr/bin/osascript - "$f" <<'APPLESCRIPT'
on run argv
  tell application "Finder" to return label index of (POSIX file (item 1 of argv) as alias)
end run
APPLESCRIPT
)
  [[ "$actual" == "$idx" ]] || { echo "TAG_READBACK_FAIL=$f EXPECTED=$idx GOT=$actual"; return 1; }
  echo "FINDER_TAG_VERIFIED=$f INDEX=$actual"
}
finish() {
  local rc=$?; trap - EXIT
  if [[ $rc -eq 0 ]]; then STATUS=PASS; else STATUS=FAIL; fi
  # The final status includes actual Finder metadata write/readback.
  local color=RED; [[ $rc -eq 0 ]] && color=GREEN
  set_tag "$SELF" "$color" || { echo 'FINAL_RUNNER_TAG=FAIL'; rc=1; }
  set_tag "$REPORT" "$color" || { echo 'FINAL_REPORT_TAG=FAIL'; rc=1; }
  if [[ $rc -ne 0 ]]; then STATUS=FAIL; fi
  echo "STATUS=$STATUS"
  echo "EXIT_CODE=$rc"
  echo "END=$(date '+%Y-%m-%d %H:%M:%S %z')"
  /usr/bin/open "$REPORTS" || true
  exit "$rc"
}
trap finish EXIT
stage() { STEP=$((STEP+1)); printf '\n[%s/%s | %s%%] %s\n' "$STEP" "$TOTAL" "$(( STEP*100/TOTAL ))" "$1"; }
fail() { echo "ERROR=$*"; exit 1; }
stage 'Archive runner and verify purple Finder label'
cp "$0" "$SELF.tmp"; mv -f "$SELF.tmp" "$SELF"; chmod +x "$SELF"
set_tag "$SELF" PURPLE
if [[ "$0" == "$HOME/Desktop/"* ]]; then rm -f -- "$0"; fi
stage 'Preflight native Intel project and CLAP module'
[[ $(uname -m) == x86_64 ]] || fail 'Not running on Intel macOS'
[[ -d "$REPO/.git" ]] || fail 'Missing project git checkout'
CLAP="$REPO/target/bundled/nord-plugin.clap"
BIN="$CLAP/Contents/MacOS/nord-plugin"
[[ -f "$BIN" ]] || fail "Missing CLAP module: $BIN"
[[ $(/usr/bin/lipo -archs "$BIN") == *x86_64* ]] || fail 'CLAP not Intel'
/usr/bin/nm -g "$BIN" | grep -q clap_entry || fail 'CLAP entry symbol missing'
stage 'Check required development tools'
for cmd in git cmake xcrun clang; do command -v "$cmd" || fail "Missing tool $cmd"; done
/usr/bin/xcrun --find auvaltool >/dev/null 2>&1 || echo 'AUVALTOOL=Not found by xcrun; will check at validation'
stage 'Retrieve upstream wrapper and Apple AudioUnitSDK in separate worktree'
WRAPPER="$WORK/clap-wrapper"
SDK="$WORK/AudioUnitSDK"
if [[ ! -d "$WRAPPER/.git" ]]; then git clone --recurse-submodules https://github.com/free-audio/clap-wrapper.git "$WRAPPER"; else git -C "$WRAPPER" submodule update --init --recursive; fi
if [[ ! -d "$SDK/.git" ]]; then git clone https://github.com/apple/AudioUnitSDK.git "$SDK"; fi
WRAPPER_HEAD=$(git -C "$WRAPPER" rev-parse HEAD)
SDK_HEAD=$(git -C "$SDK" rev-parse HEAD)
echo "WRAPPER_HEAD=$WRAPPER_HEAD"
echo "AUDIOUNIT_SDK_HEAD=$SDK_HEAD"
stage 'Reconfigure AUv2 with required C++20 standard (preserve caches)'
BUILD="$WORK/build-intel"
cmake -S "$WRAPPER" -B "$BUILD" -DCMAKE_BUILD_TYPE=Release -DCLAP_WRAPPER_CXX_STANDARD=20 -DCMAKE_CXX_STANDARD=20 -DCMAKE_CXX_STANDARD_REQUIRED=ON -DCMAKE_OSX_ARCHITECTURES=x86_64 -DCMAKE_OSX_DEPLOYMENT_TARGET=11.0 -DCLAP_WRAPPER_BUILD_AUV2=ON -DCLAP_WRAPPER_BUILD_AAX=OFF -DCLAP_WRAPPER_BUILD_AUV3=OFF -DCLAP_WRAPPER_BUILD_STANDALONE=OFF -DCLAP_WRAPPER_COPY_AFTER_BUILD=OFF -DCLAP_WRAPPER_OUTPUT_NAME=nord-plugin -DCLAP_WRAPPER_BUNDLE_IDENTIFIER=org.retroniks.nordstage4 -DCLAP_WRAPPER_DOWNLOAD_DEPENDENCIES=ON -DAUDIOUNIT_SDK_ROOT="$SDK"
grep -Eq '^CMAKE_CXX_STANDARD:[^=]+=20$' "$BUILD/CMakeCache.txt" || fail 'CMake cache does not contain C++20'
stage 'Build AUv2 component only (reuse downloaded dependencies and cache)'
cmake --build "$BUILD" --config Release --target nord_plugin_as_auv2 --parallel 4
stage 'Locate and validate AUv2 bundle architecture'
mapfile_bundles=()
while IFS= read -r -d '' f; do mapfile_bundles+=("$f"); done < <(find "$BUILD" -type d -name '*.component' -print0)
[[ ${#mapfile_bundles[@]} -eq 1 ]] || fail "Expected exactly one AUv2 .component, found ${#mapfile_bundles[@]}"
COMPONENT="${mapfile_bundles[0]}"
AU_BIN=$(find "$COMPONENT/Contents/MacOS" -type f -maxdepth 1 | head -1)
[[ -n "$AU_BIN" ]] || fail 'No executable in AUv2 component'
/usr/bin/lipo -archs "$AU_BIN" | grep -qw x86_64 || fail 'AUv2 executable not x86_64'
/usr/bin/plutil -lint "$COMPONENT/Contents/Info.plist"
echo "AU_COMPONENT=$COMPONENT"
stage 'Stage component without installing or replacing existing plugins'
DEST="$RELEASES/Nord-Stage-4-Intel-AUv2.component"
[[ ! -e "$DEST" ]] || fail "Refusing to overwrite existing component: $DEST"
/usr/bin/ditto "$COMPONENT" "$DEST"
/usr/bin/lipo -archs "$(find "$DEST/Contents/MacOS" -maxdepth 1 -type f | head -1)" | grep -qw x86_64 || fail 'Staged component invalid'
echo "STAGED_COMPONENT=$DEST"
stage 'Document loading prerequisites and completion'
cat <<TXT
CLAP_SOURCE=$CLAP
AU_COMPONENT=$DEST
AUVAL=NOT_TESTED
LOGIC=NOT_TESTED
INSTALL=NOT_PERFORMED
CXX_STANDARD=20
NEXT=Verify component metadata, CLAP discovery and AudioUnit registration with auval; then Logic MIDI, audio and editor validation
TXT
