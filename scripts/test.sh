#!/usr/bin/env bash
# Regenerates the Xcode project and runs all unit tests on an iPhone Simulator.
#
#   scripts/test.sh                       # picks "iPhone 17 Pro" or the first available iPhone simulator
#   DESTINATION='platform=iOS Simulator,name=iPhone 16' scripts/test.sh
set -euo pipefail
cd "$(dirname "$0")/.."

command -v xcodegen >/dev/null || { echo "xcodegen not found: brew install xcodegen" >&2; exit 1; }
xcodegen generate --quiet

if [[ -z "${DESTINATION:-}" ]]; then
  devices="$(xcrun simctl list devices available)"
  line="$(grep -m1 -E '^[[:space:]]+iPhone 17 Pro \(' <<<"$devices" || grep -m1 -E '^[[:space:]]+iPhone' <<<"$devices" || true)"
  if [[ -z "$line" ]]; then
    echo "No available iPhone simulator found. Install one in Xcode → Settings → Components." >&2
    exit 1
  fi
  udid="$(sed -E 's/.*\(([0-9A-Fa-f-]{36})\).*/\1/' <<<"$line")"
  echo "Using simulator: $(sed -E 's/^ +//; s/ \(.*//' <<<"$line") ($udid)"
  DESTINATION="platform=iOS Simulator,id=$udid"
fi

xcodebuild test \
  -project ScanSpace.xcodeproj \
  -scheme ScanSpace \
  -destination "$DESTINATION" \
  -resultBundlePath "build/TestResults-$(date +%Y%m%d-%H%M%S).xcresult" \
  CODE_SIGNING_ALLOWED=NO \
  | { command -v xcbeautify >/dev/null && xcbeautify || cat; }
exit "${PIPESTATUS[0]}"
