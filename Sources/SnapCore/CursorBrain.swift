import CoreGraphics
import Foundation

public struct TimedPoint: Equatable, Sendable {
    public let time: Double
    public let position: CGPoint

    public init(time: Double, position: CGPoint) {
        self.time = time
        self.position = position
    }
}

/// Smoothed pointer velocity from the last few samples.
public struct VelocityTracker: Equatable, Sendable {
    public private(set) var samples: [TimedPoint] = []
    public var window: Double
    public var retention: Double

    public init(window: Double = 0.06, retention: Double = 0.25) {
        self.window = window
        self.retention = retention
    }

    public mutating func reset() {
        samples.removeAll(keepingCapacity: true)
    }

    public mutating func reset(to point: TimedPoint) {
        samples = [point]
    }

    public mutating func add(_ point: TimedPoint) {
        samples.append(point)
        let cutoff = point.time - retention
        if let firstValid = samples.firstIndex(where: { $0.time >= cutoff }), firstValid > 0 {
            samples.removeFirst(firstValid)
        }
    }

    /// Velocity in points per second, measured from the oldest sample inside
    /// the smoothing window to the newest one.
    public func velocity() -> CGVector {
        guard let last = samples.last else { return .zero }
        var reference: TimedPoint?
        for sample in samples {
            if last.time - sample.time <= window {
                reference = sample
                break
            }
        }
        guard let reference else { return .zero }
        let dt = last.time - reference.time
        guard dt >= 0.004 else { return .zero }
        return CGVector(
            dx: (last.position.x - reference.position.x) / dt,
            dy: (last.position.y - reference.position.y) / dt
        )
    }
}

public struct ScoredTarget: Equatable, Sendable {
    public let target: Target
    public let angleDegrees: Double
    public let distance: Double
    public let score: Double
    public let leadInside: Bool

    public init(target: Target, angleDegrees: Double, distance: Double, score: Double, leadInside: Bool) {
        self.target = target
        self.angleDegrees = angleDegrees
        self.distance = distance
        self.score = score
        self.leadInside = leadInside
    }
}

public enum BrainPhase: String, Equatable, Sendable {
    case idle
    case aiming
}

public struct BrainOutput: Equatable, Sendable {
    /// The guided cursor position after adding the hand delta and any steering.
    public let position: CGPoint
    public let phase: BrainPhase
    /// 0...1 how strongly this report was pulled toward the predicted target.
    public let assistStrength: Double

    public init(position: CGPoint, phase: BrainPhase, assistStrength: Double) {
        self.position = position
        self.phase = phase
        self.assistStrength = assistStrength
    }
}

/// Pure aim-assist state machine. It owns the virtual cursor position and
/// never pins or teleports it.
///
/// Input is the pure hand delta for each report. While the hand moves in the
/// direction of a nearby clickable target, the brain adds a bounded steering
/// displacement toward that target on top of the hand delta, so the cursor
/// always takes one smooth path.
///
/// Three things keep it from feeling jittery:
/// - the steering velocity is low-pass filtered (`assistSmoothingTime`),
/// - the primary target has hysteresis so adjacent buttons cannot flip-flop,
/// - steering stops cleanly when no target pull is active, so entering or
///   leaving a target is never fought by leftover momentum.
public struct CursorBrain: Sendable {
    public private(set) var config: SnapConfig
    /// Virtual cursor position in global display coordinates.
    public private(set) var cursor: CGPoint = .zero

    // Hand motion: a pure accumulator of hand deltas, independent of cursor
    // steering, so its velocity is the real hand velocity.
    private var handTracker = VelocityTracker()
    private var handPosition: CGPoint?

    private var lastEventTime: Double?
    private var previousEventTime: Double?
    private var lastActivityTime: Double = -.greatestFiniteMagnitude
    private var gestureStart: Double?
    private var restSince: Double?
    private var lastTop: Target?
    private var topSince: Double = 0
    private var candidates: [ScoredTarget] = []
    private var displayCandidates: [ScoredTarget] = []
    private var bypass = false
    private var assistAppliedDistance: Double = 0
    private var smoothedAssistVelocity = CGVector.zero
    /// Sum of every steering displacement applied since init. Useful for tests.
    public private(set) var totalAssistDistance: Double = 0

    public init(config: SnapConfig = SnapConfig()) {
        self.config = config
    }

    public mutating func updateConfig(_ newConfig: SnapConfig) {
        config = newConfig
    }

    // MARK: - Pointer events

    public mutating func handleMove(time: Double, handDelta: CGVector, bypass: Bool, targets: [Target]) -> BrainOutput {
        if let last = lastEventTime, time - last > 0.12 {
            handTracker.reset()
            handPosition = nil
            endGesture()
            previousEventTime = nil
            restSince = nil
            candidates = []
            displayCandidates = []
        }
        let eventDt: Double
        if let previous = previousEventTime {
            eventDt = min(0.03, max(0.004, time - previous))
        } else {
            eventDt = 1.0 / 120.0
        }
        previousEventTime = time
        lastEventTime = time
        self.bypass = bypass

        cursor = CGPoint(x: cursor.x + handDelta.dx, y: cursor.y + handDelta.dy)
        let baseHand = handPosition ?? .zero
        let nextHand = CGPoint(x: baseHand.x + handDelta.dx, y: baseHand.y + handDelta.dy)
        handPosition = nextHand
        handTracker.add(TimedPoint(time: time, position: nextHand))
        let handVector = handTracker.velocity()
        let handSpeed = hypot(handVector.dx, handVector.dy)

        if bypass {
            endGesture()
            candidates = []
            displayCandidates = []
            return BrainOutput(position: cursor, phase: .idle, assistStrength: 0)
        }

        if handSpeed < config.restSpeed {
            if restSince == nil {
                restSince = time
            }
            if let start = restSince, time - start >= config.restTime {
                gestureStart = nil
                lastTop = nil
                assistAppliedDistance = 0
                smoothedAssistVelocity = .zero
            }
        } else {
            restSince = nil
            if gestureStart == nil {
                gestureStart = time
                assistAppliedDistance = 0
                smoothedAssistVelocity = .zero
            }
            lastActivityTime = time
        }

        if handSpeed >= config.restSpeed && !targets.isEmpty {
            let ranked = CursorBrain.rank(targets: targets, cursor: cursor, velocity: handVector, speed: handSpeed, config: config)
            candidates = orderedCandidates(ranked)
        } else {
            candidates = []
        }

        if let top = candidates.first {
            if let previous = lastTop, previous.matches(top.target) {
                // Same primary target as the previous sample: keep topSince.
            } else {
                lastTop = top.target
                topSince = time
                assistAppliedDistance = 0
            }
        } else {
            lastTop = nil
            assistAppliedDistance = 0
        }

        if !candidates.isEmpty {
            displayCandidates = candidates
        }

        let steering = steer(for: candidates.first, handSpeed: handSpeed, eventDt: eventDt, time: time)
        cursor = CGPoint(x: cursor.x + steering.displacement.dx, y: cursor.y + steering.displacement.dy)
        let phase: BrainPhase = candidates.isEmpty ? .idle : .aiming
        return BrainOutput(position: cursor, phase: phase, assistStrength: steering.strength)
    }

    /// A mouse-down stops any steering in progress so the click lands where
    /// the cursor was when the button went down.
    public mutating func handleButton(time: Double, bypass: Bool) -> BrainOutput {
        self.bypass = bypass
        lastEventTime = time
        previousEventTime = time
        endGesture()
        handTracker.reset()
        handPosition = nil
        candidates = []
        displayCandidates = []
        return BrainOutput(position: cursor, phase: .idle, assistStrength: 0)
    }

    /// Dragging is never assisted; the cursor still follows the hand deltas.
    public mutating func handleDrag(time: Double, handDelta: CGVector) -> BrainOutput {
        cursor = CGPoint(x: cursor.x + handDelta.dx, y: cursor.y + handDelta.dy)
        lastEventTime = time
        previousEventTime = time
        endGesture()
        candidates = []
        displayCandidates = []
        handPosition = cursor
        handTracker.reset(to: TimedPoint(time: time, position: cursor))
        return BrainOutput(position: cursor, phase: .idle, assistStrength: 0)
    }

    /// Called regularly so a gesture ends even when no further mouse events arrive.
    public mutating func tick(_ time: Double) {
        if let last = lastEventTime, time - last > config.restTime {
            gestureStart = nil
            restSince = nil
            candidates = []
            lastTop = nil
            assistAppliedDistance = 0
            smoothedAssistVelocity = .zero
        }
    }

    public mutating func reset(time: Double, position: CGPoint? = nil) {
        if let position {
            cursor = position
            handPosition = position
            handTracker.reset(to: TimedPoint(time: time, position: position))
        } else {
            handPosition = nil
            handTracker.reset()
        }
        endGesture()
        lastEventTime = nil
        previousEventTime = nil
        restSince = nil
        candidates = []
        displayCandidates = []
    }

    /// Free aim: while bypass is on the hand moves the cursor 1:1 with no
    /// ranking, steering or hints. The setting persists across app switches
    /// and resets until it is explicitly changed.
    public mutating func setBypass(_ value: Bool) {
        bypass = value
        if value {
            endGesture()
            candidates = []
            displayCandidates = []
        }
    }

    /// Overrides the virtual cursor position without disturbing hand velocity
    /// tracking. Used for integer point quantisation and screen clamping.
    public mutating func setCursorPosition(_ point: CGPoint) {
        cursor = point
    }

    // MARK: - Scene for the overlay

    public func scene(at time: Double) -> OverlayScene {
        guard !bypass, lastEventTime != nil, !displayCandidates.isEmpty else {
            return .empty
        }
        let since = time - lastActivityTime
        let hold = config.hintHoldTime
        let fade = config.hintFadeTime
        if since > hold + fade {
            return .empty
        }
        var opacity = 1.0
        if since > hold {
            opacity = max(0, 1 - (since - hold) / fade)
        }
        let top = Array(displayCandidates.prefix(max(1, config.maxCandidatesShown)))
        guard let first = top.first else { return .empty }
        var entries: [OverlayEntry] = []
        for (index, candidate) in top.enumerated() {
            let isPrimary = index == 0
            let curve = OverlayGeometry.curve(
                from: cursor,
                to: candidate.target.center,
                rank: index,
                primary: isPrimary
            )
            entries.append(OverlayEntry(
                target: candidate.target,
                isPrimary: isPrimary,
                rank: index,
                curve: curve,
                alpha: opacity
            ))
        }
        return OverlayScene(
            cursor: cursor,
            phase: .aiming,
            entries: entries,
            highlight: first.target.rect,
            opacity: opacity
        )
    }

    // MARK: - Scoring

    public static func rank(
        targets: [Target],
        cursor: CGPoint,
        velocity: CGVector,
        speed: Double,
        config: SnapConfig
    ) -> [ScoredTarget] {
        guard speed > 0 else { return [] }
        let ux = velocity.dx / speed
        let uy = velocity.dy / speed
        let lead = CGPoint(
            x: cursor.x + velocity.dx * config.leadTime,
            y: cursor.y + velocity.dy * config.leadTime
        )
        var result: [ScoredTarget] = []
        for target in targets {
            let rect = target.rect
            guard rect.width > 0, rect.height > 0 else { continue }
            if rect.insetBy(dx: -1, dy: -1).contains(cursor) { continue }

            // Nearest point on the rect: pointing anywhere along a wide button
            // counts as aiming at it, not only its centre.
            let nx = min(max(cursor.x, rect.minX), rect.maxX)
            let ny = min(max(cursor.y, rect.minY), rect.maxY)
            let dx = nx - cursor.x
            let dy = ny - cursor.y
            let distance = hypot(dx, dy)
            if distance > config.maxRange || distance < 0.5 { continue }

            let along = dx * ux + dy * uy
            if along <= 0 { continue }
            let cosine = max(-1.0, min(1.0, along / distance))
            let angle = acos(cosine) * 180.0 / .pi
            if angle > config.maxAngleDegrees { continue }

            let leadInside = rect.insetBy(dx: -config.landingMargin, dy: -config.landingMargin).contains(lead)
            let textPenalty = CursorBrain.isTextRole(target.role) ? config.textScorePenaltyDegrees : 0
            let score = angle - (leadInside ? config.leadBonusDegrees : 0) + distance * config.distanceWeight + textPenalty
            result.append(ScoredTarget(
                target: target,
                angleDegrees: angle,
                distance: distance,
                score: score,
                leadInside: leadInside
            ))
        }
        result.sort { a, b in
            if a.score != b.score { return a.score < b.score }
            if a.distance != b.distance { return a.distance < b.distance }
            return a.target.title < b.target.title
        }
        return result
    }

    /// Text blocks are soft targets: steerable, but never treated as strongly
    /// as a button or link.
    public static func isTextRole(_ role: String) -> Bool {
        role == "AXStaticText" || role == "AXHeading"
    }

    /// 1 inside the full-strength angle, smoothstepped to 0 at the limit.
    public static func alignment(angleDegrees: Double, full: Double, limit: Double) -> Double {
        if angleDegrees <= full { return 1 }
        if angleDegrees >= limit || limit <= full { return 0 }
        let t = (limit - angleDegrees) / (limit - full)
        return t * t * (3 - 2 * t)
    }

    // MARK: - Private

    private struct Steering {
        let displacement: CGVector
        let strength: Double
    }

    private struct DesiredSteer {
        let velocity: CGVector
        let strength: Double
        let center: CGPoint
    }

    /// Keeps the current primary target unless a rival beats it by the
    /// hysteresis margin or the current one is no longer a candidate.
    private func orderedCandidates(_ ranked: [ScoredTarget]) -> [ScoredTarget] {
        guard let best = ranked.first else { return [] }
        guard let current = lastTop, let kept = ranked.first(where: { $0.target.matches(current) }) else {
            return ranked
        }
        let chosen: ScoredTarget
        if best.target.matches(current) {
            chosen = best
        } else if kept.score - best.score <= config.targetHysteresisDegrees {
            chosen = kept
        } else {
            chosen = best
        }
        if chosen.target.matches(best.target) {
            return ranked
        }
        var ordered: [ScoredTarget] = [chosen]
        ordered.append(contentsOf: ranked.filter { !$0.target.matches(chosen.target) })
        return ordered
    }

    private func desiredSteer(for top: ScoredTarget?, handSpeed: Double, time: Double) -> DesiredSteer {
        guard let top, gestureStart != nil else {
            return DesiredSteer(velocity: .zero, strength: 0, center: cursor)
        }
        guard time - topSince >= config.minStableDuration else {
            return DesiredSteer(velocity: .zero, strength: 0, center: cursor)
        }
        let angle = top.angleDegrees
        guard angle <= config.assistMaxAngleDegrees else {
            return DesiredSteer(velocity: .zero, strength: 0, center: cursor)
        }
        let roleScale = CursorBrain.isTextRole(top.target.role) ? config.textAssistStrength : 1
        let strength = CursorBrain.alignment(
            angleDegrees: angle,
            full: config.assistFullAngleDegrees,
            limit: config.assistMaxAngleDegrees
        ) * roleScale
        guard strength > 0 else {
            return DesiredSteer(velocity: .zero, strength: 0, center: cursor)
        }
        let center: CGPoint
        if CursorBrain.isTextRole(top.target.role) {
            // Aim for the nearest point just inside the text block: any point
            // in the block is a valid place to click or start a selection.
            let rect = top.target.rect
            let insetX = min(3, rect.width * 0.25)
            let insetY = min(3, rect.height * 0.25)
            center = CGPoint(
                x: min(max(cursor.x, rect.minX + insetX), rect.maxX - insetX),
                y: min(max(cursor.y, rect.minY + insetY), rect.maxY - insetY)
            )
        } else {
            center = top.target.center
        }
        let dx = center.x - cursor.x
        let dy = center.y - cursor.y
        let gap = hypot(dx, dy)
        guard gap > 0.5 else {
            return DesiredSteer(velocity: .zero, strength: 0, center: center)
        }
        // Proportional to hand speed: a slow approach gets a feather touch, a
        // flick gets a noticeable pull. Capped by assistMaxSpeed.
        let speed = min(config.assistMaxSpeed, handSpeed * config.assistGain * strength)
        let vector = CGVector(dx: dx / gap * speed, dy: dy / gap * speed)
        return DesiredSteer(velocity: vector, strength: strength, center: center)
    }

    private mutating func steer(for top: ScoredTarget?, handSpeed: Double, eventDt: Double, time: Double) -> Steering {
        let desired = desiredSteer(for: top, handSpeed: handSpeed, time: time)
        guard desired.velocity.dx != 0 || desired.velocity.dy != 0 else {
            // No active pull: stop cleanly so entering or leaving a target is
            // never fought by leftover steering.
            smoothedAssistVelocity = .zero
            return Steering(displacement: .zero, strength: 0)
        }

        // Low-pass the steering velocity so noisy hand jitter cannot wobble the
        // pull from report to report.
        let tau = max(0.001, config.assistSmoothingTime)
        let alpha = 1 - exp(-eventDt / tau)
        smoothedAssistVelocity = CGVector(
            dx: smoothedAssistVelocity.dx + (desired.velocity.dx - smoothedAssistVelocity.dx) * alpha,
            dy: smoothedAssistVelocity.dy + (desired.velocity.dy - smoothedAssistVelocity.dy) * alpha
        )
        let smoothSpeed = hypot(smoothedAssistVelocity.dx, smoothedAssistVelocity.dy)
        guard smoothSpeed > 0.01 else {
            return Steering(displacement: .zero, strength: desired.strength)
        }

        let remainingBudget = max(0, config.assistMaxPerGesture - assistAppliedDistance)
        let gap = hypot(desired.center.x - cursor.x, desired.center.y - cursor.y)
        let step = min(smoothSpeed * eventDt, remainingBudget, gap)
        guard step > 0.01 else {
            return Steering(displacement: .zero, strength: desired.strength)
        }

        let factor = step / smoothSpeed
        let displacement = CGVector(
            dx: smoothedAssistVelocity.dx * factor,
            dy: smoothedAssistVelocity.dy * factor
        )
        assistAppliedDistance += step
        totalAssistDistance += step
        return Steering(displacement: displacement, strength: desired.strength)
    }

    private mutating func endGesture() {
        gestureStart = nil
        lastTop = nil
        assistAppliedDistance = 0
        smoothedAssistVelocity = .zero
    }
}
