#!/bin/sh
# Fold or unfold the iPhone Duo simulator by pressing Device Hub's posture button.
#   tools/dev/fold.sh Open | Closed | "Partially Open"
# Device Hub must be showing the Duo (open /Applications/Xcode.app/Contents/Applications/DeviceHub.app),
# and the terminal needs Accessibility permission.
osascript - "$1" <<'APPLESCRIPT'
on run argv
  set target to item 1 of argv
  tell application "System Events" to tell process "DeviceHub" to tell window 1
    set todo to {group 1}
    repeat with depth from 1 to 7
      set nextTodo to {}
      repeat with c in todo
        try
          repeat with e in (every UI element of c)
            if role of e is "AXButton" then
              try
                if (help of e as text) is target then
                  click e
                  return "posture: " & target
                end if
              end try
            else
              set end of nextTodo to e
            end if
          end repeat
        end try
      end repeat
      set todo to nextTodo
    end repeat
  end tell
  return "posture button not found: " & target
end run
APPLESCRIPT
