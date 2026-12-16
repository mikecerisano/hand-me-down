#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
source ./lab-guard.sh
mkdir -p Checks/current
kind=$1; shift
source ./lab-device.sh
bundle=local.handmedown.lab.workshop
app="$PWD/Build/Build/Products/Debug-iphonesimulator/SnapshotDrawer.app"
test -f "$app/Mobile.html"
xcrun simctl bootstatus "$id" -b > "Checks/$kind-boot.log"
trap 'xcrun simctl shutdown "$id" || true' EXIT
if [[ "$kind" == "duo" ]];then
  xcrun simctl io "$id" enumerate >Checks/displays.txt 2>&1
  xcrun simctl io "$id" screenConfig --display=primary power off
  xcrun simctl io "$id" screenConfig --display=primary-1 power on
fi
xcrun simctl install "$id" "$app"
for mode in "$@"; do
  shot="Checks/current/$kind-$mode"
  args=(-library workshop -padDrawer YES -hinge absent -bagFirst YES -workshopTest "$mode")
  case "$mode" in
    drawer) args=(-library workshop -padDrawer YES -hinge absent -inspectLab YES);;
    audit-live) args=(-library live-fixture -padDrawer YES -hinge absent -inspectLab YES -viewFirst YES);;
    viewer) args=(-library workshop -padDrawer YES -hinge absent -inspectLab YES -viewFirst YES);;
    sideways) args=(-library workshop -padDrawer YES -hinge absent -sideways YES -bagFirst YES -workshopTest layout);;
    inner|innerLens) tab=layout; if [[ "$mode" == "innerLens" ]];then tab=lens;fi
      args=(-library workshop -padDrawer YES -hinge absent -sideways YES -innerPreview YES -bagFirst YES -workshopTest "$tab");;
    canvas) args=(-library workshop -bagFirst YES -canvas YES -hinge open -workshopTest layout);;
  esac
  : >"$shot.stderr"
  xcrun simctl launch --terminate-running-process --stdout="$PWD/$shot.stdout" --stderr="$PWD/$shot.stderr" "$id" "$bundle" "${args[@]}"
  for j in {1..35};do
    if grep -Eq 'Workshop test finished|AUDIT complete|AUDIT failed' "$shot.stderr" 2>/dev/null;then break;fi
    if [[ "$mode" == "shelf" && "$j" == "14" ]];then break;fi
    sleep 0.45
  done
  if [[ "$mode" != "shelf" ]] && { ! grep -Eq "Workshop test finished|AUDIT complete" "$shot.stderr" || grep -Eq "AUDIT failed|Workshop load error" "$shot.stderr"; }; then
    echo "No successful completion for $shot" >&2
    exit 1
  fi
  sleep 1
  if [[ "$kind" == "duo" ]];then
    xcrun simctl io "$id" screenshot --display=primary-1 "$shot.png"
    if [[ $(stat -f %z "$shot.png") -lt 150000 ]]; then
      echo "Possible blank inner display. Do not count $shot as visual coverage." >&2
    fi
  else
    xcrun simctl io "$id" screenshot "$shot.png"
  fi
  container=$(xcrun simctl get_app_container "$id" "$bundle" data)
  python3 - "$container" "$shot" <<'PY'
import json,sys,glob,pathlib
root=pathlib.Path(sys.argv[1])
bag=list(root.glob('Library/Application Support/*/Bag/*.json'))
fixture="live-fixture" if sys.argv[2].endswith("audit-live") else "workshop"
index=root/("tmp/Library-"+fixture)/"index.json"
items=json.loads(index.read_text()) if index.exists() else []
if fixture=="live-fixture":
 assert items and items[-1].get("printNumber",0)>0 and items[-1]['originalFilename'].endswith(".heic")
print(sys.argv[2],len(bag),'recipes',len(items),'prints')
if index.exists():pathlib.Path(sys.argv[2]+'.json').write_bytes(index.read_bytes())
PY
done
