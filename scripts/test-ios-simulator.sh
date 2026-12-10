#!/bin/bash
set -euo pipefail
device=$(xcrun simctl list devices available -j | python3 -c '
import json,sys
groups=json.load(sys.stdin)["devices"]
for runtime, devices in reversed(sorted(groups.items())):
    if ".iOS-" not in runtime:
        continue
    for device in devices:
        if device["name"].startswith("iPhone") and device["isAvailable"]:
            print(device["udid"])
            sys.exit(0)
sys.exit("Install an iPhone simulator runtime in Xcode first.")
')
# Boot in parallel with compilation, then exercise the exact .app that was built.
xcrun simctl bootstatus "$device" -b > /dev/null &
boot=$!
args=(-project mobile/ios/App/App.xcodeproj -scheme App -destination "id=$device"
      -configuration Debug -derivedDataPath out/ios -parallel-testing-enabled NO CODE_SIGNING_ALLOWED=NO)
xcodebuild "${args[@]}" build-for-testing
wait "$boot"
xcodebuild "${args[@]}" -test-timeouts-enabled YES -maximum-test-execution-time-allowance 180 test-without-building
