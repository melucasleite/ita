#!/bin/sh
# Archive a Release build against the HOSTED Supabase project and upload it to
# App Store Connect, where it appears under TestFlight a few minutes later.
#   tools/dev/testflight.sh             archive and upload
#   EXPORT_ONLY=1 tools/dev/testflight.sh   archive and write an .ipa to build/testflight instead
#
# Needs, once: an app record for the bundle ID us.lucasleite.mikaelagochi at
# appstoreconnect.apple.com (My Apps, +, New App). The upload uses the Apple
# account signed in to Xcode. The build number is the current date and time, so
# every upload is newer than the last.
#
# With no account signed in to Xcode ("Failed to Use Accounts"), an App Store
# Connect API key does the same job. Its file goes in ~/.appstoreconnect/private_keys/:
#   ASC_KEY_ID=ABC123 ASC_ISSUER_ID=<issuer uuid> tools/dev/testflight.sh
set -e
cd "$(dirname "$0")/../.."
BUILD_NUMBER="$(date +%Y%m%d%H%M)"
ARCHIVE=build/testflight/Mikaelagochi.xcarchive
TEAM="$(awk -F' *= *' '/^DEVELOPMENT_TEAM/ {print $2}' App/Config/Secrets.xcconfig)"
[ -n "$TEAM" ] || { echo "Set DEVELOPMENT_TEAM in App/Config/Secrets.xcconfig"; exit 1; }
if [ -n "$EXPORT_ONLY" ]; then DESTINATION=export; else DESTINATION=upload; fi
AUTH=""
if [ -n "$ASC_KEY_ID" ] && [ -n "$ASC_ISSUER_ID" ]; then
  AUTH="-authenticationKeyPath $HOME/.appstoreconnect/private_keys/AuthKey_$ASC_KEY_ID.p8 -authenticationKeyID $ASC_KEY_ID -authenticationKeyIssuerID $ASC_ISSUER_ID"
fi

xcodegen generate >/dev/null
rm -rf build/testflight
xcodebuild -project Mikaelagochi.xcodeproj -scheme Mikaelagochi -configuration Release \
  -destination 'generic/platform=iOS' -archivePath "$ARCHIVE" -derivedDataPath build/release \
  -skipPackagePluginValidation -skipMacroValidation -allowProvisioningUpdates $AUTH \
  CURRENT_PROJECT_VERSION="$BUILD_NUMBER" archive 2>&1 |
  grep -E ' error|error:|ARCHIVE' | head -30
[ -d "$ARCHIVE" ] || { echo "Archive failed"; exit 1; }

cat > build/testflight/ExportOptions.plist <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>$DESTINATION</string>
  <key>teamID</key><string>$TEAM</string>
  <key>signingStyle</key><string>automatic</string>
  <key>uploadSymbols</key><true/>
</dict>
</plist>
PLIST

xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportPath build/testflight \
  -exportOptionsPlist build/testflight/ExportOptions.plist -allowProvisioningUpdates $AUTH 2>&1 |
  grep -E 'error|EXPORT|Upload succeeded|Uploaded ' | head -30
echo "Build $BUILD_NUMBER"
