import AppKit
import SnapCore

/// Renders an offscreen mock page with the real overlay drawing code so the
/// look can be checked without touching the live desktop.
enum PreviewRenderer {
    struct Output {
        let aimingPath: String?
        let notes: [String]
    }

    static func mockTargets() -> [Target] {
        [
            Target(rect: CGRect(x: 150, y: 118, width: 96, height: 34), role: "AXLink", title: "Issues"),
            Target(rect: CGRect(x: 260, y: 118, width: 138, height: 34), role: "AXLink", title: "Pull requests"),
            Target(rect: CGRect(x: 1080, y: 118, width: 128, height: 34), role: "AXButton", title: "Notifications"),
            Target(rect: CGRect(x: 1220, y: 118, width: 150, height: 34), role: "AXButton", title: "Star"),
            Target(rect: CGRect(x: 430, y: 191, width: 310, height: 38), role: "AXTextField", title: "Go to file"),
            Target(rect: CGRect(x: 752, y: 189, width: 112, height: 42), role: "AXButton", title: "Code"),
            Target(rect: CGRect(x: 1010, y: 196, width: 112, height: 34), role: "AXLink", title: "Readme"),
            Target(rect: CGRect(x: 1010, y: 242, width: 220, height: 34), role: "AXLink", title: "Apache-2.0 license"),
            Target(rect: CGRect(x: 60, y: 300, width: 560, height: 46), role: "AXLink", title: "AbcConjecture"),
            Target(rect: CGRect(x: 60, y: 352, width: 560, height: 46), role: "AXLink", title: "AbelianVarieties"),
            Target(rect: CGRect(x: 60, y: 404, width: 560, height: 46), role: "AXLink", title: "AlgebraicGeometry"),
            Target(rect: CGRect(x: 60, y: 456, width: 560, height: 46), role: "AXLink", title: "AnabelianGeometry"),
            Target(rect: CGRect(x: 60, y: 508, width: 560, height: 46), role: "AXLink", title: "ArtinConjecture"),
        ]
    }

    private struct Simulation {
        let targets: [Target]
        let aiming: OverlayScene
        let notes: [String]
    }

    private static func simulate() -> Simulation {
        let targets = mockTargets()
        let start = CGPoint(x: 930, y: 650)
        let star = targets.first { $0.title == "Star" }!
        var brain = CursorBrain(config: .balanced)
        brain.reset(time: 100.0, position: start)
        var bestScene: OverlayScene = .empty
        var notes: [String] = []

        // Closed loop: the hand moves by smoothstep deltas along a line aimed a
        // little off-centre. The cursor position carries over from the brain's
        // guided output of previous frames, like real relative mouse events
        // arriving after a warp.
        let startTime = 100.0
        let hz = 120.0
        let duration = 0.24
        let handTravel = 120.0
        let aimOffsetDegrees = 9.0
        let directionToStar = atan2(Double(star.center.y - start.y), Double(star.center.x - start.x))
        let handAngle = directionToStar + aimOffsetDegrees * .pi / 180.0
        let ux = cos(handAngle)
        let uy = sin(handAngle)
        let steps = Int(round(duration * hz))
        var previousProgress = 0.0
        var bestScore = -1.0
        for index in 1...steps {
            let elapsed = Double(index) / hz
            let u = min(1.0, max(0.0, elapsed / duration))
            let progress = 3 * u * u - 2 * u * u * u
            let handStep = handTravel * (progress - previousProgress)
            previousProgress = progress
            let time = startTime + elapsed
            let output = brain.handleMove(
                time: time,
                handDelta: CGVector(dx: ux * handStep, dy: uy * handStep),
                bypass: false,
                targets: targets
            )
            _ = output.position
            let scene = brain.scene(at: time)
            if !scene.entries.isEmpty {
                let score = Double(scene.entries.count) + output.assistStrength
                if score >= bestScore {
                    bestScore = score
                    bestScene = scene
                }
            }
        }
        notes.append("preview: hand travel \(Int(handTravel))pt aimed \(aimOffsetDegrees)deg off Star")
        notes.append("preview: entries=\(bestScene.entries.map { $0.target.title }) cursor=(\(Int(bestScene.cursor.x)),\(Int(bestScene.cursor.y)))")
        notes.append("preview: assist applied=\(String(format: "%.1f", brain.totalAssistDistance))pt over \(steps) frames")
        if bestScene.isEmpty {
            notes.append("no aiming scene produced")
        }
        return Simulation(targets: targets, aiming: bestScene, notes: notes)
    }

    static func render(to path: String) -> Output {
        _ = NSApplication.shared
        let sim = simulate()
        guard !sim.aiming.isEmpty else {
            return Output(aimingPath: nil, notes: sim.notes)
        }
        _ = writeImage(targets: sim.targets, scene: sim.aiming, to: path)
        return Output(aimingPath: path, notes: sim.notes)
    }

    /// Same scene as `render`, but drawn through the real OverlayView CALayers
    /// so the live layer code path is verified offscreen.
    static func renderLayerCheck(to path: String) -> Output {
        _ = NSApplication.shared
        let sim = simulate()
        guard !sim.aiming.isEmpty else {
            return Output(aimingPath: nil, notes: sim.notes)
        }
        _ = writeLayerImage(targets: sim.targets, scene: sim.aiming, to: path)
        return Output(aimingPath: path, notes: sim.notes)
    }

    private static func writeLayerImage(targets: [Target], scene: OverlayScene, to path: String) -> Bool {
        let width = 1440
        let height = 900
        let frame = CGRect(x: 0, y: 0, width: width, height: height)
        let view = OverlayView(frame: frame)
        view.wantsLayer = true
        view.layer?.backgroundColor = CGColor.clear
        view.apply(scene: scene, screenFrame: frame, primaryHeight: CGFloat(height))
        CATransaction.flush()

        guard let bitmap = makeBitmap(width: width, height: height) else { return false }
        guard let base = NSGraphicsContext(bitmapImageRep: bitmap) else { return false }
        let flipped = NSGraphicsContext(cgContext: base.cgContext, flipped: true)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = flipped
        defer { NSGraphicsContext.restoreGraphicsState() }
        let cg = flipped.cgContext
        cg.translateBy(x: 0, y: CGFloat(height))
        cg.scaleBy(x: 1, y: -1)
        drawMockPage(cg: cg, width: width, height: height, targets: targets)
        drawMockCursor(cg: cg, at: scene.cursor)
        view.layer?.render(in: cg)
        return save(bitmap, to: path)
    }

    private static func makeBitmap(width: Int, height: Int) -> NSBitmapImageRep? {
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: width,
            pixelsHigh: height,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }
        bitmap.size = NSSize(width: width, height: height)
        return bitmap
    }

    private static func save(_ bitmap: NSBitmapImageRep, to path: String) -> Bool {
        guard let data = bitmap.representation(using: .png, properties: [:]) else { return false }
        do {
            try data.write(to: URL(fileURLWithPath: path))
            return true
        } catch {
            print("preview write failed: \(error)")
            return false
        }
    }

    // MARK: - Bitmap canvas

    private static func writeImage(targets: [Target], scene: OverlayScene, to path: String) -> Bool {
        let width = 1440
        let height = 900
        guard let bitmap = makeBitmap(width: width, height: height) else { return false }
        guard let base = NSGraphicsContext(bitmapImageRep: bitmap) else { return false }
        let flipped = NSGraphicsContext(cgContext: base.cgContext, flipped: true)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = flipped
        defer { NSGraphicsContext.restoreGraphicsState() }
        let cg = flipped.cgContext
        // The bitmap context starts bottom-left. Flip it so the same top-left
        // coordinates used by AX and CGEvent work here too.
        cg.translateBy(x: 0, y: CGFloat(height))
        cg.scaleBy(x: 1, y: -1)
        drawMockPage(cg: cg, width: width, height: height, targets: targets)
        drawOverlay(cg: cg, scene: scene)
        drawMockCursor(cg: cg, at: scene.cursor)
        return save(bitmap, to: path)
    }

    private static func color(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> CGColor {
        CGColor(srgbRed: r, green: g, blue: b, alpha: a)
    }

    private static func fillRounded(_ cg: CGContext, _ rect: CGRect, radius: CGFloat, fill: CGColor?, stroke: CGColor? = nil, lineWidth: CGFloat = 1) {
        let r = min(radius, min(rect.width, rect.height) / 2)
        let path = CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil)
        if let fill {
            cg.addPath(path)
            cg.setFillColor(fill)
            cg.fillPath()
        }
        if let stroke {
            cg.addPath(path)
            cg.setStrokeColor(stroke)
            cg.setLineWidth(lineWidth)
            cg.strokePath()
        }
    }

    private static func drawText(_ text: String, at point: CGPoint, font: NSFont, color: CGColor, width: CGFloat? = nil, alignment: NSTextAlignment = .left) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = alignment
        paragraph.lineBreakMode = .byTruncatingTail
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor(cgColor: color) ?? NSColor.labelColor,
            .paragraphStyle: paragraph,
        ]
        let string = NSAttributedString(string: text, attributes: attributes)
        if let width {
            string.draw(with: CGRect(x: point.x, y: point.y, width: width, height: font.pointSize * 1.6), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        } else {
            string.draw(at: point)
        }
    }

    private static func verticallyCenteredLabel(_ text: String, in rect: CGRect, font: NSFont, color: CGColor, alignment: NSTextAlignment = .center, inset: CGFloat = 0) {
        let height = font.pointSize * 1.5
        let y = rect.midY - height / 2 + 1
        drawText(text, at: CGPoint(x: rect.minX + inset, y: y), font: font, color: color, width: rect.width - inset * 2, alignment: alignment)
    }

    private static func drawMockPage(cg: CGContext, width: Int, height: Int, targets: [Target]) {
        let w = CGFloat(width)
        let h = CGFloat(height)
        let ink = color(0.14, 0.16, 0.19)
        let muted = color(0.40, 0.44, 0.48)
        let link = color(0.06, 0.38, 0.78)
        let border = color(0.82, 0.85, 0.88)

        cg.setFillColor(color(0.965, 0.972, 0.98))
        cg.fill(CGRect(x: 0, y: 0, width: w, height: h))

        // Top bar
        cg.setFillColor(color(1, 1, 1))
        cg.fill(CGRect(x: 0, y: 0, width: w, height: 74))
        cg.setFillColor(border)
        cg.fill(CGRect(x: 0, y: 74, width: w, height: 1))
        drawText("constantterm / gln", at: CGPoint(x: 40, y: 24), font: .systemFont(ofSize: 21, weight: .semibold), color: ink)

        // Main card
        let card = CGRect(x: 40, y: 270, width: 660, height: 380)
        fillRounded(cg, card, radius: 8, fill: color(1, 1, 1), stroke: border, lineWidth: 1)
        drawText("constantterm", at: CGPoint(x: 64, y: 283), font: .systemFont(ofSize: 15, weight: .semibold), color: ink)
        drawText("README", at: CGPoint(x: 168, y: 284), font: .systemFont(ofSize: 14, weight: .regular), color: muted)
        drawText("9924a35 · 2 days ago", at: CGPoint(x: 470, y: 286), font: .systemFont(ofSize: 12, weight: .regular), color: muted)
        drawText("2 Commits", at: CGPoint(x: 614, y: 286), font: .systemFont(ofSize: 12, weight: .regular), color: muted)

        // Right column heading
        drawText("About", at: CGPoint(x: 1010, y: 122), font: .systemFont(ofSize: 17, weight: .semibold), color: ink)

        // Targets styled as the matching GitHub controls.
        for target in targets {
            let r = target.rect
            switch target.title {
            case "Issues", "Pull requests", "Notifications", "Star":
                fillRounded(cg, r, radius: 7, fill: color(0.93, 0.945, 0.96))
                verticallyCenteredLabel(target.title, in: r, font: .systemFont(ofSize: 14, weight: .medium), color: ink)
            case "Go to file":
                fillRounded(cg, r, radius: 7, fill: color(1, 1, 1), stroke: border, lineWidth: 1)
                // Small magnifier icon
                let iconCenter = CGPoint(x: r.minX + 20, y: r.midY - 1)
                cg.setStrokeColor(muted)
                cg.setLineWidth(1.5)
                cg.strokeEllipse(in: CGRect(x: iconCenter.x - 4.5, y: iconCenter.y - 4.5, width: 9, height: 9))
                cg.move(to: CGPoint(x: iconCenter.x + 3.2, y: iconCenter.y + 3.2))
                cg.addLine(to: CGPoint(x: iconCenter.x + 7, y: iconCenter.y + 7))
                cg.strokePath()
                verticallyCenteredLabel(target.title, in: r, font: .systemFont(ofSize: 14, weight: .regular), color: muted, alignment: .left, inset: 36)
            case "Code":
                fillRounded(cg, r, radius: 7, fill: color(0.12, 0.53, 0.24))
                verticallyCenteredLabel("‹›  " + target.title, in: r, font: .systemFont(ofSize: 15, weight: .semibold), color: color(1, 1, 1))
            case "Readme", "Apache-2.0 license":
                fillRounded(cg, r, radius: 8, fill: color(0.965, 0.972, 0.98), stroke: border, lineWidth: 1)
                verticallyCenteredLabel(target.title, in: r, font: .systemFont(ofSize: 13.5, weight: .regular), color: ink)
            default:
                // File rows
                let midY = r.midY
                fillRounded(cg, CGRect(x: r.minX + 16, y: midY - 9, width: 18, height: 18), radius: 4, fill: color(0.33, 0.68, 1.0, 0.75))
                drawText(target.title, at: CGPoint(x: r.minX + 44, y: midY - 11), font: .systemFont(ofSize: 15, weight: .regular), color: link)
                drawText("Lean sources, comparator…", at: CGPoint(x: r.minX + 305, y: midY - 10), font: .systemFont(ofSize: 13.5, weight: .regular), color: muted)
                drawText("2 days ago", at: CGPoint(x: r.minX + 485, y: midY - 9), font: .systemFont(ofSize: 12, weight: .regular), color: muted)
                cg.setFillColor(color(0.90, 0.92, 0.94))
                cg.fill(CGRect(x: r.minX, y: r.maxY - 1, width: r.width, height: 1))
            }
        }
    }

    private static func drawOverlay(cg: CGContext, scene: OverlayScene) {
        guard !scene.isEmpty else { return }
        cg.saveGState()
        let opacity = CGFloat(scene.opacity)

        for entry in scene.entries.reversed() {
            let isPrimary = entry.isPrimary
            let entryOpacity = opacity * CGFloat(isPrimary ? 1.0 : OverlayStyle.secondaryOpacity)
            let lineColor = isPrimary ? OverlayStyle.primary : OverlayStyle.secondary
            let fillColor = isPrimary ? OverlayStyle.primaryFill : OverlayStyle.secondaryFill

            let curve = entry.curve
            let path = CGMutablePath()
            path.move(to: curve.start)
            path.addCurve(to: curve.end, control1: curve.control1, control2: curve.control2)
            if !isPrimary {
                cg.saveGState()
                cg.addPath(path)
                cg.setStrokeColor(OverlayStyle.secondaryUnderlay.withAlpha(Double(entryOpacity)).cgColor)
                cg.setLineWidth(OverlayStyle.secondaryUnderlayWidth)
                cg.setLineCap(.round)
                cg.strokePath()
                cg.restoreGState()
            }
            cg.saveGState()
            cg.setShadow(offset: .zero, blur: OverlayStyle.shadowBlur, color: OverlayStyle.shadow.withAlpha(Double(entryOpacity)).cgColor)
            cg.addPath(path)
            cg.setStrokeColor(lineColor.withAlpha(Double(entryOpacity)).cgColor)
            cg.setLineWidth(isPrimary ? OverlayStyle.primaryLineWidth : OverlayStyle.secondaryLineWidth)
            cg.setLineCap(.round)
            cg.strokePath()
            cg.restoreGState()

            let outset = isPrimary ? OverlayStyle.highlightOutsetPrimary : OverlayStyle.highlightOutsetSecondary
            let rect = entry.target.rect.insetBy(dx: -outset, dy: -outset)
            let radius = min(OverlayStyle.highlightCornerRadius, rect.height / 2)
            let box = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
            cg.saveGState()
            cg.setShadow(offset: .zero, blur: OverlayStyle.shadowBlur, color: OverlayStyle.shadow.withAlpha(Double(entryOpacity)).cgColor)
            cg.addPath(box)
            cg.setFillColor(fillColor.withAlpha(Double(entryOpacity)).cgColor)
            cg.fillPath()
            cg.addPath(box)
            cg.setStrokeColor(lineColor.withAlpha(Double(entryOpacity)).cgColor)
            cg.setLineWidth(isPrimary ? OverlayStyle.primaryBorderWidth : OverlayStyle.secondaryBorderWidth)
            cg.strokePath()
            cg.restoreGState()
        }

        if let primary = scene.entries.first {
            let radius = OverlayStyle.primaryAnchorDotRadius
            let dot = CGRect(x: primary.target.center.x - radius, y: primary.target.center.y - radius, width: radius * 2, height: radius * 2)
            cg.addPath(CGPath(ellipseIn: dot, transform: nil))
            cg.setFillColor(OverlayStyle.anchorDot.withAlpha(Double(opacity)).cgColor)
            cg.fillPath()
        }
        cg.restoreGState()
    }

    private static func drawMockCursor(cg: CGContext, at point: CGPoint) {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: point.x, y: point.y))
        path.addLine(to: CGPoint(x: point.x, y: point.y + 22))
        path.addLine(to: CGPoint(x: point.x + 5.6, y: point.y + 17.2))
        path.addLine(to: CGPoint(x: point.x + 9.6, y: point.y + 26.2))
        path.addLine(to: CGPoint(x: point.x + 13.2, y: point.y + 24.6))
        path.addLine(to: CGPoint(x: point.x + 9.4, y: point.y + 15.8))
        path.addLine(to: CGPoint(x: point.x + 15.5, y: point.y + 15.4))
        path.closeSubpath()
        cg.addPath(path)
        cg.setFillColor(CGColor(srgbRed: 0.05, green: 0.05, blue: 0.08, alpha: 1))
        cg.fillPath()
        cg.addPath(path)
        cg.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        cg.setLineWidth(1.8)
        cg.setLineJoin(.round)
        cg.strokePath()
    }
}
