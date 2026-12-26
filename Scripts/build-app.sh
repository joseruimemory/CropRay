#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release --product CropRayApp
BIN="$(swift build -c release --show-bin-path)"

APP="build/Crop Ray.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp -f "$BIN/CropRayApp" "$APP/Contents/MacOS/CropRay"
cp -f Resources/Info.plist "$APP/Contents/Info.plist"

# Localisation: the String Catalog (PT-PT source, English) is compiled into <lang>.lproj, as Xcode does. PT-PT is the
# source language, so its table holds only what differs from the keys (plurals); pt gets the same text as pt-PT.
xcrun xcstringstool compile Resources/Localizable.xcstrings --output-directory "$APP/Contents/Resources"
mkdir -p "$APP/Contents/Resources/pt-PT.lproj"
[ -f "$APP/Contents/Resources/pt-PT.lproj/Localizable.strings" ] || \
  printf '/* PT-PT is the source language: the keys are the text. */\n' > "$APP/Contents/Resources/pt-PT.lproj/Localizable.strings"
rm -rf "$APP/Contents/Resources/pt.lproj"
cp -R "$APP/Contents/Resources/pt-PT.lproj" "$APP/Contents/Resources/pt.lproj"

if [ -d Resources/PrivateIcons/AppIcon.icon ]; then
  xcrun actool "$PWD/Resources/PrivateIcons/AppIcon.icon" --compile "$PWD/$APP/Contents/Resources" --platform macosx \
    --minimum-deployment-target 14.0 --app-icon AppIcon \
    --output-partial-info-plist "$(mktemp -d)/partial.plist" >/dev/null
  cp -f Resources/PrivateIcons/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
  cp -f Resources/PrivateIcons/AppIconOpen_Light.png Resources/PrivateIcons/AppIconOpen_Dark.png "$APP/Contents/Resources/"
fi

# Signature. With RAYGUN_SIGN_IDENTITY set to a Developer ID ("Developer ID Application: …"), the app is signed with
# the hardened runtime and a secure timestamp, as notarisation requires; the same variable serves all 13 Ray Guns.
# Without it, the signature is ad hoc: the app runs on this Mac only and cannot be notarised.
if [ -n "${RAYGUN_SIGN_IDENTITY:-}" ]; then
  codesign --force --options runtime --timestamp --sign "$RAYGUN_SIGN_IDENTITY" "$APP"
  echo "Built $APP (signed: $RAYGUN_SIGN_IDENTITY, hardened runtime, timestamp)"
else
  echo "warning: RAYGUN_SIGN_IDENTITY is not set: signing ad hoc (this Mac only, not notarisable)" >&2
  codesign --force --sign - --timestamp=none "$APP"
  echo "Built $APP (signed: ad hoc)"
fi
