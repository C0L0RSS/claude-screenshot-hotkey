# Claude screenshot hotkey

A Codex-style screenshot hotkey for **Claude Desktop**. Press **both ⌘ keys at
once** → it screenshots the focused window to the clipboard, plays a glowing
border animation to confirm the capture, brings Claude forward, and pastes the
shot into the chat input.

Everything lives under `~/Scripts/`. Built binaries go in `~/Scripts/bin/`;
Swift sources are in `~/Scripts/claude-hotkey/`.

## Components

| Piece | Source | Built / installed to | Role |
|---|---|---|---|
| Main script | `~/Scripts/claude-screenshot.sh` | (runs in place) | Orchestrates capture → flash → activate Claude → paste |
| Chord helper (background agent) | `~/Scripts/claude-hotkey/main.swift` | `~/Applications/ClaudeScreenshotHotkey.app` | Watches for the both-⌘ chord, runs the script |
| Flash animation | `~/Scripts/claude-hotkey/flashborder.swift` | `~/Scripts/bin/claude-flash-border` | The border confirmation animation |
| Focus + paste | `~/Scripts/claude-hotkey/focuspaste.swift` | `~/Scripts/bin/claude-focus-paste` | Focuses Claude's input box, then Cmd+V |
| Launch-at-login | `~/Library/LaunchAgents/local.antonlabas.claude-screenshot-hotkey.plist` | — | Starts the chord helper at login |

Claude Desktop bundle id: `com.anthropic.claudefordesktop`. Its window shows up
in `CGWindowList` with owner name **`Claude`**.

There is also an Apple Shortcuts shortcut "Screenshot to Claude" that runs the
same script — an alternate trigger, but the chord helper is the primary path.

## How the trigger works (`claude-screenshot.sh`)

1. **Find the focused window** via JXA / `CGWindowListCopyWindowInfo`, emitting
   `id x y w h` (bounds in **Quartz global coords**, top-left origin).
2. **Capture** to clipboard: `screencapture -c -o -x -l <id>` for the window, or
   `-c -x -m` for the whole display if no window was found.
3. **Fire the flash** (`claude-flash-border`, backgrounded with `&`) passing the
   window rect as `x,y,w,h`. Then `sleep 0.4` so the source app stays visible
   while the border hugs it and starts expanding, *before* Claude covers it.
4. **Activate Claude** (`open -a "Claude"`) and poll until it's frontmost.
5. **Paste** via `claude-focus-paste`: if Claude's chat input isn't already
   focused, it finds the composer in the **AX tree** (the `AXTextArea`, desc
   `"Prompt"`, else the largest text area) and clicks its real center, then
   Cmd+V. Clicking the AX frame means it hits the input wherever it lives —
   centered on a new Chat/Cowork tab or at the bottom in Code — instead of a
   hardcoded window offset that missed the centered composer (and sat left of
   it, since the sidebar shifts the content right). Falls back to bottom-center
   of the window only if no text area is exposed, and to a plain Cmd+V keystroke
   if the helper fails. `claude-focus-paste --check` is a dry run that prints the
   computed click target, its source (`ax`/`window-fallback`), and how many text
   areas it found — without sending events.

## The flash animation (`flashborder.swift`)

A single glowing rounded border (currently **white**, `FFFFFF`) on a
borderless, click-through, full-screen overlay window at `.screenSaver` level.
It plays a three-beat **hand-off**, then self-terminates:

1. **Hug** — fades in around the captured window (~0.12s).
2. **Expand** — sweeps outward to frame the whole screen (~0.20s, ease-out
   "whoosh"), thickening 4px → 6px.
3. **Contract** — once Claude has come forward *and settled*, contracts in to
   hug the **Claude window**, then fades out there (~0.20s contract + ~0.20s fade).

Total ≈ 0.7s plus however long it waits for Claude in beat 3. (Beat durations are
the `dur:` args on the `runPhase` calls at the bottom of `flashborder.swift`.)

**Locating Claude (beat 3).** `appWindowRect()` polls `CGWindowList` for the
**largest** layer-0 window with `kCGWindowOwnerName == "Claude"`. It reads only
owner name + bounds (never `kCGWindowName` window titles), so **no Screen
Recording permission is required**. "Largest" (not frontmost) so a Stage Manager
sidebar thumbnail can't win over the real window. `waitForSettledApp()` waits for
those bounds to hold steady (3 × 50ms samples) before contracting, so the border
lands on the settled window rather than a mid-slide position.

> **Note:** an earlier version wrapped the **composer textbox** instead of the
> window. `focus-paste` (which has Accessibility) measured the composer "card"
> from Claude's AX tree and handed its frame to the flash via a
> `/tmp/claude-flash-border-target` file; the flash contracted onto that if it
> sat ≥60% inside the settled window. It was reverted — the composer reshapes as
> the image lands (the screenshot becomes an attachment chip that grows the box),
> so it had to be measured *after* the paste, which lengthened the animation and
> felt unsettled. Not in version control (no git here), so the recipe is recorded
> here in case it's revisited: climb from the `"Prompt"` `AXTextArea` to the
> ancestor that extends below the text line (the card); take top from the card,
> width from the inner content child, bottom from the lowest toolbar control, all
> + ~3px; write it after a ~300ms post-paste relayout wait.

**Stage Manager handling.** The user runs Stage Manager, where Claude *slides*
in over a few hundred ms. Contracting onto a mid-slide position would put the
border where Claude *was*. So `waitForSettledApp()` samples Claude's bounds
every 50ms and only contracts once they hold steady for 3 consecutive samples
(~0.15s of stillness), with a 2.5s safety cap. On timeout it uses the last-seen
rect, or fades out at the screen edge if Claude was never found.

**Coordinate conversion.** `toHostRect()` converts Quartz global (top-left
origin) → Cocoa global (bottom-left, flipped by the primary screen height) →
the overlay's host-view coords (subtracting the overlay screen's origin).

**Args:** `claude-flash-border [hexColor] [winX,winY,winW,winH] [ownerName]`
— color defaults to white (`-` also = default); without a win rect it starts at
the screen edge; ownerName defaults to `Claude`.

## Build / deploy

```sh
# Flash animation (most-iterated piece)
swiftc -O ~/Scripts/claude-hotkey/flashborder.swift -o ~/Scripts/bin/claude-flash-border
codesign --force --sign - ~/Scripts/bin/claude-flash-border

# Focus+paste helper
swiftc -O ~/Scripts/claude-hotkey/focuspaste.swift -o ~/Scripts/bin/claude-focus-paste
codesign --force --sign - ~/Scripts/bin/claude-focus-paste

# Chord helper app — rebuild the executable inside the .app bundle, then reload:
swiftc -O ~/Scripts/claude-hotkey/main.swift -o ~/Applications/ClaudeScreenshotHotkey.app/Contents/MacOS/ClaudeScreenshotHotkey
codesign --force --sign - ~/Applications/ClaudeScreenshotHotkey.app
launchctl kickstart -k gui/$(id -u)/local.antonlabas.claude-screenshot-hotkey
```

Always `codesign --force --sign -` after `swiftc`, or macOS may kill the binary
on launch. The flash binary and focus-paste helper run in place — no reload
needed; just rebuild and the next trigger uses the new binary.

## Testing

```sh
# Preview the animation directly (Claude must be open for beat 3 to find it).
# Args: color, source-window rect, [ownerName]
~/Scripts/bin/claude-flash-border "FFFFFF" "300,250,700,450"

# See what owner names / window sizes CGWindowList reports right now:
osascript -l JavaScript -e 'ObjC.import("Cocoa");ObjC.import("CoreGraphics");ObjC.bindFunction("CFMakeCollectable",["id",["void *"]]);const l=$.CFMakeCollectable($.CGWindowListCopyWindowInfo(1|16,0));let r=[];for(let i=0;i<l.count;i++){const w=l.objectAtIndex(i);if(ObjC.unwrap(w.objectForKey("kCGWindowLayer"))===0){r.push(ObjC.unwrap(w.objectForKey("kCGWindowOwnerName")))}}r.join("\n")'

zsh -n ~/Scripts/claude-screenshot.sh   # syntax-check the script
```

The real end-to-end test is the both-⌘ chord on a normal app window.

## Tuning knobs

- **Color** — the `"FFFFFF"` args in `claude-screenshot.sh` (two call sites).
  Pass any `RRGGBB`. Was originally Claude terracotta `#D97757`.
- **Beat durations / feel** — the `runPhase(... dur:)` values and the `whoosh` /
  `settle` timing curves near the bottom of `flashborder.swift`.
- **Pre-switch hold** — `sleep 0.4` in `claude-screenshot.sh`: how long the
  source app stays visible before Claude is activated.
- **Settle strictness** — `stableNeeded` (3) and `interval` (0.05) in
  `waitForSettledApp`. Raise `stableNeeded` to 4–5 if a slow slide ever lets it
  contract early.
- **Border weight / glow** — `screenLine`, `hugLine`, `shadowRadius`,
  `shadowOpacity`, corner radii in `flashborder.swift`.

## Permissions

The chord helper app and Shortcuts both have **Accessibility** and **Screen &
System Audio Recording** (the latter is needed by `screencapture`, not by the
flash overlay). The flash overlay only draws and reads window bounds/owner
names, so it needs nothing extra.

`claude-focus-paste` needs **Accessibility** (it walks Claude's AX tree and posts
click/keystroke events). Re-signing it ad-hoc has so far *kept* the grant, but if
AX detection ever silently fails after a rebuild (`--check` shows
`source=window-fallback`, `candidates=0`), re-add `~/Scripts/bin/claude-focus-paste`
in System Settings → Privacy & Security → Accessibility. Keeping AX in
`focus-paste` (rebuilt rarely) rather than the flash binary (tweaked often) is
deliberate — it avoids TCC churn on the piece we iterate on.

## Known limitations / ideas for later

- **Multi-monitor:** the overlay lives on the screen that was captured
  (`NSScreen.main`). If Claude opens on a *different* display, the border can't
  follow it there — beat 3 would contract toward off-screen bounds. Not yet
  handled.
- Color is hard-coded white in the script; could be made a config/env var.
- Beat 3 keys off owner name `"Claude"`; if the app process name ever changes,
  update the default `ownerName` (or pass arg 3).

## History (what was tried, so we don't relitigate)

The animation evolved by user feedback:
1. Replaced Codex's full-screen **white flash** ("flashbang") — disliked.
2. First version: single glowing border, Claude terracotta → changed to **white**.
3. Tried **two simultaneous borders** (screen + window at once) — disliked: the
   static window border lingered after the app switched away to Claude.
4. **Single expanding border** (window → screen) — liked, but the window border
   lingered where the app *was* because Claude came forward too fast → added the
   `sleep 0.4` hold.
5. Added **beat 3: contract onto Claude** for a "hand-off" feel — liked.
6. Added **settle-waiting** for Stage Manager so it contracts onto Claude's
   final position, not a mid-slide one.
7. Made beat 3 contract onto the **composer textbox** instead of the window,
   via the `/tmp/claude-flash-border-target` hand-off from `claude-focus-paste`
   (keeps the flash permission-free); then refined it to wrap the composer *card*
   and measure after the paste so it matched the box once the image grew it.
8. **Reverted to wrapping the Claude window** (current state). The textbox wrap
   reshaped as the image landed and had to be measured post-paste, which made the
   animation longer and feel janky — too much for a quick "shot taken" cue. The
   window contract is snappier and steadier. (Recipe kept in the beat-3 note.)
