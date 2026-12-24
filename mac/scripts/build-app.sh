#!/bin/sh
# Builds mac/build/Reel Studio.app, signed for this Mac only.
set -eu
cd "$(dirname "$0")/.."
version=$(cat VERSION)
app="build/Reel Studio.app"
swift build -c release --product ReelStudio
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/ReelStudio" "$app/Contents/MacOS/ReelStudio"
cp -R Sources/ReelStudio/Resources/Fonts "$app/Contents/Resources/Fonts"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Reel Studio</string>
  <key>CFBundleDisplayName</key><string>Reel Studio</string>
  <key>CFBundleIdentifier</key><string>com.eslambahaa.reelstudio</string>
  <key>CFBundleExecutable</key><string>ReelStudio</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$version</string>
  <key>CFBundleVersion</key><string>$version</string>
  <key>CFBundleDevelopmentRegion</key><string>ar</string>
  <key>CFBundleLocalizations</key><array><string>ar</string></array>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
plutil -lint "$app/Contents/Info.plist" > /dev/null
codesign --force --options runtime -s - "$app"
codesign --verify --strict "$app"
echo "Built $app ($version)"
