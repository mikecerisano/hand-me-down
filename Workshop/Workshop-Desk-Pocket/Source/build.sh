#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
root=$(mktemp -d "$PWD/../build.XXXXXX")
app="$root/Camera Workshop.app"
mkdir -p "$app/Contents"/{MacOS,Resources}
cp Info.plist "$app/Contents/Info.plist"
node review.cjs >&2
python3 Web/bundle.py
cp Web/Workshop.html "$app/Contents/Resources/"
flags=(-O)
if [[ "${1:-}" == "check" ]]; then
  flags=(-O -D CHECKS Tests/RunChecks.swift)
  cp Tests/bridge.js "$app/Contents/Resources/"
fi
xcrun swiftc -target "$(uname -m)-apple-macosx15.0" -warnings-as-errors -swift-version 6 Swift/*.swift "${flags[@]}" -o "$app/Contents/MacOS/Workshop"
icons="$root/Workshop.iconset"
mkdir "$icons"
for n in 16 32 128 256 512;do
  sips -z "$n" "$n" Web/assets/handmedown.png --out "$icons/icon_${n}x${n}.png" >/dev/null
  sips -z "$((2*n))" "$((2*n))" Web/assets/handmedown.png --out "$icons/icon_${n}x${n}@2x.png" >/dev/null
done
iconutil -c icns "$icons" -o "$app/Contents/Resources/Workshop.icns"
codesign --force --sign - --timestamp=none "$app"
codesign --verify --strict "$app"
echo "$app"
