#!/bin/bash
# The iPhone test app (#1023), which finds out whether a phone's mobile data can be counted (#1022).
#
#   Scripts/iphone-test.sh sim         builds it for the simulator; prints the app's path
#   Scripts/iphone-test.sh archive     builds and signs it for TestFlight; prints the .ipa's path
#   Scripts/iphone-test.sh testflight  …and uploads it
#
# It needs Xcode and xcodegen. To sign: the Apple Distribution certificate in the login keychain and
# the two App Store profiles project.yml names. To upload: ASC_KEY_ID and ASC_ISSUER, the App Store
# Connect key's names, from the environment or ~/.config/networkmonitor-ios/testflight.env; altool
# finds the key itself in ~/.appstoreconnect/private_keys. Neither is ever printed or kept here.
set -euo pipefail
cd "$(dirname "$0")/.."

if [[ -z "${DEVELOPER_DIR:-}" ]]; then
  xcode="$(ls -d /Applications/Xcode*.app 2>/dev/null | tail -1)"
  [[ -n "$xcode" ]] || { echo "iphone-test: needs Xcode in /Applications" >&2; exit 1; }
  export DEVELOPER_DIR="$xcode/Contents/Developer"
fi
out="$PWD/build/iphone"

xcode_build() {
  # Joined with &&: inside $(…), bash leaves `set -e` off.
  mkdir -p "$out" && xcodegen generate --quiet --spec iPhone/project.yml &&
  xcodebuild -project iPhone/PhoneTest.xcodeproj -scheme PhoneTest -derivedDataPath "$out" -quiet "$@"
}

archive() {
  rm -rf "$out/PhoneTest.xcarchive" "$out/export" &&
  # TestFlight takes each build number once.
  xcode_build -configuration Release -destination "generic/platform=iOS" \
    -archivePath "$out/PhoneTest.xcarchive" CURRENT_PROJECT_VERSION="$(date -u +%Y%m%d.%H%M)" archive >&2 &&
  xcodebuild -exportArchive -archivePath "$out/PhoneTest.xcarchive" -exportPath "$out/export" \
    -exportOptionsPlist iPhone/ExportOptions.plist -quiet >&2 &&
  echo "$out/export/PhoneTest.ipa"
}

case "${1:-}" in
  sim)
    xcode_build -configuration Debug -destination "generic/platform=iOS Simulator" build >&2
    echo "$out/Build/Products/Debug-iphonesimulator/PhoneTest.app"
    ;;
  archive) archive ;;
  testflight)
    names="$HOME/.config/networkmonitor-ios/testflight.env"
    # shellcheck source=/dev/null
    [[ ! -f "$names" ]] || . "$names"
    [[ -n "${ASC_KEY_ID:-}" && -n "${ASC_ISSUER:-}" ]] || { echo "iphone-test: set ASC_KEY_ID and ASC_ISSUER, or put them in $names" >&2; exit 1; }
    ipa="$(archive)"
    xcrun altool --upload-app --type ios -f "$ipa" --apiKey "$ASC_KEY_ID" --apiIssuer "$ASC_ISSUER"
    ;;
  *) sed -n '2,11p' "$0"; exit 1 ;;
esac
