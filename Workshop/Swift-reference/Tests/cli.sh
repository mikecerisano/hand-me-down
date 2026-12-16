#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
exe="$1"
out=$(mktemp -d "$PWD/test-cli.XXXXXX")
echo "$out"
render() { "$exe" "$@"; }
render examples/night-shift.json images/neon.jpg "$out/night.png"
render examples/rink-rat-98.json images/dogs.jpg "$out/portrait.png"
render examples/sunroom.json images/pub.jpg "$out/pub.png"
render examples/rink-rat-98.json images/dogs.jpg "$out/repeat.png"
cmp "$out/portrait.png" "$out/repeat.png"
if render examples/night-shift.json images/neon.jpg "$out/portrait.png"; then exit 1; fi
cmp "$out/portrait.png" "$out/repeat.png"
sed 's/"grain": 62/"grain": 120/' examples/night-shift.json > "$out/invalid.json"
if render "$out/invalid.json" images/neon.jpg "$out/no-output.png"; then exit 1; fi
if render examples/sunroom.json examples/night-shift.json "$out/no-output.png"; then exit 1; fi
test ! -e "$out/no-output.png"
python3 - "$out" <<'PY'
import sys,struct,pathlib
for name,size in [('pub',1000),('night',418),('portrait',750)]:
 data=(pathlib.Path(sys.argv[1])/(name+'.png')).read_bytes()
 assert data[:8]==b'\x89PNG\r\n\x1a\n' and struct.unpack('>II',data[16:24])==(1000,size)
 p=8
 while p<len(data):
  tag=data[p+4:p+8]
  assert tag in (b'IHDR',b'sRGB',b'IDAT',b'eXIf',b'IEND')
  if tag==b'eXIf':
   # ImageIO generates a colour-space tag and the output width and height.
   # Compare the entire generated directory, ruling out any source tags.
   block=bytes.fromhex('4d4d002a00000008000187690004000000010000001a000000000003a00100030000000100010000a002000400000001000003e8a003000400000001')+struct.pack('>II',size,0)
   assert data[p+8:p+8+int.from_bytes(data[p:p+4],'big')]==block
  p+=12+int.from_bytes(data[p:p+4],'big')
print('Three frame sizes passed. Only output size and sRGB metadata present. Repeat, overwrite and invalid-input checks passed.')
PY
