#!/bin/bash
# Local fixtures and small compiler checks. Does not boot a simulator or build an app.
set -euo pipefail
cd "$(dirname "$0")"
ulimit -c 0
for test in shell booth drafts transfer colour; do node "check-$test.cjs"; done
python3 Checks/framing.py
code=App/SnapshotDrawer/Workshop
for unit in Drafts Recovery; do
  cat "$code/Workshop$unit.swift" "Checks/$unit.swift" | xcrun swift -swift-version 6 -
done
(cat "$code/CaptureSequence.swift"; sed '/^@main/d' Checks/Sequence.swift; echo 'await Check.main()') | xcrun swift -swift-version 6 -
echo 'Re-checking archived evidence from the previous sample simulator build'
python3 check-records.py
if [[ -e Build/Build/Intermediates.noindex/SnapshotDrawer.build/Debug-iphonesimulator/SnapshotDrawer.build/Objects-normal/arm64/SnapshotDrawer-dependencies-1.json ]]; then
    python3 Checks/check-types.py WorkshopCapture WorkshopBridge WorkshopRecovery WorkshopDrafts CaptureSequence HandmadeRow WorkshopLook WorkshopCheck WorkshopRecipe WorkshopPrint DeviceCamera SnapshotDrawerApp
    python3 Checks/check-types.py CameraCatalog LookRenderer EditBench ScrapbookView ScrapbookModel Thumbnailer PrintViewer
    python3 Checks/check-types.py WorkshopUITests
    echo 'Focused simulator SDK type checks passed'
else
    echo 'SDK type checks skipped. Rebuild the lab test target to refresh the compiler file lists.'
fi
