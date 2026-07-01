import Cocoa
import ApplicationServices

// ClaudeScreenshotHotkey: press BOTH Command keys at once to run the
// screenshot-to-Claude script (~/Scripts/claude-screenshot.sh).

let leftCmd: UInt = 0x0008   // NX_DEVICELCMDKEYMASK
let rightCmd: UInt = 0x0010  // NX_DEVICERCMDKEYMASK
let scriptPath = NSHomeDirectory() + "/Scripts/claude-screenshot.sh"
var lastFire = Date.distantPast

// Triggers the system Accessibility prompt on first launch if not yet granted.
let promptKey = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
AXIsProcessTrustedWithOptions([promptKey: true] as CFDictionary)

NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { event in
    let raw = event.modifierFlags.rawValue
    guard raw & leftCmd != 0, raw & rightCmd != 0 else { return }
    guard Date().timeIntervalSince(lastFire) > 1.0 else { return }
    lastFire = Date()
    let task = Process()
    task.executableURL = URL(fileURLWithPath: "/bin/zsh")
    task.arguments = [scriptPath]
    try? task.run()
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory) // background only, no Dock icon
app.run()
