#!/bin/sh
# Regenerate the Xcode project, build for the simulator against the LOCAL Supabase
# stack, and install into the booted simulator. (Secrets.xcconfig points at the
# hosted project; the local URL and key are passed as overrides here.)
set -e
cd "$(dirname "$0")/../.."
eval "$(supabase status -o env 2>/dev/null | grep -E '^(API_URL|PUBLISHABLE_KEY)=')"
xcodegen generate >/dev/null
xcodebuild -project Mikaelagochi.xcodeproj -scheme Mikaelagochi \
  -destination "platform=iOS Simulator,name=${SIM:-iPhone Duo}" -derivedDataPath build \
  -skipPackagePluginValidation -skipMacroValidation \
  SUPABASE_URL="$API_URL" SUPABASE_KEY="$PUBLISHABLE_KEY" \
  ${1:-build} 2>&1 | grep -E ' error|error:|BUILD|TEST|Test Case|Executed' | head -40
[ "${1:-build}" = build ] && xcrun simctl install booted build/Build/Products/Debug-iphonesimulator/Mikaelagochi.app
exit 0
