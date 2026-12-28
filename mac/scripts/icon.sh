#!/bin/sh
# Makes mac/AppIcon.icns from scripts/icon.swift. Needed only when the logo changes.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -parse-as-library -O -target "$(uname -m)-apple-macos15.0" -o "$work/draw" scripts/icon.swift
"$work/draw" "$work/icon.png"
mkdir "$work/AppIcon.iconset"
for size in 16 32 128 256 512; do
  sips -z $size $size "$work/icon.png" --out "$work/AppIcon.iconset/icon_${size}x${size}.png" > /dev/null
  sips -z $((size * 2)) $((size * 2)) "$work/icon.png" --out "$work/AppIcon.iconset/icon_${size}x${size}@2x.png" > /dev/null
done
iconutil -c icns "$work/AppIcon.iconset" -o AppIcon.icns
echo "Made AppIcon.icns"
