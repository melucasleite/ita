#!/bin/sh
# Build for a real iPhone against the HOSTED Supabase project and install it.
#   tools/dev/device.sh [device name or UDID]     (default: the first connected iPhone)
# Automatic signing registers the bundle ID, app group and push capability with
# the Apple developer team set in App/Config/Secrets.xcconfig the first time it runs.
#
# PLAIN=1 signs without those capabilities, using the team's wildcard profile.
# The app runs normally but cannot receive push notifications or feed the widget.
# Use it when Apple refuses to register capabilities (for example while a new
# Program License Agreement is waiting to be accepted at developer.apple.com).
set -e
cd "$(dirname "$0")/../.."
DEVICE="${1:-$(xcrun devicectl list devices 2>/dev/null | awk '/available \(paired\)|connected/ && /physical/ {for(i=1;i<=NF;i++) if ($i ~ /^[0-9A-F]{8}-[0-9A-F]{16}$/) {print $i; exit}}')}"
[ -n "$DEVICE" ] || { echo "No connected iPhone found"; exit 1; }
if [ -n "$PLAIN" ]; then
  # Same project, minus the entitlements blocks.
  awk '/^    entitlements:/{skip=1; next} skip && /^      /{next} {skip=0; print}' project.yml > project.plain.yml
  xcodegen generate --spec project.plain.yml >/dev/null
  rm project.plain.yml
else
  xcodegen generate >/dev/null
fi
xcodebuild -project Mikaelagochi.xcodeproj -scheme Mikaelagochi -configuration Debug \
  -destination "id=$DEVICE" -derivedDataPath build/device \
  -skipPackagePluginValidation -skipMacroValidation -allowProvisioningUpdates build 2>&1 |
  grep -E ' error|error:|warning: .*[Pp]rovision|BUILD' | head -30
xcrun devicectl device install app --device "$DEVICE" build/device/Build/Products/Debug-iphoneos/Mikaelagochi.app 2>&1 | tail -4
