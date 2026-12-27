#!/bin/sh
# Makes the file customers download: signed, checked by Apple, in a disk image.
# Needs an Apple developer account. Not tried yet: written before there is one.
#   SIGN_ID="Developer ID Application: ..." NOTARY_PROFILE=reel-studio ./scripts/release.sh
# NOTARY_PROFILE is made once with: xcrun notarytool store-credentials reel-studio
set -eu
cd "$(dirname "$0")/.."
: "${SIGN_ID:?the name of the Developer ID certificate}" "${NOTARY_PROFILE:?the notarytool profile}"
# Without it anyone could use this build, and with a wrong one no customer could.
[ -s licence.pub ] && [ "$(tr -d '[:space:]' < licence.pub)" = "$(swift run -q licence-tool public)" ] || {
  echo "licence.pub is missing, or is not the public half of your signing key" >&2; exit 1; }
[ -z "$(git status --porcelain)" ] || { echo "There are changes that are not committed" >&2; exit 1; }
./scripts/build-app.sh
version=$(cat VERSION) app="build/Reel Studio.app" image="build/Reel Studio $(cat VERSION).dmg"
rm -rf build/image "$image"
mkdir build/image
cp -R "$app" build/image/
ln -s /Applications build/image/Applications
hdiutil create -volname "Reel Studio" -srcfolder build/image -format UDZO "$image"
rm -rf build/image
codesign --force --timestamp -s "$SIGN_ID" "$image"
xcrun notarytool submit "$image" --keychain-profile "$NOTARY_PROFILE" --wait
xcrun stapler staple "$image"
spctl --assess --type open --context context:primary-signature --verbose "$image"
echo "Ready: $image ($version)"
