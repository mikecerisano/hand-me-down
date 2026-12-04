#!/bin/sh
# Screenshots the given camera bodies in the simulator (one build, then a relaunch per camera).
# Usage: scripts/shoot-bodies.sh <output dir> <camera id>...
# EXTRA_ARGS adds launch arguments to every camera after the first, for example: EXTRA_ARGS='-tilt 0.6,0.3'
cd "$(dirname "$0")/.."
OUT="$1"; shift
mkdir -p "$OUT"
FIRST="$1"
scripts/run-sim.sh closed "$OUT/$FIRST.png" 4 "$FIRST" >/dev/null || exit 1
shift
for CAMERA in "$@"; do
  xcrun simctl launch --terminate-running-process Duo app.snapshotdrawer -hinge closed -camera "$CAMERA" $EXTRA_ARGS >/dev/null
  sleep 4
  xcrun simctl io Duo screenshot --display=1 --mask=black "$OUT/$CAMERA.png" >/dev/null 2>&1
done
ls "$OUT"
