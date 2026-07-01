import Cocoa
import ApplicationServices

// claude-focus-paste: make sure Claude Desktop's chat input is focused, then paste.
// If a text field is already focused we paste straight in (no click, so we never
// blur it). Otherwise we locate the composer in the Accessibility tree and click
// its REAL center, tracking the input wherever it sits (centered on a fresh
// Chat/Cowork tab, pinned to the bottom in Code, shifted by the sidebar). Only if
// AX can't find a text area do we fall back to the old "bottom-center of the
// window" guess. --check prints what it would do without sending any events.

let dryRun = CommandLine.arguments.contains("--check")

guard let claude = NSWorkspace.shared.runningApplications.first(where: {
    $0.bundleIdentifier == "com.anthropic.claudefordesktop"
}) else {
    fputs("Claude is not running\n", stderr)
    exit(1)
}
let pid = claude.processIdentifier
let appEl = AXUIElementCreateApplication(pid)
// Ask Electron to expose its accessibility tree.
AXUIElementSetAttributeValue(appEl, "AXManualAccessibility" as CFString, kCFBooleanTrue)

func axAttr(_ el: AXUIElement, _ name: String) -> CFTypeRef? {
    var ref: CFTypeRef?
    if AXUIElementCopyAttributeValue(el, name as CFString, &ref) == .success { return ref }
    return nil
}
func axRole(_ el: AXUIElement) -> String { (axAttr(el, kAXRoleAttribute as String) as? String) ?? "" }
func axFrame(_ el: AXUIElement) -> CGRect? {
    guard let posRef = axAttr(el, kAXPositionAttribute as String),
          let sizeRef = axAttr(el, kAXSizeAttribute as String) else { return nil }
    var pos = CGPoint.zero; var size = CGSize.zero
    AXValueGetValue(posRef as! AXValue, .cgPoint, &pos)
    AXValueGetValue(sizeRef as! AXValue, .cgSize, &size)
    return CGRect(origin: pos, size: size)
}

let textRoles: Set<String> = ["AXTextArea", "AXTextField", "AXComboBox", "AXSearchField"]

// Is a text field already focused? If so we paste straight in, no click.
var focusedRole = "unknown"
if let fRef = axAttr(appEl, kAXFocusedUIElementAttribute as String) {
    focusedRole = axRole(fRef as! AXUIElement)
}
let alreadyFocused = textRoles.contains(focusedRole)

// Walk the AX tree, collecting every text-input element with a real frame.
struct Candidate { let frame: CGRect; let isPrompt: Bool }
var candidates: [Candidate] = []
func walk(_ el: AXUIElement, _ depth: Int) {
    if depth > 80 { return }
    if textRoles.contains(axRole(el)), let f = axFrame(el), f.width > 0, f.height > 0 {
        let desc = (axAttr(el, kAXDescriptionAttribute as String) as? String) ?? ""
        candidates.append(Candidate(frame: f, isPrompt: desc == "Prompt"))
    }
    if let children = axAttr(el, kAXChildrenAttribute as String) as? [AXUIElement] {
        for c in children { walk(c, depth + 1) }
    }
}

// Where would we click to focus the composer? (Computed whenever we might click,
// and always in --check so the dry run is informative.)
var clickPoint: CGPoint?
var clickSource = "none"
if !alreadyFocused || dryRun {
    walk(appEl, 0)
    // Prefer the element explicitly described "Prompt"; otherwise the largest
    // text area (the composer dwarfs any stray search box).
    let chosen = candidates.first(where: { $0.isPrompt })
        ?? candidates.max(by: { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height })
    if let c = chosen {
        clickPoint = CGPoint(x: c.frame.midX, y: c.frame.midY)
        clickSource = "ax"
    } else if let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] {
        // Fallback: bottom-center of the front Claude window (Quartz global, top-left origin).
        for w in info {
            guard let opid = w[kCGWindowOwnerPID as String] as? pid_t, opid == pid,
                  let layer = w[kCGWindowLayer as String] as? Int, layer == 0,
                  let bDict = w[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bDict as CFDictionary)
            else { continue }
            clickPoint = CGPoint(x: rect.midX, y: rect.maxY - 90)
            clickSource = "window-fallback"
            break
        }
    }
}

if dryRun {
    print("focusedRole=\(focusedRole) alreadyFocused=\(alreadyFocused) source=\(clickSource) candidates=\(candidates.count) clickPoint=\(clickPoint.map { "(\(Int($0.x)), \(Int($0.y)))" } ?? "none")")
    exit(0)
}

if !alreadyFocused, let pt = clickPoint {
    let origPos = CGEvent(source: nil)?.location
    let down = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: pt, mouseButton: .left)
    let up = CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: pt, mouseButton: .left)
    down?.post(tap: .cghidEventTap)
    usleep(60_000)
    up?.post(tap: .cghidEventTap)
    usleep(150_000)
    if let orig = origPos {
        CGWarpMouseCursorPosition(orig)
    }
}

// Cmd+V (kVK_ANSI_V = 9)
let vDown = CGEvent(keyboardEventSource: nil, virtualKey: 9, keyDown: true)
vDown?.flags = .maskCommand
let vUp = CGEvent(keyboardEventSource: nil, virtualKey: 9, keyDown: false)
vUp?.flags = .maskCommand
vDown?.post(tap: .cghidEventTap)
usleep(40_000)
vUp?.post(tap: .cghidEventTap)
