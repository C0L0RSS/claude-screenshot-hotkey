import Cocoa
import CoreGraphics

// claude-flash-border: a brief, gentle screenshot-confirmation animation.
// A single glowing rounded border plays a three-beat "hand-off":
//   1. appears hugging the captured window,
//   2. expands outward to frame the whole screen,
//   3. contracts back in to hug the Claude window as it comes forward,
//      then fades out there.
// No white screen flash. Click-through. Self-terminates.
//
// Usage: claude-flash-border [hex-color] [winX,winY,winW,winH] [ownerName]
//   hex-color   border color "RRGGBB"/"#RRGGBB" (default white). "-" = default.
//   win rect    captured-window bounds in Quartz global coords (top-left
//               origin). Without it, the border starts at the screen edge.
//   ownerName   app to contract onto in beat 3 (default "Claude"). If its
//               window can't be found, the border just fades out at the edge.

// --- Color (optional arg) --------------------------------------------------
func parseColor(_ s: String?) -> NSColor {
    let white = NSColor.white
    guard var hex = s, hex != "-" else { return white }
    if hex.hasPrefix("#") { hex.removeFirst() }
    guard hex.count == 6, let v = UInt32(hex, radix: 16) else { return white }
    return NSColor(
        red: CGFloat((v >> 16) & 0xff) / 255.0,
        green: CGFloat((v >> 8) & 0xff) / 255.0,
        blue: CGFloat(v & 0xff) / 255.0,
        alpha: 1)
}
let args = CommandLine.arguments
let accent = parseColor(args.count > 1 ? args[1] : nil)
let ownerName = args.count > 3 ? args[3] : "Claude"

// --- Overlay window over the active screen --------------------------------
let screen = NSScreen.main ?? NSScreen.screens.first!
let frame = screen.frame
let primaryH = NSScreen.screens.first!.frame.height  // for Quartz->Cocoa flip

let window = NSWindow(
    contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
window.isOpaque = false
window.backgroundColor = .clear
window.hasShadow = false
window.ignoresMouseEvents = true
window.level = .screenSaver
window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]

let host = NSView(frame: NSRect(origin: .zero, size: frame.size))
host.wantsLayer = true
window.contentView = host

func roundedPath(_ r: CGRect, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

// Convert a Quartz global rect (top-left origin) to this overlay's host coords.
func toHostRect(_ q: CGRect) -> CGRect {
    let cocoaY = primaryH - q.origin.y - q.height
    return CGRect(
        x: q.origin.x - frame.origin.x, y: cocoaY - frame.origin.y,
        width: q.width, height: q.height)
}

// Find the on-screen window owned by `ownerName` (bounds + owner only, no
// window titles, so this needs no Screen Recording permission). Returns the
// LARGEST match so a Stage Manager sidebar thumbnail never wins over the real
// window that is sliding in.
func appWindowRect(_ owner: String) -> CGRect? {
    let opts: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
    guard let list = CGWindowListCopyWindowInfo(opts, kCGNullWindowID) as? [[String: Any]]
    else { return nil }
    var best: CGRect? = nil
    for info in list {
        guard let name = info[kCGWindowOwnerName as String] as? String, name == owner,
            let layer = info[kCGWindowLayer as String] as? Int, layer == 0,
            let boundsDict = info[kCGWindowBounds as String],
            let q = CGRect(dictionaryRepresentation: boundsDict as! CFDictionary)
        else { continue }
        if q.width < 200 || q.height < 150 { continue }  // skip panels/toolbars
        if best == nil || q.width * q.height > best!.width * best!.height { best = q }
    }
    return best.map(toHostRect)
}

// --- Start / end geometry (host coords) ------------------------------------
let screenLine: CGFloat = 6
let hugLine: CGFloat = 4
let screenRect = host.bounds.insetBy(dx: 8, dy: 8)
let screenPath = roundedPath(screenRect, 14)

var startRect = screenRect
var startWidth = screenLine
var startRadius: CGFloat = 14
if args.count > 2 {
    let parts = args[2].split(separator: ",").compactMap { Double($0) }
    if parts.count == 4 {
        startRect = toHostRect(
            CGRect(x: parts[0], y: parts[1], width: parts[2], height: parts[3]))
        startWidth = hugLine
        startRadius = 11
    }
}
let startPath = roundedPath(startRect, startRadius)

// --- Border layer ----------------------------------------------------------
let border = CAShapeLayer()
border.frame = host.bounds
border.fillColor = NSColor.clear.cgColor
border.strokeColor = accent.cgColor
border.lineWidth = startWidth
border.path = startPath
border.opacity = 0
border.shadowColor = accent.cgColor
border.shadowRadius = 18
border.shadowOpacity = 0.9
border.shadowOffset = .zero
host.layer?.addSublayer(border)

// Animate the border from its current model state to a new path/width/opacity.
func runPhase(
    toPath: CGPath, toWidth: CGFloat, toOpacity: Float,
    dur: CFTimeInterval, timing: CAMediaTimingFunction, done: @escaping () -> Void
) {
    let fromPath = border.path ?? toPath
    let fromWidth = border.lineWidth
    let fromOpacity = border.opacity

    CATransaction.begin()
    CATransaction.setDisableActions(true)
    CATransaction.setCompletionBlock(done)
    border.path = toPath
    border.lineWidth = toWidth
    border.opacity = toOpacity

    let pa = CABasicAnimation(keyPath: "path")
    pa.fromValue = fromPath; pa.toValue = toPath
    let wa = CABasicAnimation(keyPath: "lineWidth")
    wa.fromValue = fromWidth; wa.toValue = toWidth
    let oa = CABasicAnimation(keyPath: "opacity")
    oa.fromValue = fromOpacity; oa.toValue = toOpacity
    for a in [pa, wa, oa] { a.duration = dur; a.timingFunction = timing }
    border.add(pa, forKey: "ph_path")
    border.add(wa, forKey: "ph_width")
    border.add(oa, forKey: "ph_opacity")
    CATransaction.commit()
}

// Poll until the target app's window has come forward AND stopped moving, then
// continue. Stage Manager (and ordinary window-swap) animations slide the
// window for a few hundred ms; contracting onto a mid-slide position would land
// the border where the window *was*. So we require the bounds to hold steady
// for several consecutive samples before treating them as final. Calls `then`
// with the settled rect, or the last-seen rect / nil if it never settles.
func waitForSettledApp(_ then: @escaping (CGRect?) -> Void) {
    let interval = 0.05
    let maxAttempts = 50    // ~2.5s safety cap
    let stableNeeded = 3    // ~0.15s of no movement
    var last: CGRect? = nil
    var stable = 0
    var attempts = 0
    func approxEqual(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < 1 && abs(a.minY - b.minY) < 1
            && abs(a.width - b.width) < 1 && abs(a.height - b.height) < 1
    }
    func tick() {
        attempts += 1
        if let r = appWindowRect(ownerName) {
            if let l = last, approxEqual(l, r) {
                stable += 1
                if stable >= stableNeeded { then(r); return }
            } else {
                stable = 0
            }
            last = r
        } else {
            stable = 0
            last = nil
        }
        if attempts >= maxAttempts { then(last); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + interval) { tick() }
    }
    tick()
}

let easeOut = CAMediaTimingFunction(name: .easeOut)
let easeIn = CAMediaTimingFunction(name: .easeIn)
let whoosh = CAMediaTimingFunction(controlPoints: 0.2, 0.85, 0.25, 1.0)
let settle = CAMediaTimingFunction(controlPoints: 0.4, 0.0, 0.2, 1.0)

func finish() { NSApplication.shared.terminate(nil) }

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
window.orderFrontRegardless()

// Beat 1: fade in hugging the start rect (the captured window, if known).
runPhase(toPath: startPath, toWidth: startWidth, toOpacity: 1, dur: 0.12, timing: easeOut) {
    // Beat 2: expand outward to frame the whole screen.
    runPhase(toPath: screenPath, toWidth: screenLine, toOpacity: 1, dur: 0.20, timing: whoosh) {
        // Beat 3: contract in to hug the Claude window once it has come forward
        // and settled (Stage Manager slides it in over a few hundred ms).
        waitForSettledApp { appRect in
            if let winRect = appRect {
                let path = roundedPath(winRect, 12)
                runPhase(toPath: path, toWidth: hugLine, toOpacity: 1, dur: 0.20, timing: settle) {
                    runPhase(
                        toPath: path, toWidth: hugLine, toOpacity: 0, dur: 0.20, timing: easeIn,
                        done: finish)
                }
            } else {
                // App window not found: just fade out at the screen edge.
                runPhase(
                    toPath: screenPath, toWidth: screenLine, toOpacity: 0, dur: 0.20,
                    timing: easeIn, done: finish)
            }
        }
    }
}

app.run()
