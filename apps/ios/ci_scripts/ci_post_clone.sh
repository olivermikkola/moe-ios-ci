#!/usr/bin/env bash
# Xcode Cloud discovers this hook beside apps/ios/MoE.xcodeproj.
# Generate the project from project.yml before Xcode opens it.
set -euo pipefail

export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
export HOMEBREW_NO_AUTO_UPDATE=1

ios_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

if ! command -v xcodegen >/dev/null 2>&1; then
  brew install xcodegen
fi

cd "$ios_dir"
xcodegen generate --spec project.yml
test -d "$ios_dir/MoE.xcodeproj"
