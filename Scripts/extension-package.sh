#!/bin/bash
# Packages Extension/Chrome for the Chrome Web Store (#299): build/NetworkMonitor-Chrome-<version>.zip,
# the folder as it ships, without `key`. The key fixes the ID of a copy loaded from the folder;
# the store item has its own, and its public key goes in `key` once it exists, so both are the
# same extension (docs/development.md#publishing-the-extension).
set -euo pipefail

cd "$(dirname "$0")/.."

SOURCE="Extension/Chrome"
VERSION=$(python3 -I -c 'import json, sys; print(json.load(open(sys.argv[1]))["version"])' "${SOURCE}/manifest.json")
OUT="${PWD}/build/NetworkMonitor-Chrome-${VERSION}.zip"

STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
cp -R "${SOURCE}/." "${STAGE}/"
find "$STAGE" -name '.DS_Store' -delete
python3 -I - "${STAGE}/manifest.json" <<'PY'
import json, sys
path = sys.argv[1]
manifest = json.load(open(path))
manifest.pop("key", None)
open(path, "w").write(json.dumps(manifest, indent=2, ensure_ascii=False) + "\n")
PY

mkdir -p build
rm -f "$OUT"
# Sorted, with one date and without the Mac's extra attributes, so the same folder makes the
# same zip.
find "$STAGE" -exec touch -t 202601010000 {} +
(cd "$STAGE" && find . -type f | LC_ALL=C sort | zip -qX "$OUT" -@)
echo "$OUT"
