#!/bin/bash
# Export screenshot attachments from UI-test result bundles.
# Usage: scripts/export_screenshots.sh <dir with ui-*.xcresult> <output dir>
set -euo pipefail
SRC=$1; OUT=$2
mkdir -p "$OUT"
for bundle in "$SRC"/ui-*.xcresult; do
  device=$(basename "$bundle" .xcresult); device=${device#ui-}
  tmp=$(mktemp -d)
  xcrun xcresulttool export attachments --path "$bundle" --output-path "$tmp" >/dev/null
  # manifest.json maps exported files to attachment names
  python3 - "$tmp" "$OUT" "$device" <<'PY'
import json, re, shutil, sys, pathlib
tmp, out, device = map(pathlib.Path, sys.argv[1:4])
for test in json.loads((tmp / "manifest.json").read_text()):
    for att in test.get("attachments", []):
        name = att.get("suggestedHumanReadableName") or att["exportedFileName"]
        stem = name.split("_0_")[0].rsplit(".", 1)[0]
        # Only the tests' own screenshots ("12-home-purchases-light"); XCTest also attaches UI snapshots,
        # hierarchies, debug descriptions and screen recordings to failures, which aren't screenshots.
        if not re.match(r"^\d+-[a-z0-9-]+$", stem):
            continue
        shutil.copy(tmp / att["exportedFileName"], out / f"{stem}-{device}.png")
PY
  rm -rf "$tmp"
done
ls "$OUT"
