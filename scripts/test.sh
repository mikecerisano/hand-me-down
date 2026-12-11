#!/bin/sh
# Build and run against the named Duo. Install first so the Photos grant applies on a fresh simulator.
set -eu
cd "$(dirname "$0")/.."
xcodegen generate >/dev/null
LOG="${TMPDIR:-/tmp}/snapshotdrawer-test.log"
PRODUCTS=DerivedData/Build/Products/Debug-iphonesimulator
xcrun simctl bootstatus Duo -b >/dev/null
if ! xcodebuild build-for-testing -project SnapshotDrawer.xcodeproj -scheme SnapshotDrawer \
    -derivedDataPath DerivedData -destination 'platform=iOS Simulator,name=Duo' > "$LOG" 2>&1; then
    tail -60 "$LOG"
    exit 1
fi
xcrun simctl install Duo "$PRODUCTS/SnapshotDrawer.app"
xcrun simctl privacy Duo grant photos-add app.snapshotdrawer
CODE=0
TEST_RUNNER_BRING="${TEST_RUNNER_BRING:-$PWD/docs/examples}" \
    xcodebuild test-without-building -project SnapshotDrawer.xcodeproj -scheme SnapshotDrawer \
    -derivedDataPath DerivedData -destination 'platform=iOS Simulator,name=Duo' \
    -parallel-testing-enabled NO >> "$LOG" 2>&1 || CODE=$?
grep -E 'error:|✘|recorded an issue|Test run with|Executed [0-9]+ test|\*\* TEST' "$LOG" | tail -40
exit "$CODE"
