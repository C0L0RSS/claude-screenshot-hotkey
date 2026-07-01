# Claude Screenshot Hotkey

A Codex-style screenshot hotkey for **Claude Desktop** on macOS.

**Press both ⌘ keys at once** → it screenshots the focused window to the
clipboard, plays a glowing border animation to confirm the capture, brings
Claude forward, and pastes the shot straight into the chat input.

No app to switch to, no drag-and-drop, no "save then attach" — one chord and the
screenshot is in your prompt.

## How it works

1. **Capture** — the frontmost window is found via `CGWindowList` (JXA) and
   captured to the clipboard with `screencapture`.
2. **Confirm** — a single glowing rounded border animates as a three-beat
   "hand-off": it hugs the captured window, expands to frame the whole screen,
   then contracts onto the Claude window as it comes forward. (Replaces the
   jarring full-screen white "flashbang" flash.)
3. **Paste** — Claude Desktop is activated, its chat composer is located in the
   accessibility tree and clicked, then `Cmd+V` drops the screenshot in.

Full architecture, tuning knobs, coordinate math, and design history are in
[`CLAUDE.md`](CLAUDE.md).

## Components

| Piece | Source | Built / installed to | Role |
|---|---|---|---|
| Main script | [`claude-screenshot.sh`](claude-screenshot.sh) | runs in place | Orchestrates capture → flash → activate Claude → paste |
| Chord helper (background agent) | [`claude-hotkey/main.swift`](claude-hotkey/main.swift) | `~/Applications/ClaudeScreenshotHotkey.app` | Watches for the both-⌘ chord, runs the script |
| Flash animation | [`claude-hotkey/flashborder.swift`](claude-hotkey/flashborder.swift) | `~/Scripts/bin/claude-flash-border` | The border confirmation animation |
| Focus + paste | [`claude-hotkey/focuspaste.swift`](claude-hotkey/focuspaste.swift) | `~/Scripts/bin/claude-focus-paste` | Focuses Claude's input box, then `Cmd+V` |
| Launch-at-login | [`launchagent/`](launchagent/) | `~/Library/LaunchAgents/` | Starts the chord helper at login |
| Apple Shortcut | [`shortcut/`](shortcut/) | Shortcuts app | Alternate trigger that runs the same script |

## Install

The scripts assume they live in `~/Scripts` (build outputs go in `~/Scripts/bin`).
Clone into place, or copy the files there:

```sh
git clone https://github.com/C0L0RSS/claude-screenshot-hotkey.git ~/Scripts-claude-hotkey
cp -R ~/Scripts-claude-hotkey/{claude-screenshot.sh,claude-hotkey,CLAUDE.md} ~/Scripts/
chmod +x ~/Scripts/claude-screenshot.sh
mkdir -p ~/Scripts/bin ~/Applications
```

### Build the binaries

Always `codesign --force --sign -` after `swiftc`, or macOS may kill the binary
on launch.

```sh
# Flash animation
swiftc -O ~/Scripts/claude-hotkey/flashborder.swift -o ~/Scripts/bin/claude-flash-border
codesign --force --sign - ~/Scripts/bin/claude-flash-border

# Focus + paste helper
swiftc -O ~/Scripts/claude-hotkey/focuspaste.swift -o ~/Scripts/bin/claude-focus-paste
codesign --force --sign - ~/Scripts/bin/claude-focus-paste

# Chord helper app bundle
mkdir -p ~/Applications/ClaudeScreenshotHotkey.app/Contents/MacOS
swiftc -O ~/Scripts/claude-hotkey/main.swift -o ~/Applications/ClaudeScreenshotHotkey.app/Contents/MacOS/ClaudeScreenshotHotkey
codesign --force --sign - ~/Applications/ClaudeScreenshotHotkey.app
```

### Start at login

```sh
cp launchagent/local.antonlabas.claude-screenshot-hotkey.plist ~/Library/LaunchAgents/
launchctl load ~/Library/LaunchAgents/local.antonlabas.claude-screenshot-hotkey.plist
launchctl kickstart -k gui/$(id -u)/local.antonlabas.claude-screenshot-hotkey
```

> The plist points at `/Users/antonlabas/Applications/...`. Edit that path to
> your own home directory before loading it.

### Grant permissions

In **System Settings → Privacy & Security**:

- **Accessibility** — the chord helper app and `claude-focus-paste` (they post
  clicks/keystrokes and read Claude's AX tree).
- **Screen & System Audio Recording** — needed by `screencapture` (for the chord
  helper / Shortcuts). The flash overlay only draws and reads window bounds, so
  it needs nothing extra.

## Test

```sh
# Preview the animation directly (Claude must be open for the final beat).
~/Scripts/bin/claude-flash-border "FFFFFF" "300,250,700,450"

# Dry-run the paste target detection (no events sent).
~/Scripts/bin/claude-focus-paste --check

# Syntax-check the script.
zsh -n ~/Scripts/claude-screenshot.sh
```

The real end-to-end test is the both-⌘ chord on a normal app window.

## Customize

- **Border color** — the two `"FFFFFF"` args in `claude-screenshot.sh`. Pass any
  `RRGGBB` (was originally Claude terracotta `#D97757`).
- **Animation feel** — the `runPhase(... dur:)` values and timing curves near the
  bottom of `flashborder.swift`.
- **Pre-switch hold** — `sleep 0.4` in `claude-screenshot.sh` controls how long
  the source app stays visible before Claude is activated.

See [`CLAUDE.md`](CLAUDE.md) for the complete list of tuning knobs and known
limitations (e.g. multi-monitor handling).

## Requirements

- macOS with a Swift toolchain (Xcode command line tools)
- [Claude Desktop](https://claude.ai/download)

## License

MIT — see [`LICENSE`](LICENSE).
