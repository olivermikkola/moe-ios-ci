#!/usr/bin/env bash
# What a Linux machine can prove about the iOS app without a Mac: the shared
# Swift client builds and passes its tests, and every Swift file parses. This is
# not a substitute for the macOS simulator and device build.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
cd "$ROOT/apps/ios/MoEKit"
swift test
cd "$ROOT"
swiftc -parse apps/ios/Sources/*.swift apps/ios/Widgets/*.swift apps/ios/ShareExtension/*.swift apps/ios/Tests/*.swift apps/ios/UITests/*.swift
if command -v xcodegen >/dev/null 2>&1; then
  (cd apps/ios && "$(command -v xcodegen)" generate --spec project.yml)
else
  echo "xcodegen is not installed; skipped project generation" >&2
fi
echo "PASS Linux-side iOS checks (Swift package tests and Swift syntax)"
