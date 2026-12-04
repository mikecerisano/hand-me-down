#!/bin/sh
# Runs the test suite on the Duo simulator and prints only what matters.
cd "$(dirname "$0")/.."
xcodegen generate >/dev/null 2>&1
# Saving to Photos is tested for real, so the simulator must allow it.
xcrun simctl privacy Duo grant photos-add app.snapshotdrawer >/dev/null 2>&1
LOG="${TMPDIR:-/tmp}/snapshotdrawer-test.log"
xcodebuild test -project SnapshotDrawer.xcodeproj -scheme SnapshotDrawer \
  -destination 'platform=iOS Simulator,name=Duo' > "$LOG" 2>&1
CODE=$?
grep -E "error:|✘|recorded an issue|Test run with|Executed [0-9]+ test|\*\* TEST" "$LOG" | sed 's/^.*New App Idea\///' | head -40
exit $CODE
