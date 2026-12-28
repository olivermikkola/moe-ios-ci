#!/usr/bin/env bash
# Build the iPhone app without signing. Pass --archive to verify the release
# archive layout used by Xcode Cloud.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
cd "$ROOT"
mkdir -p artifacts
action=build
log=artifacts/xcodebuild-device.log
archive_options=()
case "$#:$*" in
  0:) ;;
  1:--archive)
    action=archive
    log=artifacts/xcodebuild-archive.log
    archive_path=build/ios-device/MoE.xcarchive
    archive_options=(-archivePath "$archive_path")
    ;;
  *) echo "Usage: $0 [--archive]" >&2; exit 2 ;;
esac

xcodebuild "$action" \
  -project apps/ios/MoE.xcodeproj \
  -scheme MoE \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -derivedDataPath build/ios-device \
  "${archive_options[@]}" \
  CODE_SIGNING_ALLOWED=NO \
  DEVELOPMENT_TEAM="" \
  CODE_SIGN_STYLE=Manual \
  2>&1 | tee "$log"

if [[ "$action" == archive ]]; then
  app="$archive_path/Products/Applications/MoE.app"
  for bundle in "$app" "$app/PlugIns/MoEWidgets.appex" "$app/PlugIns/MoEShare.appex"; do
    identifier=$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$bundle/Info.plist")
    executable=$(/usr/libexec/PlistBuddy -c 'Print CFBundleExecutable' "$bundle/Info.plist")
    test -f "$bundle/$executable"
    printf 'PASS archived %s (%s)\n' "${bundle##*/}" "$identifier" | tee -a "$log"
  done
fi
