#!/bin/sh
# Launch the debug build in the booted simulator signed in as someone, on a tab, and screenshot it.
#   tools/dev/shot.sh caretaker@mika.test 0 /tmp/farm.png
# On the iPhone Duo, set DISPLAY_ID to the port UUID of the screen to capture
# (xcrun simctl io booted enumerate), since the default may be the closed one.
set -e
xcrun simctl terminate booted us.lucasleite.mikaelagochi 2>/dev/null || true
SIMCTL_CHILD_MIKA_EMAIL="$1" SIMCTL_CHILD_MIKA_PASSWORD=farmfarm SIMCTL_CHILD_MIKA_TAB="$2" \
  xcrun simctl launch booted us.lucasleite.mikaelagochi >/dev/null
sleep "${4:-5}"
xcrun simctl io booted screenshot ${DISPLAY_ID:+--display "$DISPLAY_ID"} "$3" >/dev/null 2>&1
