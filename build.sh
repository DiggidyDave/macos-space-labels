#!/bin/bash
# Builds "build/Space Labels.app" as a universal (Apple Silicon + Intel) binary.
#
#   ./build.sh            # version from Resources/Info.plist
#   VERSION=1.2.0 ./build.sh
#
# Signs with $SIGN_IDENTITY if set (e.g. "Developer ID Application: …"), otherwise ad-hoc.
set -euo pipefail
cd "$(dirname "$0")"

ARCHS=(--arch arm64 --arch x86_64)
swift build -c release "${ARCHS[@]}"
BIN_DIR="$(swift build -c release "${ARCHS[@]}" --show-bin-path)"

APP="build/Space Labels.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN_DIR/SpaceLabels" "$APP/Contents/MacOS/"
cp Resources/Info.plist "$APP/Contents/"

if [[ -n "${VERSION:-}" ]]; then
    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$APP/Contents/Info.plist"
    /usr/libexec/PlistBuddy -c "Set :CFBundleVersion ${BUILD_NUMBER:-$VERSION}" "$APP/Contents/Info.plist"
fi

if [[ -n "${SIGN_IDENTITY:-}" ]]; then
    codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP"
else
    codesign --force --sign - "$APP"
fi

echo "Built $APP"
