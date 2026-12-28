#!/bin/bash
# Packages "build/Space Labels.app" into build/SpaceLabels.dmg with the usual
# drag-to-Applications layout. Run ./build.sh first.
#
# If these are set, the DMG is also signed, notarized and stapled:
#   SIGN_IDENTITY      "Developer ID Application: Your Name (TEAMID)"
#   NOTARY_PROFILE     a keychain profile created with `xcrun notarytool store-credentials`
set -euo pipefail
cd "$(dirname "$0")"

APP="build/Space Labels.app"
DMG="build/SpaceLabels.dmg"
[[ -d "$APP" ]] || { echo "Missing $APP — run ./build.sh first" >&2; exit 1; }

STAGING="$(mktemp -d)"
trap 'rm -rf "$STAGING"' EXIT
cp -R "$APP" "$STAGING/"
ln -s /Applications "$STAGING/Applications"

rm -f "$DMG"
hdiutil create -volname "Space Labels" -srcfolder "$STAGING" -ov -format UDZO "$DMG" >/dev/null

if [[ -n "${SIGN_IDENTITY:-}" ]]; then
    codesign --force --timestamp --sign "$SIGN_IDENTITY" "$DMG"
    if [[ -n "${NOTARY_PROFILE:-}" ]]; then
        xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
        xcrun stapler staple "$DMG"
    fi
fi

echo "Built $DMG"
