import AppKit
import CoreGraphics
import Foundation
import ImageIO

let canvasWidth = 1920
let canvasHeight = 1080
let canvasW = CGFloat(canvasWidth)
let canvasH = CGFloat(canvasHeight)
let fps: Double = 30
let trailerDuration: Double = 28.0
let totalFrames = Int(round(trailerDuration * fps))

let scene1Start = 0.0
let scene1End = 3.4
let scene2Start = 3.4
let scene2End = 5.2
let scene3Start = 5.2
let scene3End = 13.0
let scene4Start = 13.0
let scene4End = 19.4
let scene5Start = 19.4
let scene5End = 23.0
let scene6Start = 23.0
let scene6End = 28.0

// MARK: - Colours and small math helpers

func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: r, green: g, blue: b, alpha: a)
}

let cInk = NSColor(srgbRed: 0.965, green: 0.976, blue: 0.995, alpha: 1)
let cMuted = NSColor(srgbRed: 0.60, green: 0.675, blue: 0.795, alpha: 1)
let cBlue = NSColor(srgbRed: 0.26, green: 0.64, blue: 1.0, alpha: 1)
let cCyan = NSColor(srgbRed: 0.385, green: 0.84, blue: 1.0, alpha: 1)
let cNavy = NSColor(srgbRed: 0.035, green: 0.06, blue: 0.105, alpha: 1)

@inline(__always) func clamp01(_ v: Double) -> CGFloat {
    CGFloat(min(max(v, 0), 1))
}

func easeOut(_ t: Double) -> Double {
    let x = min(max(t, 0), 1)
    return 1 - pow(1 - x, 3)
}

func easeInOut(_ t: Double) -> Double {
    let x = min(max(t, 0), 1)
    if x < 0.5 { return 4 * x * x * x }
    return 1 - pow(-2 * x + 2, 3) / 2
}

func smoothstep(_ t: Double) -> Double {
    let x = min(max(t, 0), 1)
    return x * x * (3 - 2 * x)
}

func appear(_ t: Double, _ start: Double, _ duration: Double) -> CGFloat {
    easeOut((t - start) / duration).asCGFloat
}

func phaseAlpha(_ t: Double, _ start: Double, _ end: Double, fade: Double = 0.2) -> CGFloat {
    let fadeIn = clamp01((t - start) / fade)
    let fadeOut = clamp01((end - t) / fade)
    return min(fadeIn, fadeOut)
}

extension Double {
    var asCGFloat: CGFloat { CGFloat(self) }
}

// MARK: - Primitives

func roundedPath(_ rect: CGRect, _ radius: CGFloat) -> CGPath {
    let r = min(radius, min(rect.width, rect.height) / 2)
    return CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil)
}

func fillRounded(_ cg: CGContext, _ rect: CGRect, radius: CGFloat, color: CGColor) {
    cg.addPath(roundedPath(rect, radius))
    cg.setFillColor(color)
    cg.fillPath()
}

func strokeRounded(_ cg: CGContext, _ rect: CGRect, radius: CGFloat, color: CGColor, width: CGFloat) {
    cg.addPath(roundedPath(rect, radius))
    cg.setStrokeColor(color)
    cg.setLineWidth(width)
    cg.strokePath()
}

func drawText(
    _ text: String,
    in rect: CGRect,
    font: NSFont,
    color: NSColor,
    alpha: CGFloat = 1,
    alignment: NSTextAlignment = .left,
    kern: CGFloat = 0,
    lineSpacing: CGFloat = 0
) {
    guard alpha > 0.001 else { return }
    let paragraph = NSMutableParagraphStyle()
    paragraph.alignment = alignment
    paragraph.lineBreakMode = .byWordWrapping
    paragraph.lineSpacing = lineSpacing
    var attributes: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: color.withAlphaComponent(min(1, max(0, alpha))),
        .paragraphStyle: paragraph,
    ]
    if kern != 0 { attributes[.kern] = kern }
    NSAttributedString(string: text, attributes: attributes)
        .draw(with: rect, options: [.usesLineFragmentOrigin, .usesFontLeading])
}

func textSize(_ text: String, font: NSFont, kern: CGFloat = 0) -> CGSize {
    var attributes: [NSAttributedString.Key: Any] = [.font: font]
    if kern != 0 { attributes[.kern] = kern }
    return NSAttributedString(string: text, attributes: attributes)
        .boundingRect(with: CGSize(width: 4000, height: 500), options: [.usesLineFragmentOrigin, .usesFontLeading])
        .size
}

func drawCentered(
    _ text: String,
    y: CGFloat,
    font: NSFont,
    color: NSColor,
    alpha: CGFloat = 1,
    kern: CGFloat = 0,
    lineSpacing: CGFloat = 0
) {
    drawText(
        text,
        in: CGRect(x: 0, y: y, width: canvasW, height: font.pointSize * 4),
        font: font,
        color: color,
        alpha: alpha,
        alignment: .center,
        kern: kern,
        lineSpacing: lineSpacing
    )
}

func drawRichCentered(_ string: NSAttributedString, y: CGFloat, height: CGFloat = 200) {
    let size = string.boundingRect(with: CGSize(width: canvasW - 200, height: height), options: [.usesLineFragmentOrigin, .usesFontLeading])
    let rect = CGRect(x: (canvasW - size.width) / 2, y: y, width: size.width + 4, height: height)
    string.draw(with: rect, options: [.usesLineFragmentOrigin, .usesFontLeading])
}

func drawGlow(_ cg: CGContext, center: CGPoint, radius: CGFloat, color: CGColor, alpha: CGFloat) {
    guard let gradient = CGGradient(
        colorsSpace: CGColorSpaceCreateDeviceRGB(),
        colors: [color.copy(alpha: alpha)!, color.copy(alpha: 0)!] as CFArray,
        locations: [0, 1]
    ) else { return }
    cg.drawRadialGradient(
        gradient,
        startCenter: center,
        startRadius: 0,
        endCenter: center,
        endRadius: radius,
        options: []
    )
}

func drawPill(
    _ cg: CGContext,
    text: String,
    center: CGPoint,
    font: NSFont,
    textColor: NSColor,
    fill: CGColor,
    stroke: CGColor? = nil,
    height: CGFloat = 40,
    horizontalPadding: CGFloat = 22,
    alpha: CGFloat = 1,
    kern: CGFloat = 1.6
) {
    guard alpha > 0.001 else { return }
    let size = textSize(text, font: font, kern: kern)
    let width = size.width + horizontalPadding * 2
    let rect = CGRect(x: center.x - width / 2, y: center.y - height / 2, width: width, height: height)
    fillRounded(cg, rect, radius: height / 2, color: fill.copy(alpha: fill.alpha * alpha) ?? fill)
    if let stroke {
        strokeRounded(cg, rect, radius: height / 2, color: stroke.copy(alpha: stroke.alpha * alpha) ?? stroke, width: 1.2)
    }
    let lineHeight = font.ascender - font.descender + font.leading
    drawText(
        text,
        in: CGRect(x: rect.minX, y: rect.midY - lineHeight / 2, width: rect.width, height: lineHeight + 4),
        font: font,
        color: textColor,
        alpha: alpha,
        alignment: .center,
        kern: kern
    )
}

func drawChipRow(_ cg: CGContext, chips: [String], centerY: CGFloat, font: NSFont, alpha: CGFloat, kern: CGFloat = 1.4, gap: CGFloat = 16) {
    guard alpha > 0.001 else { return }
    let widths = chips.map { textSize($0, font: font, kern: kern).width + 38 }
    let total = widths.reduce(0, +) + gap * CGFloat(max(0, chips.count - 1))
    var x = (canvasW - total) / 2
    for (index, chip) in chips.enumerated() {
        let width = widths[index]
        drawPill(
            cg,
            text: chip,
            center: CGPoint(x: x + width / 2, y: centerY),
            font: font,
            textColor: cMuted,
            fill: rgb(1, 1, 1, 0.055),
            stroke: rgb(1, 1, 1, 0.12),
            height: 36,
            horizontalPadding: 19,
            alpha: alpha,
            kern: kern
        )
        x += width + gap
    }
}

// MARK: - Background and cursor glyph

func drawBackground(_ cg: CGContext, _ t: Double) {
    let space = CGColorSpaceCreateDeviceRGB()
    let colors = [
        rgb(0.025, 0.043, 0.082),
        rgb(0.040, 0.078, 0.140),
        rgb(0.028, 0.052, 0.098),
    ] as CFArray
    if let gradient = CGGradient(colorsSpace: space, colors: colors, locations: [0, 0.55, 1]) {
        cg.drawLinearGradient(
            gradient,
            start: CGPoint(x: 0, y: 0),
            end: CGPoint(x: canvasW, y: canvasH),
            options: []
        )
    }
    let drift = sin(t * 0.35) * 60
    drawGlow(
        cg,
        center: CGPoint(x: 1480 + drift, y: 250 + sin(t * 0.25) * 30),
        radius: 760,
        color: rgb(0.06, 0.40, 0.95),
        alpha: 0.20
    )
    drawGlow(
        cg,
        center: CGPoint(x: 340 - drift * 0.6, y: 880),
        radius: 720,
        color: rgb(0.10, 0.55, 0.78),
        alpha: 0.10
    )

    // Subtle dot grid.
    cg.setFillColor(rgb(0.42, 0.58, 0.86, 0.13))
    var y: CGFloat = 24
    while y < canvasH {
        var x: CGFloat = 24
        while x < canvasW {
            cg.fillEllipse(in: CGRect(x: x - 1.2, y: y - 1.2, width: 2.4, height: 2.4))
            x += 48
        }
        y += 48
    }

    // Gentle bottom fade so captions sit on a darker base.
    if let fade = CGGradient(
        colorsSpace: space,
        colors: [rgb(0.015, 0.025, 0.05, 0), rgb(0.015, 0.025, 0.05, 0.55)] as CFArray,
        locations: [0, 1]
    ) {
        cg.drawLinearGradient(
            fade,
            start: CGPoint(x: 0, y: canvasH - 260),
            end: CGPoint(x: 0, y: canvasH),
            options: []
        )
    }
}

func cursorPath(at point: CGPoint, scale: CGFloat = 1) -> CGPath {
    let path = CGMutablePath()
    path.move(to: point)
    path.addLine(to: CGPoint(x: point.x, y: point.y + 22 * scale))
    path.addLine(to: CGPoint(x: point.x + 5.6 * scale, y: point.y + 17.2 * scale))
    path.addLine(to: CGPoint(x: point.x + 9.6 * scale, y: point.y + 26.2 * scale))
    path.addLine(to: CGPoint(x: point.x + 13.2 * scale, y: point.y + 24.6 * scale))
    path.addLine(to: CGPoint(x: point.x + 9.4 * scale, y: point.y + 15.8 * scale))
    path.addLine(to: CGPoint(x: point.x + 15.5 * scale, y: point.y + 15.4 * scale))
    path.closeSubpath()
    return path
}

func drawCursor(
    _ cg: CGContext,
    at point: CGPoint,
    scale: CGFloat = 1,
    fill: CGColor = rgb(0.04, 0.05, 0.09),
    stroke: CGColor = rgb(1, 1, 1),
    lineWidth: CGFloat = 1.8
) {
    let path = cursorPath(at: point, scale: scale)
    cg.saveGState()
    cg.setShadow(offset: CGSize(width: 0, height: 2 * scale), blur: 4 * scale, color: rgb(0, 0, 0, 0.35))
    cg.addPath(path)
    cg.setFillColor(fill)
    cg.fillPath()
    cg.restoreGState()
    cg.addPath(path)
    cg.setFillColor(fill)
    cg.fillPath()
    cg.addPath(path)
    cg.setStrokeColor(stroke)
    cg.setLineWidth(lineWidth)
    cg.setLineJoin(.round)
    cg.strokePath()
}

func drawLogoIcon(_ cg: CGContext, rect: CGRect, alpha: CGFloat = 1, pulse: CGFloat = 0) {
    guard alpha > 0.001 else { return }
    cg.saveGState()
    cg.setAlpha(alpha)
    cg.setShadow(offset: CGSize(width: 0, height: 18), blur: 45, color: rgb(0.02, 0.35, 0.9, 0.35))

    let radius = rect.width * 0.24
    let path = roundedPath(rect, radius)
    cg.saveGState()
    cg.addPath(path)
    cg.clip()
    if let gradient = CGGradient(
        colorsSpace: CGColorSpaceCreateDeviceRGB(),
        colors: [rgb(0.04, 0.52, 1.0), rgb(0.30, 0.78, 1.0)] as CFArray,
        locations: [0, 1]
    ) {
        cg.drawLinearGradient(
            gradient,
            start: CGPoint(x: rect.minX, y: rect.minY),
            end: CGPoint(x: rect.maxX, y: rect.maxY),
            options: []
        )
    }
    // Soft highlight in the top-left corner.
    drawGlow(cg, center: CGPoint(x: rect.minX + rect.width * 0.25, y: rect.minY + rect.height * 0.2), radius: rect.width * 0.7, color: rgb(1, 1, 1), alpha: 0.12)
    cg.restoreGState()

    // Fan of aim arcs behind the cursor.
    let origin = CGPoint(x: rect.minX + rect.width * 0.38, y: rect.minY + rect.height * 0.68)
    let targets = [
        CGPoint(x: rect.minX + rect.width * 0.84, y: rect.minY + rect.height * 0.20),
        CGPoint(x: rect.minX + rect.width * 0.88, y: rect.minY + rect.height * 0.43),
        CGPoint(x: rect.minX + rect.width * 0.72, y: rect.minY + rect.height * 0.13),
    ]
    for (index, target) in targets.enumerated() {
        let curve = OverlayGeometry.curve(from: origin, to: target, rank: index, primary: index == 0)
        cg.saveGState()
        cg.setShadow(offset: .zero, blur: 4, color: rgb(0, 0.15, 0.4, 0.4))
        let p = CGMutablePath()
        p.move(to: curve.start)
        p.addCurve(to: curve.end, control1: curve.control1, control2: curve.control2)
        cg.addPath(p)
        cg.setStrokeColor(rgb(1, 1, 1, index == 0 ? 0.95 : 0.45))
        cg.setLineWidth(index == 0 ? rect.width * 0.028 : rect.width * 0.017)
        cg.setLineCap(.round)
        cg.strokePath()
        cg.restoreGState()
        cg.setFillColor(rgb(1, 1, 1, index == 0 ? 0.95 : 0.5))
        let dot = index == 0 ? rect.width * 0.035 : rect.width * 0.022
        cg.fillEllipse(in: CGRect(x: target.x - dot, y: target.y - dot, width: dot * 2, height: dot * 2))
    }

    // Cursor.
    cg.setShadow(offset: CGSize(width: 0, height: 4), blur: 10, color: rgb(0, 0.08, 0.25, 0.45))
    let cursor = cursorPath(at: CGPoint(x: rect.minX + rect.width * 0.35, y: rect.minY + rect.height * 0.30), scale: rect.width / 58)
    cg.addPath(cursor)
    cg.setFillColor(rgb(1, 1, 1))
    cg.fillPath()
    cg.setShadow(offset: .zero, blur: 0, color: nil)
    cg.addPath(cursor)
    cg.setStrokeColor(rgb(0.03, 0.15, 0.34, 0.9))
    cg.setLineWidth(rect.width * 0.018)
    cg.setLineJoin(.round)
    cg.strokePath()

    cg.addPath(roundedPath(rect, radius))
    cg.setStrokeColor(rgb(1, 1, 1, 0.20))
    cg.setLineWidth(1.5)
    cg.strokePath()

    if pulse > 0.001 {
        let expanded = rect.insetBy(dx: -10 * pulse, dy: -10 * pulse)
        strokeRounded(cg, expanded, radius: radius + 10 * pulse, color: rgb(0.30, 0.72, 1.0, 0.22 * (1 - pulse)), width: 2)
    }
    cg.restoreGState()
}

// MARK: - Mock GitHub page

let mockTargets: [Target] = [
    Target(rect: CGRect(x: 150, y: 118, width: 96, height: 34), role: "AXLink", title: "Issues"),
    Target(rect: CGRect(x: 260, y: 118, width: 138, height: 34), role: "AXLink", title: "Pull requests"),
    Target(rect: CGRect(x: 1080, y: 118, width: 128, height: 34), role: "AXButton", title: "Notifications"),
    Target(rect: CGRect(x: 1220, y: 118, width: 150, height: 34), role: "AXButton", title: "Star"),
    Target(rect: CGRect(x: 430, y: 191, width: 310, height: 38), role: "AXTextField", title: "Go to file"),
    Target(rect: CGRect(x: 752, y: 189, width: 112, height: 42), role: "AXButton", title: "Code"),
    Target(rect: CGRect(x: 1010, y: 196, width: 112, height: 34), role: "AXLink", title: "Readme"),
    Target(rect: CGRect(x: 1010, y: 242, width: 220, height: 34), role: "AXLink", title: "MIT license"),
    Target(rect: CGRect(x: 60, y: 300, width: 560, height: 46), role: "AXLink", title: "Sources/SnapCore"),
    Target(rect: CGRect(x: 60, y: 352, width: 560, height: 46), role: "AXLink", title: "Sources/SnapCursor"),
    Target(rect: CGRect(x: 60, y: 404, width: 560, height: 46), role: "AXLink", title: "Sources/SnapCursorMCP"),
    Target(rect: CGRect(x: 60, y: 456, width: 560, height: 46), role: "AXLink", title: "Tests"),
    Target(rect: CGRect(x: 60, y: 508, width: 560, height: 46), role: "AXLink", title: "scripts/build_app.sh"),
    Target(rect: CGRect(x: 60, y: 560, width: 560, height: 46), role: "AXLink", title: "previews"),
]

let fileDescriptions: [String: (String, String)] = [
    "Sources/SnapCore": ("Scoring, steering, brain", "Swift"),
    "Sources/SnapCursor": ("Menu bar app, AX scanner", "macOS"),
    "Sources/SnapCursorMCP": ("Stdio control server", "MCP"),
    "Tests": ("42 unit tests", "XCTest"),
    "scripts/build_app.sh": ("Build app bundle", "Shell"),
    "previews": ("Trailer and GIFs", "Media"),
]

func verticallyCentered(
    _ cg: CGContext,
    _ text: String,
    in rect: CGRect,
    font: NSFont,
    color: NSColor,
    alignment: NSTextAlignment = .center,
    inset: CGFloat = 0,
    alpha: CGFloat = 1
) {
    let lineHeight = font.ascender - font.descender + font.leading
    drawText(
        text,
        in: CGRect(x: rect.minX + inset, y: rect.midY - lineHeight / 2, width: rect.width - inset * 2, height: lineHeight + 4),
        font: font,
        color: color,
        alpha: alpha,
        alignment: alignment
    )
}

func drawMockPage(_ cg: CGContext, targets: [Target]) {
    let ink = NSColor(srgbRed: 0.14, green: 0.16, blue: 0.19, alpha: 1)
    let muted = NSColor(srgbRed: 0.40, green: 0.44, blue: 0.48, alpha: 1)
    let link = NSColor(srgbRed: 0.06, green: 0.38, blue: 0.78, alpha: 1)
    let border = rgb(0.82, 0.85, 0.88)

    cg.setFillColor(rgb(0.965, 0.972, 0.98))
    cg.fill(CGRect(x: 0, y: 0, width: 1440, height: 900))

    // Top bar.
    cg.setFillColor(rgb(1, 1, 1))
    cg.fill(CGRect(x: 0, y: 0, width: 1440, height: 74))
    cg.setFillColor(border)
    cg.fill(CGRect(x: 0, y: 74, width: 1440, height: 1))
    drawText("nsawill1405 / SnapCursor", in: CGRect(x: 40, y: 21, width: 420, height: 32), font: .systemFont(ofSize: 21, weight: .semibold), color: ink)
    fillRounded(cg, CGRect(x: 300, y: 24, width: 64, height: 25), radius: 12.5, color: rgb(1, 1, 1))
    strokeRounded(cg, CGRect(x: 300, y: 24, width: 64, height: 25), radius: 12.5, color: border, width: 1)
    verticallyCentered(cg, "Public", in: CGRect(x: 300, y: 24, width: 64, height: 25), font: .systemFont(ofSize: 12, weight: .medium), color: muted)

    // README card.
    let card = CGRect(x: 40, y: 270, width: 660, height: 380)
    fillRounded(cg, card, radius: 8, color: rgb(1, 1, 1))
    strokeRounded(cg, card, radius: 8, color: border, width: 1)
    drawText("SnapCursor", in: CGRect(x: 64, y: 282, width: 110, height: 24), font: .systemFont(ofSize: 15, weight: .semibold), color: ink)
    drawText("README", in: CGRect(x: 160, y: 284, width: 70, height: 22), font: .systemFont(ofSize: 14), color: muted)
    drawText("main", in: CGRect(x: 500, y: 285, width: 50, height: 22), font: .systemFont(ofSize: 12, weight: .medium), color: muted)
    drawText("·  42 tests", in: CGRect(x: 548, y: 285, width: 110, height: 22), font: .systemFont(ofSize: 12), color: muted)

    drawText("About", in: CGRect(x: 1010, y: 121, width: 120, height: 26), font: .systemFont(ofSize: 17, weight: .semibold), color: ink)
    drawText("Aim assist for your Mac cursor.", in: CGRect(x: 1010, y: 148, width: 300, height: 24), font: .systemFont(ofSize: 13), color: muted)

    for target in targets {
        let r = target.rect
        switch target.title {
        case "Issues", "Pull requests", "Notifications", "Star":
            fillRounded(cg, r, radius: 7, color: rgb(0.93, 0.945, 0.96))
            let label = target.title == "Star" ? "★  Star" : target.title
            verticallyCentered(cg, label, in: r, font: .systemFont(ofSize: 14, weight: .medium), color: ink)
        case "Go to file":
            fillRounded(cg, r, radius: 7, color: rgb(1, 1, 1))
            strokeRounded(cg, r, radius: 7, color: border, width: 1)
            let iconCenter = CGPoint(x: r.minX + 20, y: r.midY - 1)
            cg.setStrokeColor(rgb(0.40, 0.44, 0.48))
            cg.setLineWidth(1.5)
            cg.strokeEllipse(in: CGRect(x: iconCenter.x - 4.5, y: iconCenter.y - 4.5, width: 9, height: 9))
            cg.move(to: CGPoint(x: iconCenter.x + 3.2, y: iconCenter.y + 3.2))
            cg.addLine(to: CGPoint(x: iconCenter.x + 7, y: iconCenter.y + 7))
            cg.strokePath()
            verticallyCentered(cg, target.title, in: r, font: .systemFont(ofSize: 14), color: muted, alignment: .left, inset: 36)
        case "Code":
            fillRounded(cg, r, radius: 7, color: rgb(0.12, 0.53, 0.24))
            verticallyCentered(cg, "‹›  Code", in: r, font: .systemFont(ofSize: 15, weight: .semibold), color: NSColor.white)
        case "Readme", "MIT license":
            fillRounded(cg, r, radius: 8, color: rgb(0.965, 0.972, 0.98))
            strokeRounded(cg, r, radius: 8, color: border, width: 1)
            verticallyCentered(cg, target.title, in: r, font: .systemFont(ofSize: 13.5), color: ink)
        default:
            let midY = r.midY
            fillRounded(cg, CGRect(x: r.minX + 16, y: midY - 9, width: 18, height: 18), radius: 4, color: rgb(0.33, 0.68, 1.0, 0.78))
            drawText(target.title, in: CGRect(x: r.minX + 44, y: midY - 11, width: 240, height: 24), font: .systemFont(ofSize: 15), color: link)
            let description = fileDescriptions[target.title]?.0 ?? ""
            drawText(description, in: CGRect(x: r.minX + 290, y: midY - 10, width: 180, height: 22), font: .systemFont(ofSize: 13.5), color: muted)
            let tag = fileDescriptions[target.title]?.1 ?? ""
            drawText(tag, in: CGRect(x: r.minX + 476, y: midY - 9, width: 72, height: 22), font: .systemFont(ofSize: 12), color: muted, alignment: .right)
            cg.setFillColor(rgb(0.90, 0.92, 0.94))
            cg.fill(CGRect(x: r.minX, y: r.maxY - 1, width: r.width, height: 1))
        }
    }
}

func drawOverlay(_ cg: CGContext, scene: OverlayScene) {
    guard !scene.isEmpty else { return }
    let opacity = CGFloat(scene.opacity)
    cg.saveGState()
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
        let box = roundedPath(rect, radius)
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

// MARK: - Demo simulation

struct DemoFrame {
    let cursor: CGPoint
    let scene: OverlayScene
}

struct DemoData {
    let frames: [DemoFrame]
    let start: CGPoint
    let rawEndpoint: CGPoint
    let guidedEndpoint: CGPoint
    let starCenter: CGPoint
    let rawDistance: CGFloat
    let guidedDistance: CGFloat
    let exitOffset: CGPoint
    let exitExpected: CGPoint
}

func buildDemo() -> DemoData {
    let hz = 120.0
    let substepsPerFrame = 4
    let simDt = 1.0 / hz
    let demoDuration = scene3End - scene3Start
    let demoFrames = Int(round(demoDuration * fps))
    let star = mockTargets.first { $0.title == "Star" }!
    let starCenter = star.center
    let start = CGPoint(x: starCenter.x, y: starCenter.y + 318)
    let handTravel = 250.0
    let offsetDegrees = 8.0
    let offset = offsetDegrees * .pi / 180.0
    let ux = sin(offset)
    let uy = -cos(offset)

    var brain = CursorBrain(config: .balanced)
    var time = 100.0
    brain.reset(time: time, position: start)
    let flickStartStep = Int(round(0.9 * fps)) * substepsPerFrame
    let flickSteps = Int(round(0.36 * hz))
    let leaveStartStep = Int(round(4.4 * fps)) * substepsPerFrame
    let leaveSteps = Int(round(0.30 * hz))
    let leaveDistance = 60.0

    var frames: [DemoFrame] = []
    var rawEndpoint = CGPoint(x: start.x + handTravel * ux, y: start.y + handTravel * uy)
    var guidedEndpoint = start
    var exitOffset = CGPoint.zero
    var previousProgress = 0.0

    for frameIndex in 0..<demoFrames {
        for sub in 0..<substepsPerFrame {
            let stepIndex = frameIndex * substepsPerFrame + sub
            time += simDt
            if stepIndex >= flickStartStep && stepIndex < flickStartStep + flickSteps {
                let k = stepIndex - flickStartStep
                let u = Double(k + 1) / Double(flickSteps)
                let progress = smoothstep(u)
                let handStep = handTravel * (progress - previousProgress)
                previousProgress = progress
                let out = brain.handleMove(
                    time: time,
                    handDelta: CGVector(dx: ux * handStep, dy: uy * handStep),
                    bypass: false,
                    targets: mockTargets
                )
                if k == flickSteps - 1 {
                    guidedEndpoint = out.position
                }
            } else if stepIndex >= leaveStartStep && stepIndex < leaveStartStep + leaveSteps {
                let k = stepIndex - leaveStartStep
                let out = brain.handleMove(
                    time: time,
                    handDelta: CGVector(dx: 0, dy: leaveDistance / Double(leaveSteps)),
                    bypass: false,
                    targets: mockTargets
                )
                if k == leaveSteps - 1 {
                    exitOffset = CGPoint(x: out.position.x - guidedEndpoint.x, y: out.position.y - guidedEndpoint.y)
                }
            } else {
                brain.tick(time)
            }
        }
        frames.append(DemoFrame(cursor: brain.cursor, scene: brain.scene(at: time)))
    }
    rawEndpoint = CGPoint(x: start.x + handTravel * ux, y: start.y + handTravel * uy)
    return DemoData(
        frames: frames,
        start: start,
        rawEndpoint: rawEndpoint,
        guidedEndpoint: guidedEndpoint,
        starCenter: starCenter,
        rawDistance: hypot(rawEndpoint.x - starCenter.x, rawEndpoint.y - starCenter.y),
        guidedDistance: hypot(guidedEndpoint.x - starCenter.x, guidedEndpoint.y - starCenter.y),
        exitOffset: exitOffset,
        exitExpected: CGPoint(x: 0, y: leaveDistance)
    )
}

// MARK: - Scene 1: hook

func drawScene1(_ cg: CGContext, _ t: Double, _ out: CGFloat) {
    let pillAlpha = appear(t, 0.18, 0.45) * out
    drawPill(
        cg,
        text: "MACOS  ·  OPEN SOURCE  ·  AIM ASSIST",
        center: CGPoint(x: 960, y: 268 - (1 - appear(t, 0.18, 0.45)) * 12),
        font: .monospacedSystemFont(ofSize: 18, weight: .semibold),
        textColor: cMuted,
        fill: rgb(1, 1, 1, 0.055),
        stroke: rgb(1, 1, 1, 0.13),
        height: 42,
        horizontalPadding: 26,
        alpha: pillAlpha,
        kern: 2
    )

    let a1 = phaseAlpha(t, 0.35, 1.85, fade: 0.28) * out
    if a1 > 0.001 {
        let rise = CGFloat(1 - easeOut((t - 0.35) / 0.45)) * 22
        drawCentered(
            "Your cursor misses.",
            y: 395 + rise,
            font: .systemFont(ofSize: 108, weight: .bold),
            color: cInk,
            alpha: a1,
            kern: -2
        )
        drawCentered(
            "By a few pixels. Every flick.",
            y: 553,
            font: .systemFont(ofSize: 34, weight: .regular),
            color: cMuted,
            alpha: a1
        )
    }

    let a2 = phaseAlpha(t, 1.88, 3.45, fade: 0.25) * out
    if a2 > 0.001 {
        let base = NSMutableParagraphStyle()
        base.alignment = .center
        let first = NSAttributedString(
            string: "What if it knew\n",
            attributes: [
                .font: NSFont.systemFont(ofSize: 100, weight: .bold),
                .foregroundColor: cInk.withAlphaComponent(a2),
                .paragraphStyle: base,
                .kern: -2,
            ]
        )
        let second = NSAttributedString(
            string: "where you were going?",
            attributes: [
                .font: NSFont.systemFont(ofSize: 100, weight: .bold),
                .foregroundColor: cBlue.withAlphaComponent(a2),
                .paragraphStyle: base,
                .kern: -2,
            ]
        )
        let combined = NSMutableAttributedString(attributedString: first)
        combined.append(second)
        let rise = CGFloat(1 - easeOut((t - 1.88) / 0.45)) * 26
        drawRichCentered(combined, y: 352 + rise, height: 300)
    }
}

// MARK: - Scene 2: brand reveal

func drawScene2(_ cg: CGContext, _ t: Double, _ out: CGFloat) {
    let lt = t - scene2Start
    let logoIn = appear(lt, 0.02, 0.5) * out
    let pop = 0.88 + 0.12 * easeOut((lt - 0.02) / 0.55)
    let tile = CGRect(x: 960 - 70, y: 232, width: 140, height: 140)
    cg.saveGState()
    cg.translateBy(x: tile.midX, y: tile.midY)
    cg.scaleBy(x: pop, y: pop)
    cg.translateBy(x: -tile.midX, y: -tile.midY)
    drawLogoIcon(cg, rect: tile, alpha: logoIn)
    cg.restoreGState()

    let titleIn = appear(lt, 0.18, 0.45) * out
    let rise = CGFloat(1 - easeOut((lt - 0.18) / 0.5)) * 20
    drawCentered(
        "SnapCursor",
        y: 420 + rise,
        font: .systemFont(ofSize: 128, weight: .bold),
        color: cInk,
        alpha: titleIn,
        kern: -3
    )
    drawCentered(
        "Aim assist for your Mac cursor.",
        y: 592,
        font: .systemFont(ofSize: 36, weight: .medium),
        color: cMuted,
        alpha: appear(lt, 0.34, 0.45) * out,
        kern: -0.3
    )
    let chips = appear(lt, 0.5, 0.4) * out
    drawChipRow(cg, chips: ["SMOOTH STEERING", "NO SNAPPING", "LOCAL ONLY"], centerY: 704, font: .monospacedSystemFont(ofSize: 16, weight: .semibold), alpha: chips)
}

// MARK: - Scene 3: live steering demo

func drawScene3(_ cg: CGContext, _ t: Double, _ out: CGFloat, demo: DemoData) {
    let lt = t - scene3Start
    let enter = appear(lt, 0.0, 0.35)
    let frameIndex = min(demo.frames.count - 1, max(0, Int(lt * fps)))
    let demoFrame = demo.frames[frameIndex]

    // Header.
    let headerAlpha = enter * out
    let brandFont = NSFont.systemFont(ofSize: 27, weight: .bold)
    drawText("SnapCursor", in: CGRect(x: 64, y: 31, width: 240, height: 40), font: brandFont, color: cInk, alpha: headerAlpha, kern: -0.4)
    let brandWidth = textSize("SnapCursor", font: brandFont, kern: -0.4).width
    let pillFont = NSFont.monospacedSystemFont(ofSize: 13, weight: .semibold)
    let pillWidth = textSize("LIVE DEMO", font: pillFont, kern: 1.4).width + 28
    drawPill(cg, text: "LIVE DEMO", center: CGPoint(x: 64 + brandWidth + 18 + pillWidth / 2, y: 54), font: pillFont, textColor: cCyan, fill: rgb(0.26, 0.64, 1.0, 0.12), stroke: rgb(0.26, 0.64, 1.0, 0.28), height: 28, horizontalPadding: 14, alpha: headerAlpha, kern: 1.4)

    let captions: [(Double, Double, String)] = [
        (0.15, 1.28, "Aim a few degrees off."),
        (1.28, 4.4, "It lands inside the button."),
        (4.4, 9.0, "Leave anytime. Movement stays 1:1."),
    ]
    for (start, end, caption) in captions {
        let a = phaseAlpha(lt, start, end, fade: 0.18) * out
        drawText(
            caption,
            in: CGRect(x: 420, y: 30, width: 1436, height: 46),
            font: .systemFont(ofSize: 31, weight: .semibold),
            color: cInk,
            alpha: a,
            alignment: .right,
            kern: -0.3
        )
    }

    // Window geometry.
    let windowRect = CGRect(x: 250, y: 100, width: 1420, height: 34 + 887.5)
    let titleRect = CGRect(x: windowRect.minX, y: windowRect.minY, width: windowRect.width, height: 34)
    let contentRect = CGRect(x: windowRect.minX, y: titleRect.maxY, width: windowRect.width, height: 887.5)
    let contentScale = contentRect.width / 1440
    let slide = CGFloat(1 - enter) * 26

    cg.saveGState()
    cg.setAlpha(enter * out)
    cg.translateBy(x: 0, y: slide)

    // Shadow base, then clipped window.
    cg.saveGState()
    cg.setShadow(offset: CGSize(width: 0, height: 26), blur: 70, color: rgb(0, 0, 0, 0.55))
    fillRounded(cg, windowRect, radius: 14, color: rgb(0.065, 0.09, 0.14))
    cg.restoreGState()

    cg.saveGState()
    cg.addPath(roundedPath(windowRect, 14))
    cg.clip()

    // Title bar.
    cg.setFillColor(rgb(0.085, 0.115, 0.17))
    cg.fill(titleRect)
    let dotY = titleRect.midY
    cg.setFillColor(rgb(1.0, 0.37, 0.34))
    cg.fillEllipse(in: CGRect(x: titleRect.minX + 20, y: dotY - 6, width: 12, height: 12))
    cg.setFillColor(rgb(1.0, 0.74, 0.18))
    cg.fillEllipse(in: CGRect(x: titleRect.minX + 40, y: dotY - 6, width: 12, height: 12))
    cg.setFillColor(rgb(0.16, 0.78, 0.25))
    cg.fillEllipse(in: CGRect(x: titleRect.minX + 60, y: dotY - 6, width: 12, height: 12))
    let addressFont = NSFont.systemFont(ofSize: 14, weight: .medium)
    let address = "github.com/nsawill1405/snapcursor"
    let addressSize = textSize(address, font: addressFont)
    let addressRect = CGRect(x: titleRect.midX - 190, y: titleRect.minY + 6, width: 380, height: 22)
    fillRounded(cg, addressRect, radius: 7, color: rgb(1, 1, 1, 0.055))
    verticallyCentered(cg, address, in: addressRect, font: addressFont, color: cMuted)
    _ = addressSize

    // Page and real overlay in page coordinates.
    cg.saveGState()
    cg.clip(to: contentRect)
    cg.translateBy(x: contentRect.minX, y: contentRect.minY)
    cg.scaleBy(x: contentScale, y: contentScale)
    drawMockPage(cg, targets: mockTargets)
    drawOverlay(cg, scene: demoFrame.scene)
    drawCursor(cg, at: demoFrame.cursor, scale: 1.05)
    cg.restoreGState()
    cg.restoreGState()

    // Window border and a soft top highlight.
    strokeRounded(cg, windowRect, radius: 14, color: rgb(1, 1, 1, 0.14), width: 1.2)
    cg.restoreGState()

    // Stats strip.
    let stats: [(Double, Double, String)] = [
        (0.15, 1.28, "250pt flick · aimed 8° off target"),
        (1.28, 4.4, String(format: "Raw path: %.0fpt from centre, outside · Guided: %.0fpt from centre, inside", demo.rawDistance, demo.guidedDistance)),
        (4.4, 9.0, String(format: "Exit: %.0fpt hand travel → %.0fpt cursor travel", demo.exitExpected.y, demo.exitOffset.y)),
    ]
    for (start, end, stat) in stats {
        let a = phaseAlpha(lt, start, end, fade: 0.18) * out
        drawText(
            stat,
            in: CGRect(x: 0, y: 1038, width: canvasW, height: 28),
            font: .monospacedSystemFont(ofSize: 17, weight: .medium),
            color: cMuted,
            alpha: a,
            alignment: .center
        )
    }
}

// MARK: - Scene 4: target breadth

func drawArc(_ cg: CGContext, from: CGPoint, to: CGPoint, alpha: CGFloat, width: CGFloat = 2.6) {
    guard alpha > 0.001 else { return }
    let curve = OverlayGeometry.curve(from: from, to: to, rank: 0, primary: true)
    let path = CGMutablePath()
    path.move(to: curve.start)
    path.addCurve(to: curve.end, control1: curve.control1, control2: curve.control2)
    cg.saveGState()
    cg.setShadow(offset: .zero, blur: 4, color: rgb(0, 0, 0, 0.35))
    cg.addPath(path)
    cg.setStrokeColor(rgb(0.26, 0.64, 1.0, alpha))
    cg.setLineWidth(width)
    cg.setLineCap(.round)
    cg.strokePath()
    cg.restoreGState()
}

func drawHighlight(_ cg: CGContext, _ rect: CGRect, radius: CGFloat, alpha: CGFloat) {
    guard alpha > 0.001 else { return }
    fillRounded(cg, rect, radius: radius, color: rgb(0.26, 0.64, 1.0, 0.16 * alpha))
    strokeRounded(cg, rect, radius: radius, color: rgb(0.26, 0.64, 1.0, 0.95 * alpha), width: 2.4)
}

func drawBreadthCard(_ cg: CGContext, index: Int, rect: CGRect, lt: Double, out: CGFloat) {
    let delay = 0.28 + Double(index) * 0.16
    let enter = appear(lt, delay, 0.5)
    let alpha = enter * out
    guard alpha > 0.001 else { return }
    let slide = CGFloat(1 - easeOut((lt - delay) / 0.55)) * 28
    let card = rect.offsetBy(dx: 0, dy: slide)

    cg.saveGState()
    cg.setAlpha(alpha)
    fillRounded(cg, card, radius: 22, color: rgb(0.065, 0.105, 0.18, 0.90))
    strokeRounded(cg, card, radius: 22, color: rgb(1, 1, 1, 0.12), width: 1.2)
    // Top accent line.
    let accent = CGRect(x: card.minX + 34, y: card.minY, width: 92, height: 3)
    fillRounded(cg, accent, radius: 1.5, color: rgb(0.26, 0.64, 1.0))

    let labels = ["TOP MENUS", "DOCK ICONS", "PARAGRAPHS"]
    let titles = ["Menu bar items", "Dock icons", "Paragraphs & headings"]
    let descriptions = ["Full-strength targets", "Full-strength targets", "Soft targets · 55% strength"]
    drawText(labels[index], in: CGRect(x: card.minX + 34, y: card.minY + 28, width: 300, height: 24), font: .monospacedSystemFont(ofSize: 15, weight: .semibold), color: cBlue, kern: 2)
    drawText(titles[index], in: CGRect(x: card.minX + 34, y: card.maxY - 98, width: card.width - 68, height: 38), font: .systemFont(ofSize: 28, weight: .semibold), color: cInk, kern: -0.4)
    drawText(descriptions[index], in: CGRect(x: card.minX + 34, y: card.maxY - 54, width: card.width - 68, height: 28), font: .systemFont(ofSize: 20), color: cMuted)

    // Shared cursor animation timing.
    let localT = lt - 0.55 - Double(index) * 0.18
    let progress = easeInOut(localT / 1.25)
    let pulse = 0.87 + 0.13 * CGFloat(sin((lt - 1.8) * 3.2))
    let visual = CGRect(x: card.minX + 30, y: card.minY + 78, width: card.width - 60, height: 232)

    switch index {
    case 0:
        // Menu bar.
        let bar = CGRect(x: visual.minX, y: visual.minY + 28, width: visual.width, height: 48)
        fillRounded(cg, bar, radius: 11, color: rgb(0.045, 0.075, 0.13, 0.95))
        strokeRounded(cg, bar, radius: 11, color: rgb(1, 1, 1, 0.10), width: 1)
        let items = ["Finder", "File", "Edit", "View", "Window", "Help"]
        let itemWidth = visual.width / CGFloat(items.count)
        let targetIndex = 3
        let viewRect = CGRect(x: bar.minX + itemWidth * CGFloat(targetIndex) + 6, y: bar.minY + 7, width: itemWidth - 12, height: 34)
        for (i, item) in items.enumerated() {
            let r = CGRect(x: bar.minX + itemWidth * CGFloat(i), y: bar.minY, width: itemWidth, height: bar.height)
            verticallyCentered(cg, item, in: r, font: .systemFont(ofSize: 17, weight: i == targetIndex ? .semibold : .regular), color: NSColor(srgbRed: 0.86, green: 0.90, blue: 0.97, alpha: 1))
        }
        let cursorStart = CGPoint(x: visual.minX + 150, y: visual.maxY - 20)
        let cursorEnd = CGPoint(x: viewRect.midX + 10, y: viewRect.maxY + 34)
        let cursor = CGPoint(
            x: cursorStart.x + (cursorEnd.x - cursorStart.x) * progress,
            y: cursorStart.y + (cursorEnd.y - cursorStart.y) * progress
        )
        if progress > 0.05 {
            drawHighlight(cg, viewRect, radius: 9, alpha: progress * pulse)
            drawArc(cg, from: cursor, to: CGPoint(x: viewRect.maxX - 8, y: viewRect.maxY - 8), alpha: progress * 0.95)
        }
        drawCursor(cg, at: cursor, scale: 1.2)
    case 1:
        // Dock row.
        let colors: [CGColor] = [
            rgb(0.32, 0.62, 1.0), rgb(0.98, 0.38, 0.42), rgb(0.99, 0.72, 0.22),
            rgb(0.38, 0.82, 0.54), rgb(0.66, 0.48, 0.98), rgb(0.22, 0.76, 0.86), rgb(0.96, 0.55, 0.30),
        ]
        let iconSize: CGFloat = 48
        let gap: CGFloat = 14
        let rowWidth = CGFloat(colors.count) * iconSize + CGFloat(colors.count - 1) * gap
        let rowX = visual.midX - rowWidth / 2
        let iconY = visual.minY + 126
        let shelf = CGRect(x: rowX - 18, y: iconY - 18, width: rowWidth + 36, height: iconSize + 36)
        fillRounded(cg, shelf, radius: 18, color: rgb(0.045, 0.075, 0.13, 0.95))
        strokeRounded(cg, shelf, radius: 18, color: rgb(1, 1, 1, 0.11), width: 1)
        let targetIndex = 3
        for (i, color) in colors.enumerated() {
            let icon = CGRect(x: rowX + CGFloat(i) * (iconSize + gap), y: iconY, width: iconSize, height: iconSize)
            cg.saveGState()
            if i == targetIndex {
                cg.setShadow(offset: CGSize(width: 0, height: 5), blur: 14, color: rgb(0.26, 0.64, 1.0, 0.45))
            }
            fillRounded(cg, icon, radius: 12, color: color)
            cg.restoreGState()
            fillRounded(cg, icon.insetBy(dx: icon.width * 0.25, dy: icon.height * 0.25), radius: 6, color: rgb(1, 1, 1, 0.78))
        }
        let targetRect = CGRect(x: rowX + CGFloat(targetIndex) * (iconSize + gap) - 6, y: iconY - 6, width: iconSize + 12, height: iconSize + 12)
        let cursorStart = CGPoint(x: visual.minX + 92, y: visual.maxY - 22)
        let cursorEnd = CGPoint(x: rowX + CGFloat(targetIndex) * (iconSize + gap) + iconSize + 12, y: iconY - 12)
        let cursor = CGPoint(
            x: cursorStart.x + (cursorEnd.x - cursorStart.x) * progress,
            y: cursorStart.y + (cursorEnd.y - cursorStart.y) * progress
        )
        if progress > 0.05 {
            drawHighlight(cg, targetRect, radius: 15, alpha: progress * pulse)
            drawArc(cg, from: cursor, to: CGPoint(x: targetRect.minX, y: targetRect.minY + 12), alpha: progress * 0.95)
        }
        drawCursor(cg, at: cursor, scale: 1.2)
    default:
        // Paragraph.
        let block = CGRect(x: visual.minX + 10, y: visual.minY + 34, width: visual.width - 20, height: 164)
        let widths: [CGFloat] = [0.92, 0.84, 0.96, 0.62]
        for (i, fraction) in widths.enumerated() {
            let line = CGRect(x: block.minX + 10, y: block.minY + 20 + CGFloat(i) * 32, width: (block.width - 20) * fraction, height: 12)
            fillRounded(cg, line, radius: 6, color: rgb(0.72, 0.80, 0.92, 0.55))
        }
        let cursorStart = CGPoint(x: visual.minX + visual.width - 82, y: visual.maxY - 20)
        let cursorEnd = CGPoint(x: block.midX + 80, y: block.maxY + 34)
        let cursor = CGPoint(
            x: cursorStart.x + (cursorEnd.x - cursorStart.x) * progress,
            y: cursorStart.y + (cursorEnd.y - cursorStart.y) * progress
        )
        if progress > 0.05 {
            drawHighlight(cg, block, radius: 14, alpha: progress * pulse)
            drawArc(cg, from: cursor, to: CGPoint(x: block.maxX - 26, y: block.maxY - 16), alpha: progress * 0.95)
        }
        drawCursor(cg, at: cursor, scale: 1.2)
    }
    cg.restoreGState()
}

func drawScene4(_ cg: CGContext, _ t: Double, _ out: CGFloat) {
    let lt = t - scene4Start
    let headAlpha = appear(lt, 0.02, 0.45) * out
    let headRise = CGFloat(1 - easeOut((lt - 0.02) / 0.5)) * 18
    drawCentered(
        "More than buttons.",
        y: 92 + headRise,
        font: .systemFont(ofSize: 70, weight: .bold),
        color: cInk,
        alpha: headAlpha,
        kern: -1.6
    )
    drawCentered(
        "Top menus. Dock icons. Paragraphs. All targets.",
        y: 186,
        font: .systemFont(ofSize: 27, weight: .regular),
        color: cMuted,
        alpha: appear(lt, 0.14, 0.45) * out
    )
    let cardWidth: CGFloat = 540
    let gap: CGFloat = 45
    let startX: CGFloat = (canvasW - (cardWidth * 3 + gap * 2)) / 2
    for index in 0..<3 {
        let rect = CGRect(x: startX + CGFloat(index) * (cardWidth + gap), y: 300, width: cardWidth, height: 436)
        drawBreadthCard(cg, index: index, rect: rect, lt: lt, out: out)
    }
    let footAlpha = appear(lt, 1.1, 0.5) * out
    drawCentered(
        "Full strength on controls. 55% on text. Nothing in between.",
        y: 820,
        font: .systemFont(ofSize: 24, weight: .medium),
        color: cMuted,
        alpha: footAlpha
    )
}

// MARK: - Scene 5: local, smooth, controllable

func drawFeatureCard(_ cg: CGContext, index: Int, rect: CGRect, lt: Double, out: CGFloat) {
    let delay = 0.25 + Double(index) * 0.16
    let enter = appear(lt, delay, 0.48)
    let alpha = enter * out
    guard alpha > 0.001 else { return }
    let slide = CGFloat(1 - easeOut((lt - delay) / 0.5)) * 26
    let card = rect.offsetBy(dx: 0, dy: slide)
    cg.saveGState()
    cg.setAlpha(alpha)
    fillRounded(cg, card, radius: 22, color: rgb(0.065, 0.105, 0.18, 0.90))
    strokeRounded(cg, card, radius: 22, color: rgb(1, 1, 1, 0.12), width: 1.2)

    let labels = ["01  LOCAL", "02  SMOOTH", "03  CONTROL"]
    let titles = ["Accessibility, not pixels", "Never snappy", "Keys and agents"]
    let descriptions = [
        "Reads buttons, links, text, menus and Dock icons straight from the system.",
        "Steering scales with hand speed and is capped per gesture. Leave any target at 1:1.",
        "⌥ toggles free aim. ⌥L toggles hints. An MCP server lets agents run the app.",
    ]
    let accentY = card.minY + 48
    let pillWidth: CGFloat = 146
    let pillRect = CGRect(x: card.minX + 34, y: accentY - 17, width: pillWidth, height: 34)
    fillRounded(cg, pillRect, radius: 17, color: rgb(0.26, 0.64, 1.0, 0.12))
    strokeRounded(cg, pillRect, radius: 17, color: rgb(0.26, 0.64, 1.0, 0.34), width: 1)
    verticallyCentered(cg, labels[index], in: pillRect, font: .monospacedSystemFont(ofSize: 15, weight: .semibold), color: cBlue, alpha: 1)

    drawText(titles[index], in: CGRect(x: card.minX + 34, y: card.minY + 82, width: card.width - 68, height: 88), font: .systemFont(ofSize: 31, weight: .bold), color: cInk, kern: -0.5)
    drawText(descriptions[index], in: CGRect(x: card.minX + 34, y: card.minY + 176, width: card.width - 68, height: 150), font: .systemFont(ofSize: 23, weight: .regular), color: cMuted, lineSpacing: 5)
    cg.restoreGState()
}

func drawScene5(_ cg: CGContext, _ t: Double, _ out: CGFloat) {
    let lt = t - scene5Start
    let rise = CGFloat(1 - easeOut((lt - 0.02) / 0.5)) * 18
    drawCentered(
        "No snap. No cloud. No screenshots.",
        y: 190 + rise,
        font: .systemFont(ofSize: 66, weight: .bold),
        color: cInk,
        alpha: appear(lt, 0.02, 0.42) * out,
        kern: -1.4
    )
    drawCentered(
        "Accessibility only. Runs entirely on your Mac.",
        y: 284,
        font: .systemFont(ofSize: 28, weight: .regular),
        color: cMuted,
        alpha: appear(lt, 0.12, 0.45) * out
    )
    let cardWidth: CGFloat = 540
    let gap: CGFloat = 45
    let startX: CGFloat = (canvasW - (cardWidth * 3 + gap * 2)) / 2
    for index in 0..<3 {
        let rect = CGRect(x: startX + CGFloat(index) * (cardWidth + gap), y: 386, width: cardWidth, height: 340)
        drawFeatureCard(cg, index: index, rect: rect, lt: lt, out: out)
    }
}

// MARK: - Scene 6: end card

func drawScene6(_ cg: CGContext, _ t: Double, _ out: CGFloat) {
    let lt = t - scene6Start
    let logoIn = appear(lt, 0.02, 0.5) * out
    let pop = 0.90 + 0.10 * easeOut((lt - 0.02) / 0.55)
    let tile = CGRect(x: 960 - 70, y: 214, width: 140, height: 140)
    cg.saveGState()
    cg.translateBy(x: tile.midX, y: tile.midY)
    cg.scaleBy(x: pop, y: pop)
    cg.translateBy(x: -tile.midX, y: -tile.midY)
    drawLogoIcon(cg, rect: tile, alpha: logoIn, pulse: CGFloat(min(max((lt - 3.6) / 1.1, 0), 1)))
    cg.restoreGState()

    let rise = CGFloat(1 - easeOut((lt - 0.14) / 0.5)) * 18
    drawCentered(
        "SnapCursor",
        y: 404 + rise,
        font: .systemFont(ofSize: 118, weight: .bold),
        color: cInk,
        alpha: appear(lt, 0.14, 0.46) * out,
        kern: -3
    )
    drawCentered(
        "Aim assist for your Mac cursor.",
        y: 560,
        font: .systemFont(ofSize: 35, weight: .medium),
        color: cMuted,
        alpha: appear(lt, 0.28, 0.46) * out,
        kern: -0.2
    )

    // CTA pill.
    let ctaAlpha = appear(lt, 0.5, 0.46) * out
    if ctaAlpha > 0.001 {
        let ctaFont = NSFont.monospacedSystemFont(ofSize: 26, weight: .semibold)
        let ctaText = "github.com/nsawill1405/snapcursor"
        let size = textSize(ctaText, font: ctaFont)
        let width = size.width + 76
        let height: CGFloat = 66
        let ctaRect = CGRect(x: 960 - width / 2, y: 650 - (1 - easeOut((lt - 0.5) / 0.5)) * 14, width: width, height: height)
        cg.saveGState()
        cg.setAlpha(ctaAlpha)
        cg.setShadow(offset: CGSize(width: 0, height: 12), blur: 30, color: rgb(0.02, 0.36, 0.92, 0.35))
        fillRounded(cg, ctaRect, radius: height / 2, color: rgb(0.04, 0.52, 1.0))
        cg.restoreGState()
        cg.saveGState()
        cg.setAlpha(ctaAlpha)
        strokeRounded(cg, ctaRect, radius: height / 2, color: rgb(1, 1, 1, 0.22), width: 1.2)
        verticallyCentered(cg, ctaText, in: ctaRect, font: ctaFont, color: cInk)
        cg.restoreGState()
    }

    // Chips.
    let chipsAlpha = appear(lt, 0.78, 0.42) * out
    drawChipRow(cg, chips: ["OPEN SOURCE · MIT", "MACOS 14+", "SWIFT"], centerY: 766, font: .monospacedSystemFont(ofSize: 15, weight: .semibold), alpha: chipsAlpha)

    drawCentered(
        "Made by William North · nsawill.co.uk",
        y: 1000,
        font: .systemFont(ofSize: 21, weight: .regular),
        color: cMuted,
        alpha: appear(lt, 1.0, 0.45) * out
    )
}

// MARK: - Frame composer

var demoData: DemoData!

func drawFrame(_ cg: CGContext, time t: Double) {
    drawBackground(cg, t)

    let sceneRanges: [(Double, Double)] = [
        (scene1Start, scene1End),
        (scene2Start, scene2End),
        (scene3Start, scene3End),
        (scene4Start, scene4End),
        (scene5Start, scene5End),
        (scene6Start, scene6End),
    ]
    for (index, range) in sceneRanges.enumerated() where t >= range.0 && t < range.1 + 0.001 {
        let out = clamp01((range.1 - t) / 0.22)
        switch index {
        case 0:
            drawScene1(cg, t, out)
        case 1:
            drawScene2(cg, t, out)
        case 2:
            drawScene3(cg, t, out, demo: demoData)
        case 3:
            drawScene4(cg, t, out)
        case 4:
            drawScene5(cg, t, out)
        default:
            drawScene6(cg, t, out)
        }
    }
}

// MARK: - Rendering

func makeContext(buffer: UnsafeMutableRawPointer) -> CGContext {
    let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
    guard let context = CGContext(
        data: buffer,
        width: canvasWidth,
        height: canvasHeight,
        bitsPerComponent: 8,
        bytesPerRow: canvasWidth * 4,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: bitmapInfo.rawValue
    ) else {
        fatalError("Could not create bitmap context")
    }
    return context
}

func prepareDrawing(_ cg: CGContext) {
    let ns = NSGraphicsContext(cgContext: cg, flipped: true)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ns
    cg.translateBy(x: 0, y: canvasH)
    cg.scaleBy(x: 1, y: -1)
}

func renderFrame(_ buffer: UnsafeMutableRawPointer, time: Double) {
    memset(buffer, 0, canvasWidth * canvasHeight * 4)
    let cg = makeContext(buffer: buffer)
    prepareDrawing(cg)
    drawFrame(cg, time: time)
    NSGraphicsContext.restoreGraphicsState()
}

func writePNG(_ buffer: UnsafeMutableRawPointer, to path: String, time: Double) -> Bool {
    renderFrame(buffer, time: time)
    let cg = makeContext(buffer: buffer)
    guard let image = cg.makeImage() else { return false }
    let rep = NSBitmapImageRep(cgImage: image)
    guard let data = rep.representation(using: .png, properties: [:]) else { return false }
    do {
        try data.write(to: URL(fileURLWithPath: path))
        return true
    } catch {
        FileHandle.standardError.write(Data("PNG write failed: \(error)\n".utf8))
        return false
    }
}

_ = NSApplication.shared
NSApplication.shared.setActivationPolicy(.prohibited)

let frameBytes = canvasWidth * canvasHeight * 4
let buffer = UnsafeMutableRawPointer.allocate(byteCount: frameBytes, alignment: 64)
defer { buffer.deallocate() }

demoData = buildDemo()
let measure = String(
    format: "demo rawDistance=%.2f guidedDistance=%.2f guided=(%.2f,%.2f) exit=(%.2f,%.2f) frames=%d\n",
    demoData.rawDistance,
    demoData.guidedDistance,
    demoData.guidedEndpoint.x,
    demoData.guidedEndpoint.y,
    demoData.exitOffset.x,
    demoData.exitOffset.y,
    demoData.frames.count
)
FileHandle.standardError.write(Data(measure.utf8))

let args = Array(CommandLine.arguments.dropFirst())
if args.count >= 3, args[0] == "--still", let time = Double(args[1]) {
    let ok = writePNG(buffer, to: args[2], time: time)
    print(ok ? "still written: \(args[2]) at \(time)s" : "still failed")
    exit(ok ? 0 : 1)
}

setvbuf(stdout, nil, _IOFBF, 1 << 20)
for frameIndex in 0..<totalFrames {
    let time = Double(frameIndex) / fps
    renderFrame(buffer, time: time)
    let written = fwrite(buffer, 1, frameBytes, stdout)
    if written != frameBytes {
        FileHandle.standardError.write(Data("stdout write failed at frame \(frameIndex)\n".utf8))
        exit(1)
    }
}
fflush(stdout)
