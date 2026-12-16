#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
source ./lab-guard.sh
mkdir -p Checks
python3 Bridge/assemble.py
cd App
xcodegen generate
xcodebuild -quiet -project SnapshotDrawer.xcodeproj -scheme SnapshotDrawer -configuration Debug -destination 'generic/platform=iOS Simulator' -derivedDataPath ../Build -jobs 3 ARCHS=arm64 ONLY_ACTIVE_ARCH=YES CODE_SIGNING_ALLOWED=NO COMPILER_INDEX_STORE_ENABLE=NO build
