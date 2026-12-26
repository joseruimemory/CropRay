#!/bin/bash
# Brings Resources/Localizable.xcstrings up to date with the strings the code shows, as Xcode does for its projects.
# It builds the app with the compiler's string extraction (type-checked keys, the same as Xcode's) and syncs the
# catalog: new keys arrive without English, keys no longer in the code are marked stale. Then add the English
# (LocalizationCatalogTests lists what is missing; LocalizationCoverageTests fails while a key is absent).
# Needs Xcode's command-line tools. Run from anywhere: ./Scripts/l10n-extract.sh
set -euo pipefail
cd "$(dirname "$0")/.."

PRODUCT=CropRayApp
OUT="$(mktemp -d)"
BUILD="$(mktemp -d)"
trap 'rm -rf "$OUT" "$BUILD"' EXIT

swift build --build-path "$BUILD" --product "$PRODUCT" \
  -Xswiftc -emit-localized-strings -Xswiftc -emit-localized-strings-path -Xswiftc "$OUT"
xcrun xcstringstool sync Resources/Localizable.xcstrings --stringsdata "$OUT"/*.stringsdata
echo "Synced Resources/Localizable.xcstrings from $(ls "$OUT"/*.stringsdata | wc -l | tr -d ' ') source files."
