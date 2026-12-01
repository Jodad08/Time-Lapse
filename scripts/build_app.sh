#!/usr/bin/env bash
# Builds Time-Lapse.app (universal: Apple Silicon + Intel) and packages it as a .dmg.
# Requires macOS with Xcode or the Xcode Command Line Tools.
#   ./scripts/build_app.sh            -> build/Time-Lapse.app, build/Time-Lapse-<version>.dmg
#   VERSION=1.2.0 ./scripts/build_app.sh
set -euo pipefail

cd "$(dirname "$0")/.."

APP_NAME="Time-Lapse"
EXECUTABLE="TimeLapse"
VERSION="${VERSION:-1.0.0}"
BUILD_NUMBER="${BUILD_NUMBER:-1}"
BUILD_DIR="build"
APP="$BUILD_DIR/$APP_NAME.app"
DMG="$BUILD_DIR/$APP_NAME-$VERSION.dmg"

rm -rf "$BUILD_DIR"
mkdir -p "$BUILD_DIR"

echo "==> Compiling (arm64 + x86_64)"
swift build -c release --arch arm64 --arch x86_64
BIN_DIR="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)"

echo "==> Assembling $APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/$EXECUTABLE" "$APP/Contents/MacOS/$EXECUTABLE"
sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD_NUMBER/" Resources/Info.plist > "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"

echo "==> Generating icon"
ICONSET="$BUILD_DIR/AppIcon.iconset"
if swift scripts/make_icon.swift "$BUILD_DIR/icon_1024.png"; then
    mkdir -p "$ICONSET"
    for s in 16 32 128 256 512; do
        sips -z "$s" "$s" "$BUILD_DIR/icon_1024.png" --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
        sips -z $((s * 2)) $((s * 2)) "$BUILD_DIR/icon_1024.png" --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
    done
    iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
else
    echo "warning: icon generation failed; continuing without an icon" >&2
fi

echo "==> Signing (ad-hoc)"
codesign --force --deep --sign - "$APP"
codesign --verify --verbose "$APP"
lipo -info "$APP/Contents/MacOS/$EXECUTABLE"

echo "==> Creating $DMG"
STAGE="$BUILD_DIR/dmg"
mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
for attempt in 1 2 3 4 5; do
    if hdiutil create -volname "$APP_NAME" -srcfolder "$STAGE" -ov -format UDZO "$DMG"; then
        break
    fi
    if [ "$attempt" -eq 5 ]; then
        echo "hdiutil failed" >&2
        exit 1
    fi
    echo "hdiutil failed, retrying ($attempt)..." >&2
    sleep $((attempt * 3))
done

echo "==> Done: $DMG"
