#!/bin/sh
# Builds, installs and launches the app in the Duo simulator, then saves a screenshot.
# Usage: scripts/run-sim.sh <closed|open> <output.png> [seconds to wait] [camera id]
# The screenshot includes the screen's real outline and camera hole.
cd "$(dirname "$0")/.."
MODE="${1:-closed}"; OUT="${2:-/tmp/snapshotdrawer.png}"; WAIT="${3:-4}"; CAMERA="${4:-pink-compact}"
xcodegen generate >/dev/null 2>&1
xcodebuild build -project SnapshotDrawer.xcodeproj -scheme SnapshotDrawer \
  -destination 'platform=iOS Simulator,name=Duo' -derivedDataPath DerivedData -quiet 2>&1 | grep -E "error:|BUILD FAILED"
xcrun simctl bootstatus Duo -b >/dev/null 2>&1
xcrun simctl install Duo DerivedData/Build/Products/Debug-iphonesimulator/SnapshotDrawer.app
xcrun simctl launch --terminate-running-process Duo app.snapshotdrawer -hinge "$MODE" -camera "$CAMERA" >/dev/null
sleep "$WAIT"
DISPLAY_ID=1; [ "$MODE" = open ] && DISPLAY_ID=3
xcrun simctl io Duo screenshot --display=$DISPLAY_ID --mask=black "$OUT" >/dev/null 2>&1
echo "$OUT"
