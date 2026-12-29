#!/bin/sh
# Builds mac/build/Reel Studio.app, signed for this Mac only.
# With --demo: a separate "Reel Studio Demo" that opens with sample reels and never touches real data.
set -eu
cd "$(dirname "$0")/.."
version=$(cat VERSION)
name="Reel Studio" id=com.eslambahaa.reelstudio config=release environment=""
if [ "${1:-}" = "--demo" ]; then
  name="Reel Studio Demo" id=com.eslambahaa.reelstudio.demo config=debug
  environment="<key>LSEnvironment</key><dict><key>REELSTUDIO_DEMO</key><string>1</string></dict>"
fi
# Without licence.pub the app asks for no purchase key, and without feed.url it never looks for a newer version.
if [ "${1:-}" != "--demo" ]; then
  [ ! -s licence.pub ] || environment="$environment<key>ReelStudioLicenceKey</key><string>$(tr -d '[:space:]' < licence.pub)</string>"
  [ ! -s feed.url ] || environment="$environment<key>ReelStudioFeed</key><string>$(tr -d '[:space:]' < feed.url)</string>"
fi
app="build/$name.app"
swift build -c "$config" --product ReelStudio
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$(swift build -c "$config" --show-bin-path)/ReelStudio" "$app/Contents/MacOS/ReelStudio"
strip -S "$app/Contents/MacOS/ReelStudio"  # debug symbols hold the paths of the Mac that built it
cp -R Sources/ReelStudio/Resources/Fonts "$app/Contents/Resources/Fonts"
cp -R Sources/ReelStudio/Resources/Icons "$app/Contents/Resources/Icons"
cp -R Sources/ReelStudio/Resources/Guide "$app/Contents/Resources/Guide"  # Meta's pages, for the connect screens
cp AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
cp ../worker/worker.js "$app/Contents/Resources/worker.js"  # installed on the customer's account as it is
for icon in $(sed -n 's/^  case \([a-z, ]*\)$/\1/p' Sources/ReelStudio/Icon.swift | tr -d ','); do
  [ -s "$app/Contents/Resources/Icons/$icon.svg" ] || { echo "Missing icon: $icon" >&2; exit 1; }
done
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>$name</string>
  <key>CFBundleDisplayName</key><string>$name</string>
  <key>CFBundleIdentifier</key><string>$id</string>
  <key>CFBundleExecutable</key><string>ReelStudio</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleShortVersionString</key><string>$version</string>
  <key>CFBundleVersion</key><string>$version</string>
  <key>CFBundleDevelopmentRegion</key><string>ar</string>
  <key>CFBundleLocalizations</key><array><string>ar</string></array>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>ReelStudioBuilt</key><string>$(date -u +%Y-%m-%d)</string>
  $environment
</dict></plist>
PLIST
plutil -lint "$app/Contents/Info.plist" > /dev/null
if [ -n "${SIGN_ID:-}" ]; then
  codesign --force --options runtime --timestamp -s "$SIGN_ID" "$app"
else
  codesign --force --options runtime -s - "$app"
fi
codesign --verify --strict "$app"
echo "Built $app ($version)"
