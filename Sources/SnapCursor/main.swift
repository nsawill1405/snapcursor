import AppKit
import SnapCore

let arguments = Array(CommandLine.arguments.dropFirst())

if let index = arguments.firstIndex(of: "--help") ?? arguments.firstIndex(of: "-h") {
    _ = index
    print("""
    SnapCursor

    Usage:
      SnapCursor                      Run as a menu bar app.
      SnapCursor --paused             Run as a menu bar app with guidance paused.
      SnapCursor --scan [x y]         Print clickable AX targets near a point (or the cursor).
      SnapCursor --scan-pid <pid> [x y]  Same, but scan a specific app's focused window.
      SnapCursor --windows            List on-screen windows and their bounds.
      SnapCursor --preview <file.png> Render an offscreen preview of the overlay.
      SnapCursor --live-preview <file.png>  Same, drawn through the real OverlayView layers.
      SnapCursor --e2e                Self-test: guide the pointer over our own test panel, no clicks.
      SnapCursor --demo               Scripted demo page for screen recording, no clicks.
    """)
    exit(0)
}

if let index = arguments.firstIndex(of: "--windows") {
    _ = index
    Diagnostics.listWindows()
    exit(0)
}

if let index = arguments.firstIndex(of: "--scan") {
    let rest = Array(arguments.dropFirst(index + 1))
    exit(Diagnostics.runScan(arguments: rest))
}

if let index = arguments.firstIndex(of: "--scan-pid") {
    let rest = Array(arguments.dropFirst(index + 1))
    guard let first = rest.first, let pid = Int32(first) else {
        print("usage: SnapCursor --scan-pid <pid> [x y]")
        exit(1)
    }
    exit(Diagnostics.runScan(arguments: Array(rest.dropFirst()), pid: pid))
}

if let index = arguments.firstIndex(of: "--preview") {
    let outputPath = index + 1 < arguments.count ? arguments[index + 1] : "snapcursor-preview.png"
    let result = PreviewRenderer.render(to: outputPath)
    for note in result.notes {
        print(note)
    }
    if let aiming = result.aimingPath { print("preview: \(aiming)") }
    exit(result.aimingPath != nil ? 0 : 1)
}

if let index = arguments.firstIndex(of: "--live-preview") {
    let outputPath = index + 1 < arguments.count ? arguments[index + 1] : "snapcursor-live-preview.png"
    let result = PreviewRenderer.renderLayerCheck(to: outputPath)
    for note in result.notes { print(note) }
    if let aiming = result.aimingPath { print("layer preview: \(aiming)") }
    exit(result.aimingPath != nil ? 0 : 1)
}

if arguments.first == "--e2e" {
    exit(EndToEndTest.run())
}

if arguments.first == "--demo" {
    exit(DemoMode.run())
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
