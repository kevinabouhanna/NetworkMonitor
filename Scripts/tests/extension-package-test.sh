#!/bin/bash
# Scripts/extension-package.sh (#299): the zip holds the extension as it ships, its manifest
# without `key`, and nothing from the store's folder or the tests; the same folder makes the
# same zip.
set -euo pipefail

cd "$(dirname "$0")/../.."

fail() { echo "extension-package-test: $*" >&2; exit 1; }

zip=$(Scripts/extension-package.sh)
first=$(shasum "$zip" | cut -d' ' -f1)
[ "$(shasum "$(Scripts/extension-package.sh)" | cut -d' ' -f1)" = "$first" ] || fail "two runs made different zips"

files=$(unzip -Z1 "$zip")
for wanted in manifest.json background.js content.js youtube.js lib/rules.js picker/picker.js popup/popup.html \
              _locales/en/messages.json _locales/zh_CN/messages.json icons/icon-128.png; do
  grep -qx "$wanted" <<<"$files" || fail "$wanted is missing"
done
if grep -qE '(^|/)(store|test|node_modules)/|\.DS_Store' <<<"$files"; then fail "it holds more than the extension"; fi
[ "$(unzip -Z1 "$zip" | wc -l)" -eq "$(cd Extension/Chrome && find . -type f ! -name .DS_Store | wc -l)" ] \
  || fail "it doesn't hold every file of Extension/Chrome"

manifest=$(unzip -p "$zip" manifest.json)
if grep -q '"key"' <<<"$manifest"; then fail "the manifest still has its key"; fi
python3 -I -c 'import json, sys; m = json.loads(sys.stdin.read()); assert m["manifest_version"] == 3 and m["version"]' \
  <<<"$manifest" || fail "the manifest isn't the extension's"

echo "extension-package-test: ok ($(basename "$zip"), $(wc -l <<<"$files" | tr -d ' ') files)"
