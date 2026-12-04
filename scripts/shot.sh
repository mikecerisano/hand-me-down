#!/bin/sh
# Launches the already-installed app in the Duo simulator with the given launch arguments and saves a screenshot.
# Usage: scripts/shot.sh <output.png> [launch arguments...]      Add BUILD=1 to rebuild and reinstall first.
cd "$(dirname "$0")/.."
OUT="$1"; shift
if [ -n "$BUILD" ]; then
  xcodegen generate >/dev/null 2>&1
  if xcodebuild build -project SnapshotDrawer.xcodeproj -scheme SnapshotDrawer -destination 'platform=iOS Simulator,name=Duo' \
       -derivedDataPath DerivedData -quiet 2>&1 | grep -E " error:|BUILD FAILED"; then exit 1; fi
  xcrun simctl install Duo DerivedData/Build/Products/Debug-iphonesimulator/SnapshotDrawer.app
fi
xcrun simctl launch --terminate-running-process Duo app.snapshotdrawer -hinge closed "$@" >/dev/null
sleep "${WAIT:-6}"
xcrun simctl io Duo screenshot --display="${DISPLAY_ID:-1}" --mask=black "$OUT" >/dev/null 2>&1
sips -Z 1100 -s format jpeg "$OUT" --out "${OUT%.png}.jpg" >/dev/null
