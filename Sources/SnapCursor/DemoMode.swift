import AppKit
import ApplicationServices
import CoreGraphics
import SnapCore

/// Records-ready demo: a clean nonactivating page with real AppKit controls,
/// driven by the real engine with the real cursor and overlay. Used by
/// `SnapCursor --demo` while `screencapture` records this panel's screen rect.
enum DemoMode {
    private static let panelWidth: CGFloat = 1280
    private static let panelHeight: CGFloat = 800

    private final class DemoPageView: NSView {
        override var isFlipped: Bool { true }

        override func draw(_ dirtyRect: NSRect) {
            let bg = NSColor(srgbRed: 0.955, green: 0.965, blue: 0.982, alpha: 1)
            bg.setFill()
            bounds.fill()

            // Header bar.
            NSColor.white.setFill()
            CGRect(x: 0, y: 0, width: bounds.width, height: 64).fill()
            NSColor(srgbRed: 0.86, green: 0.89, blue: 0.93, alpha: 1).setFill()
            CGRect(x: 0, y: 63.5, width: bounds.width, height: 1).fill()

            drawText("SnapCursor Playground", at: CGPoint(x: 32, y: 21), font: .systemFont(ofSize: 20, weight: .bold), color: NSColor(srgbRed: 0.10, green: 0.13, blue: 0.19, alpha: 1))
            drawRightText("LIVE CURSOR · REAL OVERLAY", rightX: bounds.width - 32, y: 25, font: .monospacedSystemFont(ofSize: 12, weight: .semibold), color: NSColor(srgbRed: 0.04, green: 0.43, blue: 0.90, alpha: 1))

            drawText("A small page. A real cursor.", at: CGPoint(x: 80, y: 88), font: .systemFont(ofSize: 31, weight: .bold), color: NSColor(srgbRed: 0.10, green: 0.13, blue: 0.19, alpha: 1))
            drawText("Explore the repo", at: CGPoint(x: 80, y: 326), font: .systemFont(ofSize: 14, weight: .semibold), color: NSColor(srgbRed: 0.40, green: 0.45, blue: 0.53, alpha: 1))

            // Decorative intro copy, drawn rather than a control so the
            // overlay stays on the button the cursor actually lands on.
            let intro = "Move toward a button, a link, or a block of text. SnapCursor gives the cursor a small pull in the direction you are already going. No snapping. Leave whenever you like."
            let introParagraph = NSMutableParagraphStyle()
            introParagraph.lineBreakMode = .byWordWrapping
            introParagraph.lineSpacing = 2
            NSAttributedString(string: intro, attributes: [
                .font: NSFont.systemFont(ofSize: 16.5, weight: .regular),
                .foregroundColor: NSColor(srgbRed: 0.25, green: 0.30, blue: 0.38, alpha: 1),
                .paragraphStyle: introParagraph,
            ]).draw(with: CGRect(x: 80, y: 138, width: 540, height: 92), options: [.usesLineFragmentOrigin, .usesFontLeading])

            // Side card and paragraph card backgrounds.
            let cardStroke = NSColor(srgbRed: 0.86, green: 0.89, blue: 0.93, alpha: 1)
            let sideCard = NSBezierPath(roundedRect: CGRect(x: 900, y: 92, width: 300, height: 232), xRadius: 14, yRadius: 14)
            NSColor.white.setFill()
            sideCard.fill()
            cardStroke.setStroke()
            sideCard.lineWidth = 1
            sideCard.stroke()
            drawText("About", at: CGPoint(x: 922, y: 108), font: .systemFont(ofSize: 17, weight: .semibold), color: NSColor(srgbRed: 0.10, green: 0.13, blue: 0.19, alpha: 1))
            let linkColor = NSColor(srgbRed: 0.04, green: 0.42, blue: 0.88, alpha: 1)
            drawText("Readme", at: CGPoint(x: 922, y: 150), font: .systemFont(ofSize: 16, weight: .medium), color: linkColor)
            drawText("MIT License", at: CGPoint(x: 922, y: 196), font: .systemFont(ofSize: 16, weight: .medium), color: linkColor)
            drawText("Changelog", at: CGPoint(x: 922, y: 242), font: .systemFont(ofSize: 16, weight: .medium), color: linkColor)

            let paragraphCard = NSBezierPath(roundedRect: CGRect(x: 836, y: 476, width: 368, height: 124), xRadius: 14, yRadius: 14)
            NSColor.white.setFill()
            paragraphCard.fill()
            cardStroke.setStroke()
            paragraphCard.lineWidth = 1
            paragraphCard.stroke()
        }

        private func drawText(_ text: String, at point: CGPoint, font: NSFont, color: NSColor) {
            NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color]).draw(at: point)
        }

        private func drawRightText(_ text: String, rightX: CGFloat, y: CGFloat, font: NSFont, color: NSColor) {
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = .right
            let string = NSAttributedString(string: text, attributes: [
                .font: font,
                .foregroundColor: color,
                .paragraphStyle: paragraph,
            ])
            string.draw(in: CGRect(x: rightX - 520, y: y, width: 520, height: 24))
        }
    }

    static func run() -> Int32 {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        Log.reset()

        guard let screen = NSScreen.screens.first else {
            print("FAIL: no screens")
            return 1
        }
        let savedCursor = CGEvent(source: nil)?.location ?? .zero
        let screenFrame = screen.frame
        let origin = CGPoint(
            x: screenFrame.minX + floor((screenFrame.width - panelWidth) / 2),
            y: screenFrame.minY + floor((screenFrame.height - panelHeight) / 2)
        )
        let panelTopLeft = CGPoint(
            x: screenFrame.minX + floor((screenFrame.width - panelWidth) / 2),
            y: screenFrame.maxY - (origin.y + panelHeight)
        )

        func globalPoint(_ local: CGPoint) -> CGPoint {
            CGPoint(x: panelTopLeft.x + local.x, y: panelTopLeft.y + local.y)
        }

        let panel = NSPanel(
            contentRect: CGRect(origin: origin, size: CGSize(width: panelWidth, height: panelHeight)),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.appearance = NSAppearance(named: .aqua)
        panel.isOpaque = true
        panel.backgroundColor = NSColor(srgbRed: 0.955, green: 0.965, blue: 0.982, alpha: 1)
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isMovable = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary]
        panel.animationBehavior = .none

        let view = DemoPageView(frame: CGRect(x: 0, y: 0, width: panelWidth, height: panelHeight))
        panel.contentView = view

        let bodyInk = NSColor(srgbRed: 0.25, green: 0.30, blue: 0.38, alpha: 1)

        func addLabel(_ text: String, frame: CGRect, font: NSFont, color: NSColor) {
            let label = NSTextField(wrappingLabelWithString: text)
            label.frame = frame
            label.font = font
            label.textColor = color
            label.isSelectable = false
            label.isEditable = false
            label.drawsBackground = false
            label.isBordered = false
            label.cell?.wraps = true
            label.cell?.isScrollable = false
            label.lineBreakMode = .byWordWrapping
            view.addSubview(label)
        }

        func addButton(_ title: String, frame: CGRect, link: Bool = false) {
            let button = NSButton(title: title, target: nil, action: nil)
            button.frame = frame
            if link {
                button.isBordered = false
                button.alignment = .left
                button.attributedTitle = NSAttributedString(string: title, attributes: [
                    .font: NSFont.systemFont(ofSize: 16, weight: .medium),
                    .foregroundColor: NSColor(srgbRed: 0.04, green: 0.42, blue: 0.88, alpha: 1),
                ])
            } else {
                button.bezelStyle = .rounded
                button.font = NSFont.systemFont(ofSize: 16, weight: .semibold)
            }
            view.addSubview(button)
        }

        // Paragraphs are real NSTextFields, so AX exposes them as AXStaticText.
        addLabel(
            "Every target is read from the macOS Accessibility tree: buttons, links, Dock icons, menu bar items and paragraphs. No screenshots. No cloud.",
            frame: CGRect(x: 856, y: 492, width: 328, height: 92),
            font: .systemFont(ofSize: 15.5, weight: .regular),
            color: bodyInk
        )

        // Buttons in the main row.
        addButton("Star", frame: CGRect(x: 80, y: 240, width: 170, height: 46))
        addButton("Follow", frame: CGRect(x: 270, y: 240, width: 160, height: 46))
        addButton("Share", frame: CGRect(x: 450, y: 240, width: 140, height: 46))
        // Repo buttons.
        addButton("SnapCore", frame: CGRect(x: 80, y: 354, width: 186, height: 58))
        addButton("SnapCursor", frame: CGRect(x: 284, y: 354, width: 186, height: 58))
        addButton("MCP Server", frame: CGRect(x: 488, y: 354, width: 186, height: 58))

        panel.orderFrontRegardless()
        FileHandle.standardOutput.write(Data("DEMO RECT \(Int(panelTopLeft.x)),\(Int(panelTopLeft.y)),\(Int(panelWidth)),\(Int(panelHeight))\n".utf8))

        // Local layout coordinates (top-left origin).
        let starCenter = CGPoint(x: 165, y: 263)
        let shareCenter = CGPoint(x: 520, y: 263)
        let starStartLocal = CGPoint(x: starCenter.x, y: starCenter.y + 318)
        let shareStartLocal = CGPoint(x: shareCenter.x, y: shareCenter.y + 318)
        let softStartLocal = CGPoint(x: 900, y: 760)
        let softAimLocal = CGPoint(x: 900, y: 540)
        let startGlobal = globalPoint(starStartLocal)

        // Park the cursor at the first flick's start point before the engine
        // freezes the hardware link, then let the panel settle.
        CGWarpMouseCursorPosition(startGlobal)
        CGAssociateMouseAndMouseCursorPosition(1)
        let settleUntil = Date().addingTimeInterval(0.45)
        while Date() < settleUntil {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.02))
        }

        let engine = EngineController(strength: .balanced)
        engine.setShowHints(true)
        guard engine.start() else {
            print("FAIL: engine did not start")
            panel.orderOut(nil)
            panel.close()
            CGWarpMouseCursorPosition(savedCursor)
            CGAssociateMouseAndMouseCursorPosition(1)
            return 1
        }

        var finished = false
        var resultLines: [String] = []

        func onMain(_ work: @escaping () -> Void) {
            DispatchQueue.main.sync(execute: work)
        }

        DispatchQueue.global(qos: .userInteractive).async {
            func waitForEngine(since count: UInt64, timeout: Double = 0.05) -> Bool {
                let deadline = MonoClock.now() + timeout
                while engine.processedMoveCount <= count {
                    if MonoClock.now() > deadline { return false }
                    usleep(100)
                }
                return true
            }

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

            // Wait for the initial AX scan to find the real controls.
            let scanDeadline = MonoClock.now() + 4.0
            var sawStar = false
            while MonoClock.now() < scanDeadline {
                if let outcome = engine.lastScanOutcome,
                   outcome.targets.contains(where: { $0.title == "Star" && $0.role == "AXButton" }) {
                    sawStar = true
                    resultLines.append("scan: \(outcome.targets.count) targets in \(outcome.appName ?? "?")")
                    break
                }
                usleep(40_000)
            }
            if !sawStar {
                resultLines.append("scan: Star not found")
            }

            FileHandle.standardOutput.write(Data("DEMO READY\n".utf8))
            // A little lead-in so the screen recording captures the settled page.
            usleep(1_150_000)

            var lastWarpDelta = CGVector.zero
            var currentCursor = CGEvent(source: nil)?.location ?? startGlobal

            func dispatchHandDelta(_ handDelta: CGVector) -> CGPoint {
                let old = currentCursor
                let raw = CGVector(dx: handDelta.dx + lastWarpDelta.dx, dy: handDelta.dy + lastWarpDelta.dy)
                let before = engine.processedMoveCount
                postMoved(delta: raw)
                _ = waitForEngine(since: before)
                usleep(700)
                let newPosition = CGEvent(source: nil)?.location ?? old
                lastWarpDelta = CGVector(dx: newPosition.x - old.x, dy: newPosition.y - old.y)
                currentCursor = newPosition
                return newPosition
            }

            func smoothMove(from start: CGPoint, toward target: CGPoint, offsetDegrees: Double, travel: Double, steps: Int, duration: Double, label: String) -> CGPoint {
                let dx = Double(target.x - start.x)
                let dy = Double(target.y - start.y)
                let baseAngle = atan2(dy, dx)
                let angle = baseAngle + offsetDegrees * .pi / 180.0
                let ux = cos(angle)
                let uy = sin(angle)
                var previousCumX = 0.0
                var previousCumY = 0.0
                let period = duration / Double(steps)
                let firstDue = MonoClock.now() + 0.02
                var finalPosition = start
                for index in 1...steps {
                    let due = firstDue + Double(index - 1) * period
                    let now = MonoClock.now()
                    if due > now { usleep(useconds_t((due - now) * 1_000_000)) }
                    let u = Double(index) / Double(steps)
                    let progress = u * u * (3 - 2 * u)
                    let cumX = (travel * progress * ux).rounded()
                    let cumY = (travel * progress * uy).rounded()
                    let step = CGVector(dx: cumX - previousCumX, dy: cumY - previousCumY)
                    previousCumX = cumX
                    previousCumY = cumY
                    finalPosition = dispatchHandDelta(step)
                }
                resultLines.append(String(format: "%@ end=(%.1f,%.1f)", label, finalPosition.x, finalPosition.y))
                return finalPosition
            }

            func moveTo(_ target: CGPoint, duration: Double, steps: Int) {
                let dx = Double(target.x - currentCursor.x)
                let dy = Double(target.y - currentCursor.y)
                var previousX = 0.0
                var previousY = 0.0
                let period = duration / Double(steps)
                let firstDue = MonoClock.now() + 0.015
                for index in 1...steps {
                    let due = firstDue + Double(index - 1) * period
                    let now = MonoClock.now()
                    if due > now { usleep(useconds_t((due - now) * 1_000_000)) }
                    let u = Double(index) / Double(steps)
                    let progress = u * u * (3 - 2 * u)
                    let cumX = (dx * progress).rounded()
                    let cumY = (dy * progress).rounded()
                    let step = CGVector(dx: cumX - previousX, dy: cumY - previousY)
                    previousX = cumX
                    previousY = cumY
                    _ = dispatchHandDelta(step)
                }
            }

            func inside(_ point: CGPoint, _ rect: CGRect) -> Bool {
                rect.insetBy(dx: 1, dy: 1).contains(point)
            }

            // 1. Flick up from below toward Star, aimed 8 degrees off-centre.
            _ = smoothMove(from: currentCursor, toward: globalPoint(starCenter), offsetDegrees: 8, travel: 250, steps: 43, duration: 0.36, label: "flick1")
            let starRectGlobal = CGRect(origin: globalPoint(CGPoint(x: 80, y: 240)), size: CGSize(width: 170, height: 46))
            resultLines.append(String(format: "star inside=%@ dist=%.1f", inside(currentCursor, starRectGlobal) ? "yes" : "no", hypot(currentCursor.x - globalPoint(starCenter).x, currentCursor.y - globalPoint(starCenter).y)))
            usleep(1_450_000)

            // 2. Reposition with free aim on, then flick toward Share.
            onMain { engine.setFreeAim(true) }
            usleep(120_000)
            moveTo(globalPoint(shareStartLocal), duration: 0.62, steps: 62)
            onMain { engine.setFreeAim(false) }
            usleep(260_000)
            _ = smoothMove(from: currentCursor, toward: globalPoint(shareCenter), offsetDegrees: 8, travel: 250, steps: 43, duration: 0.36, label: "flick2")
            let shareRectGlobal = CGRect(origin: globalPoint(CGPoint(x: 450, y: 240)), size: CGSize(width: 140, height: 46))
            resultLines.append(String(format: "share inside=%@ dist=%.1f", inside(currentCursor, shareRectGlobal) ? "yes" : "no", hypot(currentCursor.x - globalPoint(shareCenter).x, currentCursor.y - globalPoint(shareCenter).y)))
            usleep(1_400_000)

            // 3. Reposition below the right-hand paragraph, then approach it softly.
            onMain { engine.setFreeAim(true) }
            usleep(120_000)
            moveTo(globalPoint(softStartLocal), duration: 0.72, steps: 68)
            onMain { engine.setFreeAim(false) }
            usleep(280_000)
            _ = smoothMove(from: currentCursor, toward: globalPoint(softAimLocal), offsetDegrees: 4, travel: 140, steps: 36, duration: 0.33, label: "soft")
            let paragraphRect = CGRect(origin: globalPoint(CGPoint(x: 856, y: 492)), size: CGSize(width: 328, height: 92))
            resultLines.append("paragraph inside=\(inside(currentCursor, paragraphRect) ? "yes" : "no")")
            usleep(2_400_000)

            DispatchQueue.main.async { finished = true }
        }

        let deadline = Date().addingTimeInterval(18)
        while !finished && Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.02))
        }
        let timedOut = !finished
        engine.stop()
        panel.orderOut(nil)
        panel.close()
        CGAssociateMouseAndMouseCursorPosition(1)
        CGWarpMouseCursorPosition(savedCursor)
        CGAssociateMouseAndMouseCursorPosition(1)

        print("demo panel topLeft=\(Int(panelTopLeft.x)),\(Int(panelTopLeft.y)) size=\(Int(panelWidth))x\(Int(panelHeight))")
        for line in resultLines { print(line) }
        print(timedOut ? "DEMO TIMEOUT" : "DEMO COMPLETE")
        return timedOut ? 1 : 0
    }
}
