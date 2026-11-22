#!/bin/bash
set -Eeuo pipefail
PROJECT='/Users/sysop/Projects/Nord Stage 4 Emulator'
REPO="$PROJECT/NORD-STAGE-4-REPO"
RUNNERS="$PROJECT/Runs/Runner"
REPORTS="$PROJECT/Runs/Reports"
WORK="$PROJECT/Runs/Work/AUv2"
RELEASES="$PROJECT/Releases/Intel"
NAME=NORD_STAGE4_008_R2_AUV2_PINNED_SDK_BUILD
STAMP=$(date '+%Y%m%d-%H%M%S')
REPORT="$REPORTS/${NAME}_${STAMP}_REPORT.txt"
LOG="$REPORTS/${NAME}_${STAMP}_BUILD.log"
SELF="$RUNNERS/${NAME}.sh"
STEP=0; TOTAL=9
mkdir -p "$RUNNERS" "$REPORTS" "$WORK" "$RELEASES"
exec 3>&1
exec > >(tee -a "$REPORT" "$LOG" >&3) 2>&1
printf 'RUNNER=%s\nSTART=%s\nPROJECT=%s\nREPORT=%s\n' "$NAME" "$(date '+%Y-%m-%d %H:%M:%S %z')" "$PROJECT" "$REPORT"
set_tag() {
  local f="$1" color="$2" idx actual
  case "$color" in PURPLE) idx=5;; GREEN) idx=6;; RED) idx=2;; *) return 1;; esac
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
  [[ "$actual" == "$idx" ]] || { printf 'FINDER_TAG_READBACK=FAIL FILE=%s EXPECTED=%s ACTUAL=%s\n' "$f" "$idx" "$actual"; return 1; }
  printf 'FINDER_TAG_VERIFIED=%s INDEX=%s\n' "$f" "$actual"
}
finish() {
  local rc=$? color
  trap - EXIT
  if (( rc == 0 )); then color=GREEN; else color=RED; fi
  set_tag "$SELF" "$color" || rc=1
  set_tag "$REPORT" "$color" || rc=1
  if (( rc != 0 )); then
    set_tag "$SELF" RED || true
    set_tag "$REPORT" RED || true
    echo 'STATUS=FAIL'
  else
    echo 'STATUS=PASS'
  fi
  echo "EXIT_CODE=$rc"
  echo "END=$(date '+%Y-%m-%d %H:%M:%S %z')"
  /usr/bin/open "$REPORTS" || true
  exit "$rc"
}
trap finish EXIT
stage() { STEP=$((STEP+1)); printf '\n[%s/%s | %s%%] %s\n' "$STEP" "$TOTAL" "$(( STEP * 100 / TOTAL ))" "$1"; }
fail() { echo "ERROR=$*"; exit 1; }
stage 'Archive runner and mark PURPLE immediately'
[[ -f "$0" ]] || fail 'Runner source not found'
if [[ "$0" != "$SELF" ]]; then /bin/cp "$0" "$SELF.tmp" && /bin/mv -f "$SELF.tmp" "$SELF"; fi
/bin/chmod +x "$SELF"
set_tag "$SELF" PURPLE
if [[ "$0" == "$HOME/Desktop/"* && "$0" != "$SELF" ]]; then /bin/rm -f -- "$0"; fi
stage 'Verify Intel host, unchanged repo and existing CLAP module'
[[ $(uname -m) == x86_64 ]] || fail 'This runner requires Intel macOS'
[[ -d "$REPO/.git" ]] || fail 'Missing Nord source repository'
CLAP="$REPO/target/bundled/nord-plugin.clap"
BIN="$CLAP/Contents/MacOS/nord-plugin"
[[ -f "$BIN" ]] || fail 'Missing native CLAP plugin'
/usr/bin/lipo -archs "$BIN" | /usr/bin/grep -qw x86_64 || fail 'CLAP is not x86_64'
/usr/bin/nm -g "$BIN" | /usr/bin/grep 'clap_entry' >/dev/null || fail 'CLAP export missing'
echo "CLAP_SOURCE=$CLAP"
stage 'Check build tools and pin an SDK release compatible with C++20'
for t in git cmake clang xcrun; do command -v "$t" || fail "Missing $t"; done
WRAPPER="$WORK/clap-wrapper"
SDK="$WORK/AudioUnitSDK-1.3.0"
BUILD="$WORK/build-intel"
[[ -f "$WRAPPER/CMakeLists.txt" && -f "$BUILD/CMakeCache.txt" ]] || fail 'Previous clap-wrapper checkout/build missing'
if [[ ! -d "$SDK/.git" ]]; then
  [[ ! -e "$SDK" ]] || fail 'SDK destination exists but is not a repository'
  git clone --depth 1 --branch AudioUnitSDK-1.3.0 https://github.com/apple/AudioUnitSDK.git "$SDK"
fi
[[ $(git -C "$SDK" describe --tags --exact-match 2>/dev/null) == 'AudioUnitSDK-1.3.0' ]] || fail 'SDK does not match pinned release 1.3.0'
SDK_HEAD=$(git -C "$SDK" rev-parse HEAD)
[[ -f "$SDK/include/AudioUnitSDK/AUUtility.h" ]] || fail 'Pinned SDK layout unexpected'
if /usr/bin/grep -q 'std::expected' "$SDK/include/AudioUnitSDK/AUUtility.h"; then fail 'Pinned SDK unexpectedly requires std::expected'; fi
echo "AUDIOUNIT_SDK_TAG=AudioUnitSDK-1.3.0"
echo "AUDIOUNIT_SDK_HEAD=$SDK_HEAD"
stage 'Reconfigure AUv2 to use pinned SDK and C++20 (retain build cache)'
cmake -S "$WRAPPER" -B "$BUILD" \
  -DCMAKE_BUILD_TYPE=Release \
  -DCLAP_WRAPPER_CXX_STANDARD=20 -DCMAKE_CXX_STANDARD=20 -DCMAKE_CXX_STANDARD_REQUIRED=ON \
  -DCMAKE_OSX_ARCHITECTURES=x86_64 -DCMAKE_OSX_DEPLOYMENT_TARGET=11.0 \
  -DCLAP_WRAPPER_BUILD_AUV2=ON -DCLAP_WRAPPER_BUILD_AAX=OFF \
  -DCLAP_WRAPPER_BUILD_AUV3=OFF -DCLAP_WRAPPER_BUILD_STANDALONE=OFF \
  -DCLAP_WRAPPER_COPY_AFTER_BUILD=OFF \
  -DCLAP_WRAPPER_OUTPUT_NAME=nord-plugin \
  -DCLAP_WRAPPER_BUNDLE_IDENTIFIER=org.retroniks.nordstage4 \
  -DCLAP_WRAPPER_BUNDLE_VERSION=0.1.1 \
  -DCLAP_WRAPPER_DOWNLOAD_DEPENDENCIES=ON \
  -DAUDIOUNIT_SDK_ROOT="$SDK"
/usr/bin/grep -Eq '^CMAKE_CXX_STANDARD:[^=]+=20$' "$BUILD/CMakeCache.txt" || fail 'Wrong C++ standard in cache'
/usr/bin/grep -F "AUDIOUNIT_SDK_ROOT:PATH=$SDK" "$BUILD/CMakeCache.txt" || /usr/bin/grep -F "AUDIOUNIT_SDK_ROOT:UNINITIALIZED=$SDK" "$BUILD/CMakeCache.txt" || fail 'Wrong SDK path in cache'
stage 'Build AUv2 target using cached dependencies'
cmake --build "$BUILD" --config Release --target nord_plugin_as_auv2 --parallel 3
stage 'Find exactly one compiled AUv2 component'
COMPONENTS=()
while IFS= read -r -d '' f; do COMPONENTS+=("$f"); done < <(/usr/bin/find "$BUILD" -type d -name 'nord-plugin.component' -print0)
[[ ${#COMPONENTS[@]} -eq 1 ]] || fail "Expected one component, found ${#COMPONENTS[@]}"
COMPONENT="${COMPONENTS[0]}"
[[ -f "$COMPONENT/Contents/Info.plist" ]] || fail 'Missing AU Info.plist'
/usr/bin/plutil -lint "$COMPONENT/Contents/Info.plist"
AU_BIN="$COMPONENT/Contents/MacOS/nord-plugin"
[[ -f "$AU_BIN" ]] || fail 'Missing compiled AU module'
/usr/bin/lipo -archs "$AU_BIN" | /usr/bin/grep -qw x86_64 || fail 'AU module is not Intel'
echo "BUILT_COMPONENT=$COMPONENT"
stage 'Stage component without overwriting or installing user plugins'
DEST="$RELEASES/Nord-Stage-4-Intel-AUv2.component"
[[ ! -e "$DEST" ]] || fail "Destination already exists; refusing overwrite: $DEST"
/usr/bin/ditto "$COMPONENT" "$DEST"
/usr/bin/lipo -archs "$DEST/Contents/MacOS/nord-plugin" | /usr/bin/grep -qw x86_64 || fail 'Staged component architecture invalid'
echo "STAGED_COMPONENT=$DEST"
stage 'Validate checksum and bundle metadata'
/usr/bin/shasum -a 256 "$DEST/Contents/MacOS/nord-plugin"
/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$DEST/Contents/Info.plist"
echo 'AUVAL=NOT_TESTED'
echo 'LOGIC=NOT_TESTED'
echo 'INSTALL=NOT_PERFORMED'
stage 'Record completion and next acceptance gate'
echo 'AUV2_BUILD=PASS'
echo 'CXX_STANDARD=20'
echo 'AUDIOUNIT_SDK=1.3.0'
echo 'NEXT=Check AU metadata and CLAP runtime resolution, stage controlled installation, run auval and Logic instrument test'
