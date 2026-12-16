#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
source ./lab-guard.sh
mkdir -p Checks
kind=${1:-phone}
source ./lab-device.sh
python3 Bridge/assemble.py
cd App
xcodegen generate
xcrun simctl bootstatus "$id" -b >/dev/null
trap 'xcrun simctl shutdown "$id" || true' EXIT
xcodebuild -project SnapshotDrawer.xcodeproj -scheme SnapshotDrawer -configuration Debug -destination "platform=iOS Simulator,id=$id" -derivedDataPath ../Build -jobs 3 -parallel-testing-enabled NO -only-testing:WorkshopUITests/WorkshopUITests ARCHS=arm64 COMPILER_INDEX_STORE_ENABLE=NO test
