#!/bin/bash
# Nord Stage 4 Emulator - repair checksum cwd; verify existing Intel archive and commit target.
set -Eeuo pipefail
export LC_ALL=C
PROJECT="$HOME/Projects/Nord Stage 4 Emulator"
REPO="$PROJECT/NORD-STAGE-4-REPO"
RUNNERS="$PROJECT/Runs/Runner"
REPORTS="$PROJECT/Runs/Reports"
RELEASES="$PROJECT/Releases/Intel"
STAMP="$(date '+%Y%m%d-%H%M%S')"
NAME="NORD_STAGE4_003_R2_INTEL_ARCHIVE_PACKAGING_${STAMP}"
REPORT="$REPORTS/${NAME}_REPORT.txt"
LOG="$REPORTS/${NAME}_BUILD.log"
START=$(date +%s); STEP=0; STEPS=7; STATUS=FAIL; SELF="$0"
mkdir -p "$RUNNERS" "$REPORTS" "$RELEASES"
: > "$REPORT"; : > "$LOG"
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
  label "$REPORT" "$idx" || true
  [ -f "$SELF" ] && label "$SELF" "$idx" || true
  /usr/bin/open "$REPORTS" || true
  exit "$rc"
}
trap finish EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
fail() { note "ERROR=$*"; exit 1; }
step() {
  STEP=$((STEP+1)); local elapsed=$(( $(date +%s)-START ))
  note "[$STEP/$STEPS | $((STEP*100/STEPS))% | ${elapsed}s] $1"
}
run() {
  note "COMMAND=$(printf '%q ' "$@")"
  if ! "$@" >> "$LOG" 2>&1; then tail -n 45 "$LOG" | tee -a "$REPORT"; fail "Command failed: $1"; fi
}
note "RUNNER=$NAME"
note "START=$(date '+%Y-%m-%d %H:%M:%S %z')"
note "PROJECT=$PROJECT"
note "REPORT=$REPORT"
step 'Collect all project runners into Runs/Runner'
for src in "$HOME"/Desktop/NORD_STAGE4_*.sh; do
  [ -f "$src" ] || continue
  dest="$RUNNERS/$(basename "$src")"
  if [ -e "$dest" ]; then
    if /usr/bin/cmp -s "$src" "$dest"; then /bin/rm "$src"; note "RUNNER_DESKTOP_DUPLICATE_REMOVED=$src"; else note "RUNNER_DESKTOP_CONFLICT_LEFT=$src"; fi
  else
    /bin/mv "$src" "$dest"; note "RUNNER_MOVED=$dest"
  fi
done
if [ -f "$SELF" ]; then
  dest="$RUNNERS/$(basename "$SELF")"
  if [ "$SELF" != "$dest" ]; then
    if [ ! -e "$dest" ]; then /bin/mv "$SELF" "$dest";
    elif /usr/bin/cmp -s "$SELF" "$dest"; then /bin/rm "$SELF";
    else fail "Runner conflict in project folder: $dest"; fi
  fi
  SELF="$dest"; note "RUNNER_STORED=$SELF"
fi
label "$SELF" 5 || true; label "$REPORT" 5 || true
step 'Verify Intel host, branch, source and expected tracked change'
[ "$(uname -s)" = Darwin ] && [ "$(uname -m)" = x86_64 ] || fail 'Native Intel Mac required'
[ -d "$REPO/.git" ] || fail "Repository missing: $REPO"
cd "$REPO"
[ "$(git branch --show-current)" = macos-intel ] || fail 'Expected macos-intel branch'
note "HEAD_BEFORE=$(git rev-parse HEAD)"
# Only the exact change written by 003 is accepted; never erase unrelated edits.
[ -z "$(git diff --cached --name-only)" ] || fail 'Existing staged changes require review'
other="$(git diff --name-only -- . ':!tools/release_package.py')"
[ -z "$other" ] || fail "Unrelated tracked modifications: $other"
run /usr/bin/python3 - "$REPO/tools/release_package.py" <<'PYVERIFY'
from pathlib import Path
import subprocess, sys
p=Path(sys.argv[1]); current=p.read_bytes()
baseline=subprocess.check_output(['git','show','HEAD:tools/release_package.py'])
entry=b'    "x86_64-apple-darwin": Platform("x86_64-apple-darwin", "macos-x86_64", "tar.gz", ""),\n'
anchor=b'    "aarch64-apple-darwin": Platform("aarch64-apple-darwin", "macos-arm64", "tar.gz", ""),\n'
if baseline.count(anchor)!=1:
    raise SystemExit('Original upstream anchor is ambiguous')
expected=baseline.replace(anchor, anchor+entry, 1)
if current not in (baseline,expected):
    raise SystemExit('Unexpected modifications in release_package.py; refusing to overwrite')
print('TRACKED_STATE=EXPECTED_INTEL_CHANGE' if current==expected else 'TRACKED_STATE=CLEAN_BASELINE')
PYVERIFY
for bin in ns4 nord-stage4 nord-plugin-standalone; do
  f="$REPO/target/x86_64-apple-darwin/release/$bin"
  [ -x "$f" ] || fail "Missing $f"
  [ "$(lipo -archs "$f" 2>/dev/null)" = x86_64 ] || fail "Architecture mismatch: $f"
done
for kind in clap vst3; do
  module="$REPO/target/bundled/nord-plugin.$kind/Contents/MacOS/nord-plugin"
  [ -f "$module" ] || fail "Missing $module"
  [ "$(lipo -archs "$module" 2>/dev/null)" = x86_64 ] || fail "Architecture mismatch: $module"
done
step 'Register native macOS Intel target in official packaging code'
# The official release verifier imports the same PLATFORMS table.
run /usr/bin/python3 - "$REPO/tools/release_package.py" <<'PY'
from pathlib import Path
import sys
p = Path(sys.argv[1])
s = p.read_text()
entry = '    "x86_64-apple-darwin": Platform("x86_64-apple-darwin", "macos-x86_64", "tar.gz", ""),\n'
if entry not in s:
    anchor = '    "aarch64-apple-darwin": Platform("aarch64-apple-darwin", "macos-arm64", "tar.gz", ""),\n'
    if s.count(anchor) != 1:
        raise SystemExit('Packaging target anchor missing or ambiguous; no modification made')
    s = s.replace(anchor, anchor + entry, 1)
    p.write_text(s)
print('INTEL_PACKAGE_TARGET=REGISTERED')
PY
step 'Compile-check package and verifier scripts'
run /usr/bin/python3 -B - "$REPO/tools" <<'PY'
import ast, pathlib, sys
for name in ('release_package.py', 'release_verify.py'):
    p=pathlib.Path(sys.argv[1])/name
    ast.parse(p.read_text(), filename=str(p))
    print(f'PYTHON_SYNTAX_PASS={name}')
PY
step 'Reuse existing Intel portable archive and SHA256 file'
archive="$(/usr/bin/find "$RELEASES" -maxdepth 1 -type f -name 'nord-stage-4-emulator-*-macos-x86_64.tar.gz' -print | /usr/bin/sort | /usr/bin/tail -1)"
[ -n "$archive" ] && [ -s "$archive" ] || fail 'Intel archive not created'
note "ARCHIVE=$archive"
note "CHECKSUM_FILE=$archive.sha256"
[ -s "$archive.sha256" ] || fail 'Intel SHA256 sidecar missing' 
step 'Verify packaged archive layout, plugin exports and SHA256'
run /usr/bin/python3 -B tools/release_verify.py "$archive" --target x86_64-apple-darwin
# SHA256 sidecar lists a relative archive filename: check from its own directory.
(
  cd "$RELEASES"
  run /usr/bin/shasum -a 256 -c "$(basename "$archive.sha256")"
)

note 'INTEL_ARCHIVE_VERIFICATION=PASS'
step 'Commit only the Intel packaging target addition'
# Require clean index before staging our single known packaging file.
staged_before="$(git diff --cached --name-only)"
[ -z "$staged_before" ] || fail "Pre-existing staged changes: $staged_before"
run /usr/bin/git add -- tools/release_package.py
staged="$(git diff --cached --name-only)"
if [ -n "$staged" ]; then
  [ "$staged" = tools/release_package.py ] || fail "Unexpected staged paths: $staged"
  run /usr/bin/git commit -m 'Enable native Intel macOS release archives'
else
  note 'COMMIT=ALREADY_CURRENT'
fi
note "HEAD_AFTER=$(git rev-parse HEAD)"
step 'Record completion and next validation'
note 'STANDALONE_BUILD=PASS'
note 'PLUGIN_BUNDLE_ARCH=PASS'
note 'INTEL_ARCHIVE_VERIFICATION=PASS'
note 'AUDIO_OUTPUT=NOT_TESTED'
note 'MIDI_INPUT=NOT_TESTED'
note 'DAW_PLUGIN_LOADING=NOT_TESTED'
note 'DMG_PKG_INSTALLERS=NOT_BUILT'
note 'NEXT=Live audio/MIDI test and Intel DMG/PKG support.'
