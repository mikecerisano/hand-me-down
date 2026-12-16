#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
images=${1:-"images"}
out=$(mktemp -d "$PWD/results.XXXXXX")
echo "$out"
slot() { "$@"; }
slot xcrun swiftc -O -swift-version 6 -warnings-as-errors WorkshopRecipe.swift WorkshopPrint.swift Tests/main.swift -o "$out/proof"
slot "$out/proof" prepare "$out" "$images"
slot node Tests/generate.cjs "$out"
slot "$out/proof" verify "$out" | tee "$out/report.txt"
python3 Tests/proofs.py "$out"
