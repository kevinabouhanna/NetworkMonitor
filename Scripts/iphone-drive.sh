#!/bin/bash
# Runs one step of the counting test on a real iPhone, over its cable (#1036).
#
#   Scripts/iphone-drive.sh counters           the phone's counters, nothing opened
#   Scripts/iphone-drive.sh settings           what Settings › Cellular says for this period
#   Scripts/iphone-drive.sh download <bytes>   downloads that much over mobile data (300 MB at most)
#   Scripts/iphone-drive.sh reach              whether mobile data answers at all
#   Scripts/iphone-drive.sh datatest           opens Data Test, so it takes a reading
#
# Prints JSON lines. It needs the phone unlocked, with Developer Mode on, Xcode, xcodegen, and the
# development profile iPhone/Driver/project.yml names. IPHONE_UDID picks the phone.
set -euo pipefail
cd "$(dirname "$0")/.."

if [[ -z "${DEVELOPER_DIR:-}" ]]; then
  xcode="$(ls -d /Applications/Xcode*.app 2>/dev/null | tail -1)"
  [[ -n "$xcode" ]] || { echo "iphone-drive: needs Xcode in /Applications" >&2; exit 1; }
  export DEVELOPER_DIR="$xcode/Contents/Developer"
fi
[[ -n "${IPHONE_UDID:-}" ]] || { echo "iphone-drive: set IPHONE_UDID (xcrun xctrace list devices)" >&2; exit 1; }

case "${1:-}" in
  counters) step=testCounters ;;
  settings) step=testSettings ;;
  settings-shown) step=testSettingsShown ;;
  datatest) step=testDataTest ;;
  reach)    step=testReach ;;
  vpn)      step=testVPN ;;
  vpn-on)   step=testVPNOn ;;
  no-vpn)   step=testWithoutVPN; export TEST_RUNNER_DRIVE_BYTES="${2:?how many bytes}" ;;
  wifi-on)  step=testWiFiOn ;;
  whatsapp-dry) step=testWhatsAppDryRun ;;
  whatsapp) step=testWhatsApp; export TEST_RUNNER_DRIVE_BYTES="${2:?how many bytes}" ;;
  download) step=testDownload; export TEST_RUNNER_DRIVE_BYTES="${2:?how many bytes}"
    TEST_RUNNER_DRIVE_ADDRESS="$(dig +short +time=3 speed.cloudflare.com A | grep -m1 -E '^[0-9.]+$')"
    export TEST_RUNNER_DRIVE_ADDRESS ;;
  *) sed -n '2,12p' "$0"; exit 1 ;;
esac

out="$PWD/build/iphone-driver"
mkdir -p "$out"
xcodegen generate --quiet --spec iPhone/Driver/project.yml
if ! xcodebuild test -project iPhone/Driver/PhoneDriver.xcodeproj -scheme PhoneDriver -derivedDataPath "$out" \
  -destination "id=$IPHONE_UDID" -only-testing:"PhoneDriver/PhoneDriver/$step" >"$out/last.log" 2>&1; then
  grep -E "error:|Error Domain|failed" "$out/last.log" | head -15 >&2 || true
  echo "iphone-drive: $step failed (whole log: $out/last.log)" >&2
  grep -o "DRIVE {.*" "$out/last.log" | sed 's/^DRIVE //' || true
  exit 1
fi
grep -o "DRIVE {.*" "$out/last.log" | sed 's/^DRIVE //'
