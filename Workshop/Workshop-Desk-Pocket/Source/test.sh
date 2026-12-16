#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p ../Checks
out=$(mktemp -d "$PWD/../Checks/run.XXXXXX")
echo "$out"
app=$(/bin/bash build.sh check)
echo "$app"
python3 - "$app/Contents/MacOS/Workshop" "$out" <<'PY'
import subprocess,sys
p=subprocess.run(sys.argv[1:],timeout=95)
sys.exit(p.returncode)
PY
