#!/bin/zsh
# Screenshot the focused window to the clipboard, then paste it into Claude Desktop.
# Triggered by a global hotkey via Apple Shortcuts ("Screenshot to Claude").

# Find the frontmost app's front window: ID plus bounds (CoreGraphics via JXA).
# Output: "id x y w h" (bounds in Quartz global coords, top-left origin).
WIN_INFO=$(osascript -l JavaScript -e '
ObjC.import("Cocoa");
ObjC.import("CoreGraphics");
ObjC.bindFunction("CFMakeCollectable", ["id", ["void *"]]);
const pid = $.NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier;
const list = $.CFMakeCollectable($.CGWindowListCopyWindowInfo(1 | 16, 0));
let out = "";
for (let i = 0; i < list.count; i++) {
  const w = list.objectAtIndex(i);
  const opid = ObjC.unwrap(w.objectForKey("kCGWindowOwnerPID"));
  const layer = ObjC.unwrap(w.objectForKey("kCGWindowLayer"));
  if (opid === pid && layer === 0) {
    const id = ObjC.unwrap(w.objectForKey("kCGWindowNumber"));
    const b = w.objectForKey("kCGWindowBounds");
    const x = ObjC.unwrap(b.objectForKey("X"));
    const y = ObjC.unwrap(b.objectForKey("Y"));
    const ww = ObjC.unwrap(b.objectForKey("Width"));
    const hh = ObjC.unwrap(b.objectForKey("Height"));
    out = id + " " + x + " " + y + " " + ww + " " + hh;
    break;
  }
}
out;
' 2>/dev/null)
WIN_ID=${WIN_INFO%% *}
WIN_RECT=${WIN_INFO#* }  # "x y w h" -> turned into "x,y,w,h" below

# Capture to clipboard: the focused window if found, otherwise the main display.
if [[ -n "$WIN_ID" && "$WIN_ID" != "0" ]]; then
  screencapture -c -o -x -l "$WIN_ID"
else
  screencapture -c -x -m
fi

# Flash a gentle glowing border to confirm the capture: it starts around the
# captured window, expands to frame the whole screen, then contracts to hug the
# Claude window as it comes forward. Backgrounded so the animation runs
# concurrently while we switch to Claude and paste.
if [[ -x "$HOME/Scripts/bin/claude-flash-border" ]]; then
  if [[ -n "$WIN_ID" && "$WIN_ID" != "0" && "$WIN_INFO" == *" "* ]]; then
    "$HOME/Scripts/bin/claude-flash-border" "FFFFFF" "${WIN_RECT// /,}" &
  else
    "$HOME/Scripts/bin/claude-flash-border" "FFFFFF" &
  fi
  # Hold on the original window for the "hug + start of expansion" beat so the
  # border plays over the real app before Claude comes forward and covers it.
  sleep 0.4
fi

# Bring Claude Desktop forward and wait until it is actually frontmost.
open -a "Claude"
for i in {1..20}; do
  FRONT=$(osascript -e 'tell application "System Events" to get name of first application process whose frontmost is true' 2>/dev/null)
  [[ "$FRONT" == "Claude" ]] && break
  sleep 0.1
done
sleep 0.2

# Paste the screenshot into the chat input. claude-focus-paste clicks the input
# box first if it isn't already focused, then sends Cmd+V. Falls back to a plain
# keystroke if the helper binary is missing.
if [[ -x "$HOME/Scripts/bin/claude-focus-paste" ]]; then
  "$HOME/Scripts/bin/claude-focus-paste"
else
  osascript -e 'tell application "System Events" to keystroke "v" using command down'
fi
