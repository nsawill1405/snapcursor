import CoreGraphics
import Foundation

/// A clickable element reported by the Accessibility API. Rects are in global
/// display coordinates: origin at the top-left of the primary display, y down.
public struct Target: Equatable, Sendable {
    public let rect: CGRect
    public let role: String
    public let title: String
    public let pid: Int32

    public init(rect: CGRect, role: String, title: String = "", pid: Int32 = 0) {
        self.rect = rect
        self.role = role
        self.title = title
        self.pid = pid
    }

    public var center: CGPoint {
        CGPoint(x: rect.midX, y: rect.midY)
    }

    /// Two targets are considered the same element when they share a role and
    /// sit at nearly the same place in the same app. Titles are ignored because
    /// they change with state ("Star" vs "Starred", typed text, and so on).
    public func matches(_ other: Target, tolerance: CGFloat = 12) -> Bool {
        guard pid == other.pid, role == other.role else { return false }
        let dx = center.x - other.center.x
        let dy = center.y - other.center.y
        return dx * dx + dy * dy <= tolerance * tolerance
    }
}

public enum Strength: String, CaseIterable, Sendable {
    case gentle
    case balanced
    case eager

    public var displayName: String {
        switch self {
        case .gentle: return "Gentle"
        case .balanced: return "Balanced"
        case .eager: return "Eager"
        }
    }

    public var config: SnapConfig {
        switch self {
        case .gentle:
            return SnapConfig(
                maxAngleDegrees: 28,
                maxRange: 760,
                leadBonusDegrees: 4,
                assistGain: 0.32,
                assistMaxSpeed: 200,
                assistFullAngleDegrees: 9,
                assistMaxAngleDegrees: 20,
                assistMaxPerGesture: 150
            )
        case .balanced:
            return SnapConfig.balanced
        case .eager:
            return SnapConfig(
                maxAngleDegrees: 40,
                maxRange: 1100,
                leadBonusDegrees: 6,
                assistGain: 0.9,
                assistMaxSpeed: 600,
                assistFullAngleDegrees: 16,
                assistMaxAngleDegrees: 34,
                assistMaxPerGesture: 380
            )
        }
    }
}

public struct SnapConfig: Equatable, Sendable {
    // MARK: Candidate ranking

    /// Candidates further off the direction of travel than this are ignored.
    public var maxAngleDegrees: Double
    /// Targets further than this from the cursor are ignored.
    public var maxRange: Double
    /// How far ahead (in seconds of current velocity) the landing point is projected.
    public var leadTime: Double
    /// Slack around a target for the projected landing point.
    public var landingMargin: Double
    /// Score bonus for a target that contains the projected landing point.
    public var leadBonusDegrees: Double
    /// Small score penalty per pixel of distance, used as a tie-breaker.
    public var distanceWeight: Double

    // MARK: Motion and gestures

    /// At or below this speed the pointer is treated as resting.
    public var restSpeed: Double
    /// How long the pointer must rest before the current gesture ends.
    public var restTime: Double
    /// How long the top candidate must stay on top before assist engages.
    public var minStableDuration: Double

    // MARK: Magnetic guidance

    /// Fraction of the hand's speed added toward the target at full alignment.
    public var assistGain: Double
    /// Upper bound on the assist speed in px/s.
    public var assistMaxSpeed: Double
    /// Full assist strength at or below this angle.
    public var assistFullAngleDegrees: Double
    /// Assist fades to zero at this angle.
    public var assistMaxAngleDegrees: Double
    /// Total assist displacement allowed in one gesture, in px.
    public var assistMaxPerGesture: Double
    /// Smoothing time constant for the steering velocity, in seconds.
    public var assistSmoothingTime: Double
    /// Score margin (degrees) a rival target must beat the current primary
    /// target by before the primary switches. Prevents flip-flopping between
    /// adjacent buttons.
    public var targetHysteresisDegrees: Double
    /// Score penalty (degrees) added to text blocks so buttons, links, Dock
    /// icons and menus win when both are within the aim cone. Text blocks are
    /// broad landing zones, not precise click targets.
    public var textScorePenaltyDegrees: Double
    /// Steering strength multiplier for text blocks relative to controls.
    public var textAssistStrength: Double

    // MARK: Overlay

    /// Maximum number of hints drawn at once.
    public var maxCandidatesShown: Int
    /// How long hints stay at full opacity after movement stops.
    public var hintHoldTime: Double
    /// How long hints take to fade after the hold.
    public var hintFadeTime: Double

    /// Default tuning. `Strength.balanced.config` returns this.
    public static let balanced = SnapConfig()

    public init(
        maxAngleDegrees: Double = 34,
        maxRange: Double = 900,
        leadTime: Double = 0.11,
        landingMargin: Double = 10,
        leadBonusDegrees: Double = 5,
        distanceWeight: Double = 0.002,
        restSpeed: Double = 45,
        restTime: Double = 0.09,
        minStableDuration: Double = 0.016,
        assistGain: Double = 0.6,
        assistMaxSpeed: Double = 420,
        assistFullAngleDegrees: Double = 12,
        assistMaxAngleDegrees: Double = 30,
        assistMaxPerGesture: Double = 260,
        assistSmoothingTime: Double = 0.045,
        targetHysteresisDegrees: Double = 4,
        textScorePenaltyDegrees: Double = 10,
        textAssistStrength: Double = 0.55,
        maxCandidatesShown: Int = 5,
        hintHoldTime: Double = 0.26,
        hintFadeTime: Double = 0.20
    ) {
        self.maxAngleDegrees = maxAngleDegrees
        self.maxRange = maxRange
        self.leadTime = leadTime
        self.landingMargin = landingMargin
        self.leadBonusDegrees = leadBonusDegrees
        self.distanceWeight = distanceWeight
        self.restSpeed = restSpeed
        self.restTime = restTime
        self.minStableDuration = minStableDuration
        self.assistGain = assistGain
        self.assistMaxSpeed = assistMaxSpeed
        self.assistFullAngleDegrees = assistFullAngleDegrees
        self.assistMaxAngleDegrees = assistMaxAngleDegrees
        self.assistMaxPerGesture = assistMaxPerGesture
        self.assistSmoothingTime = assistSmoothingTime
        self.targetHysteresisDegrees = targetHysteresisDegrees
        self.textScorePenaltyDegrees = textScorePenaltyDegrees
        self.textAssistStrength = textAssistStrength
        self.maxCandidatesShown = maxCandidatesShown
        self.hintHoldTime = hintHoldTime
        self.hintFadeTime = hintFadeTime
    }
}
