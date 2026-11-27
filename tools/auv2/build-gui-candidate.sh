#!/bin/bash
# Nord Stage 4: track a targeted AUv2 GUI resize guard and build a safe candidate.
set -Eeuo pipefail
PROJECT='/Users/sysop/Projects/Nord Stage 4 Emulator'
REPO="$PROJECT/NORD-STAGE-4-REPO"
RUNNERS="$PROJECT/Runs/Runner"
REPORTS="$PROJECT/Runs/Reports"
WORK="$PROJECT/Runs/Work/AUv2"
NAME='NORD_STAGE4_012_AUV2_GUI_RESIZE_GUARD_BUILD_COMMIT'
STAMP="$(date '+%Y%m%d-%H%M%S')"
REPORT="$REPORTS/${NAME}_${STAMP}_REPORT.txt"
SELF="$RUNNERS/$NAME.sh"
START="$SECONDS"
STEP=0
TOTAL=9
mkdir -p "$RUNNERS" "$REPORTS"
touch "$REPORT"
exec 3>&1
exec > >(/usr/bin/tee -a "$REPORT" >&3) 2>&1
printf 'RUNNER=%s\nSTART=%s\nREPORT=%s\n' "$NAME" "$(date '+%Y-%m-%d %H:%M:%S %z')" "$REPORT"
set_tag() {
  local target="$1" idx="$2" actual
  /usr/bin/osascript - "$target" "$idx" <<'OSA'
on run argv
  tell application "Finder"
    set label index of (POSIX file (item 1 of argv) as alias) to (item 2 of argv as integer)
  end tell
end run
OSA
  actual=$(/usr/bin/osascript - "$target" <<'OSA'
on run argv
  tell application "Finder"
    return label index of (POSIX file (item 1 of argv) as alias)
  end tell
end run
OSA
)
  [[ "$actual" == "$idx" ]] || { echo "FINDER_LABEL_READBACK=FAIL expected=$idx got=$actual path=$target"; return 1; }
  echo "FINDER_TAG_VERIFIED=$target INDEX=$actual"
}
WRAPPER_CHANGED=0
ORIGINAL_VIEW=''
SOURCE_VIEW=''
finish() {
  local rc=$? idx=2
  trap - EXIT INT TERM
  if (( rc != 0 && WRAPPER_CHANGED == 1 )) && [[ -f "$ORIGINAL_VIEW" ]]; then
    /bin/cp -p "$ORIGINAL_VIEW" "$SOURCE_VIEW" || true
    echo 'WRAPPER_SOURCE_RESTORED_AFTER_FAILURE=YES'
  fi
  (( rc == 0 )) && idx=6
  [[ -f "$SELF" ]] && set_tag "$SELF" "$idx" || rc=1
  [[ -f "$REPORT" ]] && set_tag "$REPORT" "$idx" || rc=1
  if (( rc != 0 )); then
    [[ -f "$SELF" ]] && set_tag "$SELF" 2 || true
    [[ -f "$REPORT" ]] && set_tag "$REPORT" 2 || true
  fi
  echo "STATUS=$([[ $rc == 0 ]] && echo PASS || echo FAIL)"
  echo "EXIT_CODE=$rc"
  echo "ELAPSED_SECONDS=$((SECONDS-START))"
  echo "END=$(date '+%Y-%m-%d %H:%M:%S %z')"
  echo "REPORT=$REPORT"
  /usr/bin/open "$REPORTS" || true
  exit "$rc"
}
trap finish EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
stage() { STEP=$((STEP+1)); printf '\n[%d/%d | %d%% | %ds] %s\n' "$STEP" "$TOTAL" "$((STEP*100/TOTAL))" "$((SECONDS-START))" "$1"; }
fail() { echo "ERROR=$*"; exit 1; }
stage 'Archive runner and verify PURPLE Finder label'
[[ -f "$0" ]] || fail 'Runner file is missing'
if [[ "$0" != "$SELF" ]]; then /bin/cp -p "$0" "$SELF.partial" && /bin/mv -f "$SELF.partial" "$SELF"; fi
/bin/chmod +x "$SELF"
set_tag "$SELF" 5 || fail 'Unable to verify purple runner label'
if [[ "$0" == "$HOME/Desktop/"* && "$0" != "$SELF" ]]; then /bin/rm -f -- "$0"; fi

stage 'Verify native host, recovered local Git history, clean index and installed AU'
[[ $(uname -m) == x86_64 ]] || fail 'Intel x86_64 host required'
[[ -d "$REPO/.git" ]] || fail "Repository missing: $REPO"
[[ $(git -C "$REPO" branch --show-current) == macos-intel ]] || fail 'Expected macos-intel branch'
[[ -z $(git -C "$REPO" status --porcelain) ]] || fail 'Git working tree must be clean; no user changes overwritten'
HEAD_BEFORE=$(git -C "$REPO" rev-parse HEAD)
[[ "$HEAD_BEFORE" == 5ca926c10333* ]] || fail "Expected verified recovery HEAD 5ca926c1, found $HEAD_BEFORE"
[[ -d "$HOME/Library/Audio/Plug-Ins/Components/Nord-Stage-4-Intel-AUv2.component" ]] || fail 'Previously validated AU installation missing'
echo "HEAD_BEFORE=$HEAD_BEFORE"
echo 'CURRENT_INSTALLED_AU=UNCHANGED'

stage 'Check pinned clap-wrapper, C++20 build cache and AudioUnitSDK 1.3.0'
WRAPPER="$WORK/clap-wrapper"
BUILD="$WORK/build-intel"
SDK="$WORK/AudioUnitSDK-1.3.0"
SOURCE_VIEW="$WRAPPER/src/detail/auv2/wrappedview.asinclude.mm"
[[ -f "$SOURCE_VIEW" && -f "$BUILD/CMakeCache.txt" ]] || fail 'Previous wrapper and build cache missing'
[[ $(git -C "$WRAPPER" rev-parse HEAD) == c3a2531a5e66572b4246fc64271e2103d0de37bb ]] || fail 'Unexpected clap-wrapper revision'
[[ -z $(git -C "$WRAPPER" status --porcelain --untracked-files=no) ]] || fail 'Wrapper already has changes; preserve them'
[[ $(git -C "$SDK" describe --tags --exact-match 2>/dev/null) == AudioUnitSDK-1.3.0 ]] || fail 'Expected pinned SDK 1.3.0'
/usr/bin/grep -Eq '^CMAKE_CXX_STANDARD:[^=]+=20$' "$BUILD/CMakeCache.txt" || fail 'CMake cache does not use C++20'
command -v cmake >/dev/null || fail 'cmake missing'
command -v python3 >/dev/null || fail 'python3 missing'

stage 'Write deterministic, tracked source patch and build documentation'
TRACKED="$REPO/tools/auv2"
[[ ! -e "$TRACKED" ]] || fail "Tracked destination already exists: $TRACKED"
/bin/mkdir -p "$TRACKED"
/bin/cp -p "$SELF" "$TRACKED/build-gui-candidate.sh"
/bin/cat > "$TRACKED/resize-guard.patch" <<'PATCH'
--- a/src/detail/auv2/wrappedview.asinclude.mm
+++ b/src/detail/auv2/wrappedview.asinclude.mm
@@ -212,6 +212,12 @@
 - (void)setFrame:(NSRect)newSize
 {
+  // Logic can repeatedly echo the current NSView frame back to this wrapper.
+  // Do not feed an unchanged frame to CLAP gui->set_size(): that can provoke
+  // another resize and continuous repaint in embedded plugin editors.
+  // Keep the existing behavior for every actual frame or origin change.
+  if (NSEqualRects([self frame], newSize)) return;
+
   [super setFrame:newSize];
   const auto mainThreadMutex = ui._mainThreadMutex;
   const ausdk::AUEntryGuard mainThreadGuard(mainThreadMutex.get());
   if (canary)
PATCH
/bin/cat > "$TRACKED/README.md" <<'DOC'
# Intel AUv2 Logic GUI resize guard

This is a small local patch to pinned clap-wrapper commit
`c3a2531a5e66572b4246fc64271e2103d0de37bb`, using Apple's
AudioUnitSDK tag `AudioUnitSDK-1.3.0` and C++20. Source plugin is
`target/bundled/nord-plugin.clap` (Intel x86_64).

The original AU passed `auval -v aumu gWrp clAd` and produced sound in Logic
Pro 12.3.1, but the GUI visibly flickered and displayed a clipped panel.
The patch avoids redundant `setFrame` -> CLAP `set_size` callbacks; it does
NOT establish the root cause of every rendering or sizing problem.

Runner `NORD_STAGE4_012_AUV2_GUI_RESIZE_GUARD_BUILD_COMMIT.sh` verifies the
pinned source and cache, builds only `nord_plugin_as_auv2`, and stages a
signed candidate beside the original release. It does NOT replace the
installed Audio Unit or quit Logic. Native Logic GUI acceptance remains
required before promotion. This is a local commit only, no automatic push.
DOC
# First check patch before touching the external wrapper.
git -C "$WRAPPER" apply --check "$TRACKED/resize-guard.patch" || fail 'Patch context does not match pinned wrapper; no build attempted'

stage 'Apply the one-function resize guard to external pinned wrapper source'
ORIGINAL_VIEW="$WORK/wrappedview-before-012-${STAMP}.mm"
/bin/cp -p "$SOURCE_VIEW" "$ORIGINAL_VIEW"
git -C "$WRAPPER" apply "$TRACKED/resize-guard.patch"
WRAPPER_CHANGED=1
/usr/bin/grep -Fq 'if (NSEqualRects([self frame], newSize)) return;' "$SOURCE_VIEW" || fail 'Expected resize guard missing after patch'
echo 'AU_GUI_PATCH=APPLIED'

stage 'Rebuild only nord_plugin_as_auv2 using current cached dependencies'
cmake --build "$BUILD" --config Release --target nord_plugin_as_auv2 --parallel 3
BUILT="$BUILD/nord-plugin.component"
[[ -f "$BUILT/Contents/MacOS/nord-plugin" ]] || fail 'AUv2 bundle missing after build'
/usr/bin/lipo -archs "$BUILT/Contents/MacOS/nord-plugin" | /usr/bin/grep -qw x86_64 || fail 'AUv2 binary not x86_64'
/usr/bin/plutil -lint "$BUILT/Contents/Info.plist"
echo 'AUV2_GUI_PATCH_BUILD=PASS'

stage 'Prepare separate signed GUI-fix candidate without replacing installed AU'
RELEASES="$PROJECT/Releases/Intel"
DEST="$RELEASES/Nord-Stage-4-Intel-AUv2-GUIFix-Candidate.component"
[[ ! -e "$DEST" ]] || fail "Candidate path exists, refusing overwrite: $DEST"
TEMP="$RELEASES/.Nord-Stage-4-GUIFix-${STAMP}.component"
/usr/bin/ditto "$BUILT" "$TEMP"
/usr/bin/codesign --force --sign - --timestamp=none "$TEMP"
/usr/bin/codesign --verify --verbose=2 "$TEMP"
/usr/bin/ditto "$TEMP" "$DEST"
/usr/bin/codesign --verify --verbose=2 "$DEST"
/bin/rm -rf "$TEMP"
/usr/bin/shasum -a 256 "$DEST/Contents/MacOS/nord-plugin"
echo "CANDIDATE_COMPONENT=$DEST"
echo 'INSTALLED_COMPONENT=UNCHANGED'
echo 'LOGIC_GUI_ACCEPTANCE=NOT_TESTED'

stage 'Restore external clap-wrapper checkout after candidate build'
/bin/cp -p "$ORIGINAL_VIEW" "$SOURCE_VIEW"
WRAPPER_CHANGED=0
[[ -z $(git -C "$WRAPPER" status --porcelain --untracked-files=no) ]] || fail 'External clap-wrapper is not clean after source restoration'
echo 'EXTERNAL_WRAPPER_RESTORED=PASS'

stage 'Commit reproducible patch locally and verify ancestry'
git -C "$REPO" add -- tools/auv2/resize-guard.patch tools/auv2/README.md tools/auv2/build-gui-candidate.sh
GIT_AUTHOR_DATE="$(date '+%Y-%m-%dT%H:%M:%S%z')" git -C "$REPO" commit -m 'Track AUv2 Logic resize guard and candidate build procedure'
HEAD_AFTER=$(git -C "$REPO" rev-parse HEAD)
[[ "$HEAD_AFTER" != "$HEAD_BEFORE" ]] || fail 'No new source integration commit created'
git -C "$REPO" merge-base --is-ancestor "$HEAD_BEFORE" "$HEAD_AFTER" || fail 'Original history not ancestor of new commit'
[[ -z $(git -C "$REPO" status --porcelain) ]] || fail 'Working tree dirty after commit'
echo "HEAD_AFTER=$HEAD_AFTER"
echo 'LOCAL_COMMIT=PASS'
echo 'PUSH=NOT_PERFORMED'
echo 'NEXT=Controlled GUI candidate installation and Logic visual acceptance; preserve current working AU until approval'
