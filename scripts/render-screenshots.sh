#!/bin/bash
# Re-renders the README screenshots into docs/screenshots (WebP, light and dark).
# The app draws itself off-screen from sample data (see Sources/MaintainMyMac/App/Screenshots.swift),
# so nothing from the Mac that runs this ends up in the images. Needs `cwebp` (brew install webp).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# The sidebar shows "v<version> (Build <n>)", as the installed app does. Pass BUILD_NUMBER
# for the commit the images will land in (build.sh counts commits the same way).
VERSION="${VERSION:-$(sed -n 's/^VERSION="\${VERSION:-\(.*\)}"$/\1/p' "$ROOT/build.sh")}"
BUILD_NUMBER="${BUILD_NUMBER:-$(git -C "$ROOT" rev-list --count HEAD)}"
LABEL=(-appVersion "$VERSION" -appBuild "$BUILD_NUMBER")

swift build --package-path "$ROOT" -c debug
"$ROOT/.build/debug/MaintainMyMac" --render-screenshots "$TMP/dark" "${LABEL[@]}"
"$ROOT/.build/debug/MaintainMyMac" --render-screenshots "$TMP/light" --light "${LABEL[@]}"

mkdir -p "$ROOT/docs/screenshots"
for appearance in dark light; do
    for png in "$TMP/$appearance"/*.png; do
        name="$(basename "${png%.png}")"
        cwebp -quiet -q 95 -alpha_q 100 -m 6 -sharp_yuv "$png" -o "$ROOT/docs/screenshots/$name-$appearance.webp"
    done
done
ls -lh "$ROOT/docs/screenshots"
