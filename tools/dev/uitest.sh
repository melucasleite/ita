#!/bin/sh
# Run the UI tests on the booted simulator against the LOCAL Supabase stack.
# Resets and re-seeds the local database first. xcodebuild sometimes lingers
# after the run has finished, so this stops it once the summary is printed.
cd "$(dirname "$0")/../.."
tools/dev/reset.sh || exit 1
# Give the seeded farm enough XP (level 17) for the wardrobe test to have things to wear.
psql "postgresql://postgres:postgres@127.0.0.1:56822/postgres" -qc "update public.pets set xp = 4000" || exit 1
eval "$(supabase status -o env 2>/dev/null | grep -E '^(API_URL|PUBLISHABLE_KEY)=')"
xcodegen generate >/dev/null
LOG="${TMPDIR:-/tmp}/mika-uitest.log"
: > "$LOG"
xcodebuild -project Mikaelagochi.xcodeproj -scheme Mikaelagochi \
  -destination "platform=iOS Simulator,name=${SIM:-iPhone Duo}" -derivedDataPath build \
  -skipPackagePluginValidation -skipMacroValidation \
  SUPABASE_URL="$API_URL" SUPABASE_KEY="$PUBLISHABLE_KEY" test > "$LOG" 2>&1 &
PID=$!
while kill -0 $PID 2>/dev/null; do
  if grep -qE 'Executed [1-9][0-9]* tests?, with|\*\* TEST (FAILED|SUCCEEDED)|BUILD FAILED' "$LOG"; then
    sleep 5
    kill $PID 2>/dev/null
    break
  fi
  sleep 3
done
grep -E "Test Case .*(passed|failed)|Executed|error:|XCTAssert" "$LOG" | sort -u | head -30
