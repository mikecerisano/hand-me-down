#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p ../Checks
dir=$(mktemp -d "$PWD/../Checks/store.XXXXXX")
echo "$dir"
cp "$1" "$dir/candidate.json"
xcrun swiftc -swift-version 6 -warnings-as-errors Swift/{CameraBagStore,ProofEngine,WorkshopRecipe,WorkshopPrint,Flare}.swift Tests/Store/main.swift -o "$dir/check"
"$dir/check" "$dir" new
node Tests/catalog.cjs "$dir/candidate.json" "$dir/reviewed.json"
"$dir/check" "$dir" restart
"$dir/check" "$dir" restore
