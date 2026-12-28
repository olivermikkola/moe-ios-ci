#!/usr/bin/env bash
# Build, run XCTest and the native UI smoke, and keep screenshots. No Apple
# account is required; this is a simulator build, not an installable iPhone app.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
cd "$ROOT"
mkdir -p artifacts
result_bundle="artifacts/iOS-Tests.xcresult"

collect_results() {
  if [[ -d "$result_bundle" ]]; then
    xcrun xcresulttool get test-results summary --path "$result_bundle" \
      > artifacts/test-summary.json || true
    xcrun xcresulttool export attachments --path "$result_bundle" \
      --output-path artifacts/attachments || true
  fi
}
trap collect_results EXIT

SIMULATOR_ID="$(python3 apps/ios/scripts/ios-simulator.py)"
xcodebuild test \
  -project apps/ios/MoE.xcodeproj \
  -scheme MoE \
  -destination "platform=iOS Simulator,id=$SIMULATOR_ID" \
  -parallel-testing-enabled NO \
  -derivedDataPath build/ios-simulator \
  -resultBundlePath "$result_bundle" \
  CODE_SIGNING_ALLOWED=YES \
  CODE_SIGN_IDENTITY=- \
  DEVELOPMENT_TEAM="" \
  CODE_SIGN_STYLE=Manual \
  2>&1 | tee artifacts/xcodebuild-test.log
