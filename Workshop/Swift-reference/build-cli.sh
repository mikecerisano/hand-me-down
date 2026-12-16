#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
out=$(mktemp -d "$PWD/cli-build.XXXXXX")
xcrun swiftc -O -warnings-as-errors -swift-version 6 WorkshopRecipe.swift WorkshopPrint.swift CLI/main.swift -o "$out/workshop-proof"
echo "$out/workshop-proof"
