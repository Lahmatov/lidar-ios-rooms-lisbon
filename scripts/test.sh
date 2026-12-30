#!/usr/bin/env bash
# Regenerates the Xcode project and runs all unit tests on an iPhone Simulator.
#
#   scripts/test.sh            # "iPhone 17 Pro" on the newest iOS ≥ 18 runtime, else any iPhone on that runtime
#   DESTINATION='platform=iOS Simulator,name=iPhone 16' scripts/test.sh
set -euo pipefail
cd "$(dirname "$0")/.."

command -v xcodegen >/dev/null || { echo "xcodegen not found: brew install xcodegen" >&2; exit 1; }
xcodegen generate --quiet

if [[ -z "${DESTINATION:-}" ]]; then
  udid="$(xcrun simctl list devices available -j | /usr/bin/python3 -c '
import json, re, sys
MIN_MAJOR = 18  # deployment target
best = None     # (runtime version, prefers 17 Pro, name, udid)
for runtime, devices in json.load(sys.stdin)["devices"].items():
    m = re.search(r"SimRuntime\.iOS-(\d+)-(\d+)", runtime)
    if not m or int(m.group(1)) < MIN_MAJOR:
        continue
    version = (int(m.group(1)), int(m.group(2)))
    for d in devices:
        if d.get("isAvailable") and d["name"].startswith("iPhone"):
            key = (version, d["name"] == "iPhone 17 Pro", d["name"], d["udid"])
            best = max(best, key) if best else key
if best:
    print(best[3])
    print(f"Using simulator: {best[2]} (iOS {best[0][0]}.{best[0][1]})", file=sys.stderr)
')"
  if [[ -z "$udid" ]]; then
    echo "No iPhone simulator with iOS 18+ found. Install one in Xcode → Settings → Components." >&2
    exit 1
  fi
  DESTINATION="platform=iOS Simulator,id=$udid"
fi

# Ad-hoc sign ("-") instead of disabling signing: the hosted Keychain tests need a
# signed host app (unsigned apps get errSecMissingEntitlement -34018 in the Simulator).
xcodebuild test \
  -project ScanSpace.xcodeproj \
  -scheme ScanSpace \
  -destination "$DESTINATION" \
  -resultBundlePath "build/TestResults-$(date +%Y%m%d-%H%M%S).xcresult" \
  CODE_SIGN_IDENTITY=- \
  CODE_SIGN_STYLE=Manual \
  DEVELOPMENT_TEAM= \
  | { command -v xcbeautify >/dev/null && xcbeautify || cat; }
