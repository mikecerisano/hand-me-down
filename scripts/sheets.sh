#!/bin/sh
# Screenshots all ten cameras into <dir> and lays them out on three contact sheets (sheet0-2.jpg).
# Usage: scripts/sheets.sh <dir> [extra launch arguments]     BUILD=1 rebuilds first.
cd "$(dirname "$0")/.."
OUT="$1"; shift; mkdir -p "$OUT"
FIRST=1
for C in pink-compact silver-brick disposable instant flip-phone camcorder toy bw-rangefinder tough superzoom; do
  if [ -n "$FIRST" ]; then scripts/shot.sh "$OUT/$C.png" -camera $C "$@" || exit 1; FIRST=; else BUILD= scripts/shot.sh "$OUT/$C.png" -camera $C "$@"; fi
done
python3 - "$OUT" <<'PY'
import sys
from PIL import Image
S=sys.argv[1]+'/'
ids=['pink-compact','silver-brick','disposable','instant','flip-phone','camcorder','toy','bw-rangefinder','tough','superzoom']
for n,group in enumerate([ids[:4],ids[4:8],ids[8:]]):
    ims=[Image.open(S+i+'.jpg').resize((760,522)) for i in group]
    sheet=Image.new('RGB',(1520,522*((len(ims)+1)//2)))
    for k,im in enumerate(ims): sheet.paste(im,((k%2)*760,(k//2)*522))
    sheet.save(S+f'sheet{n}.jpg',quality=85)
PY
