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
options=(
  -project apps/ios/MoE.xcodeproj
  -scheme MoE
  -destination "platform=iOS Simulator,id=$SIMULATOR_ID"
  -derivedDataPath build/ios-simulator
  CODE_SIGNING_ALLOWED=YES
  CODE_SIGN_IDENTITY=-
  DEVELOPMENT_TEAM=""
  CODE_SIGN_STYLE=Manual
)
# A new machine's first simulator start takes minutes. Let it boot during the
# build, and wait for it to finish so the first UI tests don't hit a busy phone.
xcrun simctl boot "$SIMULATOR_ID" 2>/dev/null || true
xcodebuild build-for-testing "${options[@]}" 2>&1 | tee artifacts/xcodebuild-build.log
xcrun simctl bootstatus "$SIMULATOR_ID" -b
# As in Keel Mobile: a failed test gets one more try, because a busy machine
# sometimes misses a tap. A real failure fails both times.
xcodebuild test-without-building "${options[@]}" \
  -retry-tests-on-failure -test-iterations 2 \
  -parallel-testing-enabled NO \
  -resultBundlePath "$result_bundle" \
  2>&1 | tee artifacts/xcodebuild-test.log

# Say so when a test only passed on its second try, so it doesn't hide.
grep -E "^Test Case .* failed \(" artifacts/xcodebuild-test.log | sed 's/^/::warning::Passed on the second try: /' || true
