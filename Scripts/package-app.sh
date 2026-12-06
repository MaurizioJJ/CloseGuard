#!/bin/sh
# Builds CloseGuard.app and installs it to /Applications, then opens it.
#
# CLOSEGUARD_OUTPUT=<folder> builds the download version there instead:
# universal (Apple silicon and Intel), signed ad hoc, not installed or opened.
set -eu

cd "$(dirname "$0")/.."
out="${CLOSEGUARD_OUTPUT:-}"
app="${out:-/Applications}/CloseGuard.app"
tmp=$(mktemp -d)

if [ -n "$out" ]; then archs="arm64 x86_64"; else archs=$(uname -m); fi
for arch in $archs; do
    swiftc -O -swift-version 5 -target "$arch-apple-macos14" main.swift -o "$tmp/CloseGuard-$arch"
done

[ -n "$out" ] || pkill -x CloseGuard 2>/dev/null || true
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
lipo -create "$tmp"/CloseGuard-* -output "$app/Contents/MacOS/CloseGuard"
# Strip debug info: it holds the build machine's source paths.
strip -S -x "$app/Contents/MacOS/CloseGuard"
cp Packaging/Info.plist "$app/Contents/Info.plist"

mkdir -p "$tmp/AppIcon.iconset"
swift Scripts/make-icon.swift "$tmp/AppIcon.iconset"
iconutil -c icns "$tmp/AppIcon.iconset" -o "$app/Contents/Resources/AppIcon.icns"

# A certificate keeps the code identity stable across rebuilds, so the
# Accessibility permission stays. Ad hoc otherwise.
identity=$(security find-identity -v -p codesigning 2>/dev/null |
    awk -F'"' '/Apple Development/ { print $2; exit }')
[ -z "$out" ] || identity=""
codesign --force --sign "${identity:--}" "$app"
codesign --verify --strict "$app"

if [ -n "$out" ]; then echo "Built: $app"; exit 0; fi
open "$app"
echo "Installed: $app"
