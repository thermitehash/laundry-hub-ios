#!/bin/bash
# Build, install and launch the demo on a simulator, then screenshot.
# Usage: scripts/sim-run.sh <simulator-udid> <screenshot.png> [launch args…]
set -euo pipefail
SIM=$1; OUT=$2; shift 2
xcodebuild build -project LaundryHub.xcodeproj -scheme LaundryHub -destination "id=$SIM" -derivedDataPath build/DerivedData -quiet 2>&1 | grep -E "error:|warning:" || true
xcrun simctl install "$SIM" build/DerivedData/Build/Products/Debug-iphonesimulator/LaundryHub.app
xcrun simctl launch --terminate-running-process "$SIM" com.thermitehash.laundryhub -demo -resetData "$@" >/dev/null
sleep "${WAIT:-6}"
xcrun simctl io "$SIM" screenshot "$OUT" >/dev/null 2>&1
