#!/bin/bash
# Builds MaintainMyMac and assembles a proper macOS .app bundle.
# Usage: ./build.sh [debug|release]   (default: release)
# Environment (all optional):
#   VERSION=1.2.3          version written to Info.plist (default 26.0.1)
#   BUILD_NUMBER=42        build number shown as "v26.0 (Build 42)" (default: the number of commits)
#   UNIVERSAL=1            one binary for Apple silicon and Intel (needs Xcode)
#   SIGN_IDENTITY="Developer ID Application: …"   sign with hardened runtime instead of ad-hoc
set -euo pipefail

CONFIG="${1:-release}"
APP_NAME="Maintain My Mac"
BUNDLE_ID="app.maintainmymac"
EXEC_NAME="MaintainMyMac"
ROOT="$(cd "$(dirname "$0")" && pwd)"
APP_DIR="$ROOT/build/$APP_NAME.app"
VERSION="${VERSION:-26.0.1}"
BUILD_NUMBER="${BUILD_NUMBER:-$(git -C "$ROOT" rev-list --count HEAD 2>/dev/null || echo 1)}"

ARCH_FLAGS=()
if [[ "${UNIVERSAL:-0}" == "1" ]]; then ARCH_FLAGS=(--arch arm64 --arch x86_64); fi

echo "▸ Compiling ($CONFIG${UNIVERSAL:+, universal})…"
swift build -c "$CONFIG" ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"}
BUILD_DIR="$(swift build -c "$CONFIG" ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"} --show-bin-path)"

echo "▸ Assembling app bundle…"
rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS"
mkdir -p "$APP_DIR/Contents/Resources"

cp "$BUILD_DIR/$EXEC_NAME" "$APP_DIR/Contents/MacOS/$EXEC_NAME"
cp "$ROOT/Resources/AppIcon.icns" "$APP_DIR/Contents/Resources/AppIcon.icns"

cat > "$APP_DIR/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>$APP_NAME</string>
    <key>CFBundleDisplayName</key><string>$APP_NAME</string>
    <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
    <key>CFBundleExecutable</key><string>$EXEC_NAME</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>NSHumanReadableCopyright</key><string>MIT License · The Maintain My Mac Contributors</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$BUILD_NUMBER</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
    <key>NSAppleEventsUsageDescription</key>
    <string>Maintain My Mac quits or relaunches apps when you free up memory or clean an app's data.</string>
    <key>NSDesktopFolderUsageDescription</key><string>Used to scan for large user files.</string>
    <key>NSDocumentsFolderUsageDescription</key><string>Used to scan for large user files.</string>
    <key>NSDownloadsFolderUsageDescription</key><string>Used to scan for large user files.</string>
</dict>
</plist>
PLIST

if [[ -n "${SIGN_IDENTITY:-}" ]]; then
    echo "▸ Signing with ${SIGN_IDENTITY}…"
    codesign --force --options runtime --timestamp \
        --entitlements "$ROOT/Resources/MaintainMyMac.entitlements" \
        --sign "$SIGN_IDENTITY" "$APP_DIR"
else
    # Ad-hoc sign so the app launches on the Mac that built it.
    codesign --force --sign - "$APP_DIR"
fi

echo "✓ Built: $APP_DIR"
echo "  Run with: open \"$APP_DIR\"   (or: \"$APP_DIR/Contents/MacOS/$EXEC_NAME\")"
