import AppKit
import ApplicationServices
import CoreGraphics
import SnapCore

/// Controlled end-to-end check against a panel owned by this process. It moves
/// the pointer with synthetic mouse-moved deltas inside that panel only, never
/// posts clicks or keys, never takes focus, and restores the pointer when done.
/// Run with `SnapCursor --e2e`.
enum EndToEndTest {
    private final class ResultBox {
        var scanSeen = false
        var scanApp = "?"
        var scanTitles: [String] = []
        var scanMs = 0.0
        var rawDistanceToTarget: CGFloat = 0
        var finalDistanceToTarget: CGFloat = 0
        var assistFrames = 0
        var assistedTravel: CGFloat = 0
        var maxFrameJump: CGFloat = 0
        var driftAfterStop: CGFloat = 0
        var exitOffset: CGPoint = .zero
        var expectedExitOffset: CGPoint = .zero
        var notes: [String] = []
    }

    private final class TestPanelView: NSView {
        override var isFlipped: Bool { true }
    }

    static func run() -> Int32 {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        Log.reset()
        let savedCursor = CGEvent(source: nil)?.location ?? .zero
        guard let primary = NSScreen.screens.first else {
            print("FAIL: no screens")
            return 1
        }
        let primaryHeight = primary.frame.height
        let panelSize = CGSize(width: 900, height: 520)
        let origin = CGPoint(
            x: floor(primary.frame.midX - panelSize.width / 2),
            y: floor(primary.frame.midY - panelSize.height / 2)
        )
        let topQuartzY = primaryHeight - (origin.y + panelSize.height)

        func globalRect(_ local: CGRect) -> CGRect {
            CGRect(x: origin.x + local.minX, y: topQuartzY + local.minY, width: local.width, height: local.height)
        }

        let homeLocal = CGPoint(x: 450, y: 430)
        let home = CGPoint(x: origin.x + homeLocal.x, y: topQuartzY + homeLocal.y)
        let readyLocal = CGRect(x: 370, y: 408, width: 160, height: 44)
        let betaLocal = CGRect(x: 370, y: 90, width: 160, height: 44)
        let gammaLocal = CGRect(x: 100, y: 170, width: 130, height: 40)
        let deltaLocal = CGRect(x: 680, y: 170, width: 130, height: 40)
        let alphaLocal = CGRect(x: 80, y: 300, width: 120, height: 40)
        let betaRect = globalRect(betaLocal)
        let betaCenter = CGPoint(x: betaRect.midX, y: betaRect.midY)

        let panel = NSPanel(
            contentRect: CGRect(origin: origin, size: panelSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.isOpaque = true
        panel.backgroundColor = NSColor(srgbRed: 0.10, green: 0.12, blue: 0.16, alpha: 1)
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isMovable = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary]
        panel.animationBehavior = .none

        let view = TestPanelView(frame: CGRect(origin: .zero, size: panelSize))
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor(srgbRed: 0.10, green: 0.12, blue: 0.16, alpha: 1).cgColor

        func addButton(_ title: String, _ local: CGRect) {
            let button = NSButton(title: title, target: nil, action: nil)
            button.bezelStyle = .rounded
            button.controlSize = .large
            button.font = .systemFont(ofSize: 18, weight: .medium)
            button.frame = local
            view.addSubview(button)
        }
        addButton("Ready", readyLocal)
        addButton("Beta", betaLocal)
        addButton("Gamma", gammaLocal)
        addButton("Delta", deltaLocal)
        addButton("Alpha", alphaLocal)
        let label = NSTextField(labelWithString: "SnapCursor self-test panel. Flicking near Beta from below.")
        label.textColor = .white
        label.font = .systemFont(ofSize: 15, weight: .medium)
        label.frame = CGRect(x: 24, y: 16, width: 760, height: 24)
        view.addSubview(label)
        panel.contentView = view
        panel.orderFrontRegardless()

        // Park the real cursor over the panel before the engine freezes the
        // hardware link.
        CGWarpMouseCursorPosition(home)
        CGAssociateMouseAndMouseCursorPosition(1)
        // Let the panel finish ordering in and register with the window
        // server before the engine performs its first AX hit test.
        let panelSettle = Date().addingTimeInterval(0.35)
        while Date() < panelSettle {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.02))
        }

        let engine = EngineController(strength: .balanced)
        let box = ResultBox()
        var finished = false

        func postMoved(delta: CGVector) {
            guard let event = CGEvent(
                mouseEventSource: nil,
                mouseType: .mouseMoved,
                mouseCursorPosition: CGPoint(x: 10, y: 10),
                mouseButton: .left
            ) else { return }
            event.flags = []
            event.setIntegerValueField(.mouseEventDeltaX, value: Int64(delta.dx.rounded()))
            event.setIntegerValueField(.mouseEventDeltaY, value: Int64(delta.dy.rounded()))
            event.post(tap: .cghidEventTap)
        }

        guard engine.start() else {
            print("FAIL: engine did not start (event tap unavailable)")
            panel.orderOut(nil)
            panel.close()
            CGWarpMouseCursorPosition(savedCursor)
            CGAssociateMouseAndMouseCursorPosition(1)
            return 1
        }

        DispatchQueue.global(qos: .userInteractive).async {
            func waitForEngine(since count: UInt64, timeout: Double = 0.03) -> Bool {
                let deadline = MonoClock.now() + timeout
                while engine.processedMoveCount <= count {
                    if MonoClock.now() > deadline { return false }
                    usleep(150)
                }
                return true
            }

            // The engine took cursor control at `home` and scanned there. Wait
            // for the panel's buttons to show up.
            let scanDeadline = MonoClock.now() + 5.0
            while MonoClock.now() < scanDeadline {
                if let outcome = engine.lastScanOutcome,
                   outcome.targets.contains(where: { $0.title == "Beta" && $0.role == "AXButton" }) {
                    box.scanSeen = true
                    box.scanApp = outcome.appName ?? "?"
                    box.scanTitles = outcome.targets.map { $0.title }
                    box.scanMs = outcome.durationMs
                    break
                }
                usleep(40_000)
            }

            if box.scanSeen {
                usleep(150_000)
                var currentCursor = CGEvent(source: nil)?.location ?? home
                // Hardware reports after a warp carry the warp displacement in
                // their deltas (see Wine's Mac driver notes). Track the delta
                // the engine warped by last and fold it into the next synthetic
                // report so the harness behaves like a real mouse.
                var lastWarpDelta = CGVector.zero

                func dispatchHandDelta(_ handDelta: CGVector) -> (position: CGPoint, assistStep: CGFloat, jump: CGFloat) {
                    let raw = CGVector(dx: handDelta.dx + lastWarpDelta.dx, dy: handDelta.dy + lastWarpDelta.dy)
                    let old = currentCursor
                    let before = engine.processedMoveCount
                    postMoved(delta: raw)
                    _ = waitForEngine(since: before)
                    usleep(500)
                    let newPosition = CGEvent(source: nil)?.location ?? old
                    lastWarpDelta = CGVector(dx: newPosition.x - old.x, dy: newPosition.y - old.y)
                    currentCursor = newPosition
                    let unsteered = CGPoint(x: old.x + handDelta.dx, y: old.y + handDelta.dy)
                    let assistStep = hypot(newPosition.x - unsteered.x, newPosition.y - unsteered.y)
                    let jump = hypot(newPosition.x - old.x, newPosition.y - old.y)
                    return (newPosition, assistStep, jump)
                }

                // Flick: 250pt of hand travel along a line aimed 8 degrees to
                // the right of Beta's centre. Deltas are integer pixel steps
                // from a smoothstep curve, like real hardware reports.
                let handTravel = 250.0
                let offAxis = 8.0 * Double.pi / 180.0
                let dirX = sin(offAxis)
                let dirY = -cos(offAxis)
                let steps = 34
                let period = 1.0 / 120.0
                let start = MonoClock.now() + 0.03
                var previousCumX = 0.0
                var previousCumY = 0.0
                for index in 1...steps {
                    let due = start + Double(index) * period
                    let now = MonoClock.now()
                    if due > now { usleep(useconds_t((due - now) * 1_000_000)) }
                    let u = Double(index) / Double(steps)
                    let progress = 3 * u * u - 2 * u * u * u
                    let cumX = (handTravel * progress * dirX).rounded()
                    let cumY = (handTravel * progress * dirY).rounded()
                    let step = CGVector(dx: cumX - previousCumX, dy: cumY - previousCumY)
                    previousCumX = cumX
                    previousCumY = cumY
                    let result = dispatchHandDelta(step)
                    if result.assistStep > 0.05 {
                        box.assistFrames += 1
                        box.assistedTravel += result.assistStep
                    }
                    box.maxFrameJump = max(box.maxFrameJump, result.jump)
                }
                let finalCursor = currentCursor
                let rawEndpoint = CGPoint(x: home.x + previousCumX, y: home.y + previousCumY)
                box.rawDistanceToTarget = hypot(rawEndpoint.x - betaCenter.x, rawEndpoint.y - betaCenter.y)
                box.finalDistanceToTarget = hypot(finalCursor.x - betaCenter.x, finalCursor.y - betaCenter.y)
                box.notes.append(String(format: "raw endpoint=(%.1f,%.1f) dist=%.1f | guided endpoint=(%.1f,%.1f) dist=%.1f | target centre=(%.1f,%.1f)", rawEndpoint.x, rawEndpoint.y, box.rawDistanceToTarget, finalCursor.x, finalCursor.y, box.finalDistanceToTarget, betaCenter.x, betaCenter.y))
                box.notes.append(String(format: "assist frames=%d assistedTravel=%.1f maxFrameJump=%.1f", box.assistFrames, box.assistedTravel, box.maxFrameJump))

                // Stop moving: no drift, no pin.
                let resting = CGEvent(source: nil)?.location ?? finalCursor
                usleep(350_000)
                let afterRest = CGEvent(source: nil)?.location ?? resting
                box.driftAfterStop = hypot(afterRest.x - resting.x, afterRest.y - resting.y)

                // Leave downward in six 10pt hand steps: movement must be 1:1.
                let exitStart = afterRest
                currentCursor = exitStart
                for _ in 0..<6 {
                    _ = dispatchHandDelta(CGVector(dx: 0, dy: 10))
                }
                let exitCursor = currentCursor
                box.exitOffset = CGPoint(x: exitCursor.x - exitStart.x, y: exitCursor.y - exitStart.y)
                box.expectedExitOffset = CGPoint(x: 0, y: 60)
            }
            DispatchQueue.main.async {
                finished = true
            }
        }

        let deadline = Date().addingTimeInterval(14)
        while !finished && Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.02))
        }
        let timedOut = !finished
        let assistTotal = engine.assistDistance
        engine.stop()
        panel.orderOut(nil)
        panel.close()
        CGAssociateMouseAndMouseCursorPosition(1)
        CGWarpMouseCursorPosition(savedCursor)
        CGAssociateMouseAndMouseCursorPosition(1)

        print("e2e panel origin=\(NSStringFromPoint(origin)) home=(\(Int(home.x)),\(Int(home.y))) betaCenter=(\(Int(betaCenter.x)),\(Int(betaCenter.y)))")
        print("scan seen=\(box.scanSeen) app=\(box.scanApp) ms=\(Int(box.scanMs)) titles=\(box.scanTitles)")
        for note in box.notes { print(note) }
        print(String(format: "engine assist total=%.1f | distance to target raw=%.1f guided=%.1f | driftAfterStop=%.2f", assistTotal, box.rawDistanceToTarget, box.finalDistanceToTarget, box.driftAfterStop))
        print(String(format: "exit offset=(%.1f,%.1f) expected=(%.1f,%.1f)", box.exitOffset.x, box.exitOffset.y, box.expectedExitOffset.x, box.expectedExitOffset.y))
        print("log: \(Log.filePath)")

        let guidedCloser = box.finalDistanceToTarget < box.rawDistanceToTarget - 15
        let smooth = box.assistFrames >= 3 && box.maxFrameJump < 25
        let stayedPut = box.driftAfterStop < 0.6
        let exitError = hypot(box.exitOffset.x - box.expectedExitOffset.x, box.exitOffset.y - box.expectedExitOffset.y)
        let leftCleanly = exitError < 1.5
        let pass = !timedOut && box.scanSeen && guidedCloser && smooth && assistTotal > 15 && stayedPut && leftCleanly
        print(pass ? "E2E PASS" : "E2E FAIL")
        return pass ? 0 : 1
    }
}
