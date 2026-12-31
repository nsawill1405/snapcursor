import CoreGraphics
import Foundation

public struct RGBA: Equatable, Sendable {
    public let r: Double
    public let g: Double
    public let b: Double
    public let a: Double

    public init(_ r: Double, _ g: Double, _ b: Double, _ a: Double) {
        self.r = r
        self.g = g
        self.b = b
        self.a = a
    }

    public func withAlpha(_ alpha: Double) -> RGBA {
        RGBA(r, g, b, a * alpha)
    }

    public var cgColor: CGColor {
        CGColor(srgbRed: r, green: g, blue: b, alpha: a)
    }
}

/// Colours and strokes shared by the live overlay layers and the offscreen preview.
public enum OverlayStyle {
    public static let primary = RGBA(0.04, 0.52, 1.0, 1.0)
    public static let primaryFill = RGBA(0.04, 0.52, 1.0, 0.14)
    public static let secondary = RGBA(1.0, 1.0, 1.0, 0.96)
    public static let secondaryFill = RGBA(1.0, 1.0, 1.0, 0.07)
    public static let secondaryUnderlay = RGBA(0.0, 0.0, 0.06, 0.40)
    public static let anchorDot = RGBA(0.04, 0.52, 1.0, 1.0)
    public static let shadow = RGBA(0.0, 0.0, 0.0, 0.55)

    public static let primaryLineWidth: CGFloat = 2.6
    public static let secondaryLineWidth: CGFloat = 1.7
    public static let secondaryUnderlayWidth: CGFloat = 4.4
    public static let secondaryOpacity: Double = 0.92
    public static let shadowBlur: CGFloat = 1.4
    public static let highlightOutsetPrimary: CGFloat = 2.0
    public static let highlightOutsetSecondary: CGFloat = 1.0
    public static let highlightCornerRadius: CGFloat = 8.0
    public static let primaryBorderWidth: CGFloat = 2.4
    public static let secondaryBorderWidth: CGFloat = 1.6
    public static let primaryAnchorDotRadius: CGFloat = 3.5
}

public struct CubicCurve: Equatable, Sendable {
    public let start: CGPoint
    public let control1: CGPoint
    public let control2: CGPoint
    public let end: CGPoint

    public init(start: CGPoint, control1: CGPoint, control2: CGPoint, end: CGPoint) {
        self.start = start
        self.control1 = control1
        self.control2 = control2
        self.end = end
    }
}

public enum OverlayGeometry {
    private static let primaryBend = 0.11
    private static let secondaryBends: [Double] = [0.0, 0.05, 0.15, 0.015, 0.19, 0.08]

    /// A gentle arc from the cursor to a target. All arcs bow toward the same
    /// side (down for horizontal chords) with different magnitudes so the fan
    /// spreads out instead of stacking on one line.
    public static func curve(from start: CGPoint, to end: CGPoint, rank: Int, primary: Bool) -> CubicCurve {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length > 1 else {
            return CubicCurve(start: start, control1: start, control2: end, end: end)
        }
        var nx = -dy / length
        var ny = dx / length
        if ny < 0 || (ny == 0 && nx < 0) {
            nx = -nx
            ny = -ny
        }
        let bend: Double
        if primary {
            bend = primaryBend
        } else {
            bend = secondaryBends[min(max(rank, 0), secondaryBends.count - 1)]
        }
        let offset = bend * length
        let control1 = CGPoint(x: start.x + dx * 0.30 + nx * offset, y: start.y + dy * 0.30 + ny * offset)
        let control2 = CGPoint(x: end.x - dx * 0.30 + nx * offset, y: end.y - dy * 0.30 + ny * offset)
        return CubicCurve(start: start, control1: control1, control2: control2, end: end)
    }
}

public struct OverlayEntry: Equatable, Sendable {
    public let target: Target
    public let isPrimary: Bool
    public let rank: Int
    public let curve: CubicCurve
    public let alpha: Double

    public init(target: Target, isPrimary: Bool, rank: Int, curve: CubicCurve, alpha: Double) {
        self.target = target
        self.isPrimary = isPrimary
        self.rank = rank
        self.curve = curve
        self.alpha = alpha
    }
}

public struct OverlayScene: Equatable, Sendable {
    public let cursor: CGPoint
    public let phase: BrainPhase
    public let entries: [OverlayEntry]
    public let highlight: CGRect?
    public let opacity: Double

    public init(cursor: CGPoint, phase: BrainPhase, entries: [OverlayEntry], highlight: CGRect?, opacity: Double) {
        self.cursor = cursor
        self.phase = phase
        self.entries = entries
        self.highlight = highlight
        self.opacity = opacity
    }

    public static let empty = OverlayScene(cursor: .zero, phase: .idle, entries: [], highlight: nil, opacity: 0)

    public var isEmpty: Bool {
        opacity <= 0.001 || (entries.isEmpty && highlight == nil)
    }
}
