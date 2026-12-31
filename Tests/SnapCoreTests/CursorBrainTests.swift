import XCTest
import CoreGraphics
@testable import SnapCore

final class CursorBrainTests: XCTestCase {

    // MARK: - Helpers

    private func button(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, title: String = "btn", pid: Int32 = 1) -> Target {
        Target(rect: CGRect(x: x, y: y, width: w, height: h), role: "AXButton", title: title, pid: pid)
    }

    private func unit(_ from: CGPoint, _ to: CGPoint) -> CGVector {
        let dx = Double(to.x - from.x)
        let dy = Double(to.y - from.y)
        let length = hypot(dx, dy)
        return CGVector(dx: dx / length, dy: dy / length)
    }

    private func rotated(_ vector: CGVector, degrees: Double) -> CGVector {
        let radians = degrees * .pi / 180.0
        let c = cos(radians)
        let s = sin(radians)
        return CGVector(dx: vector.dx * c - vector.dy * s, dy: vector.dx * s + vector.dy * c)
    }

    private func distanceToRect(_ point: CGPoint, _ rect: CGRect) -> CGFloat {
        let dx = max(rect.minX - point.x, 0, point.x - rect.maxX)
        let dy = max(rect.minY - point.y, 0, point.y - rect.maxY)
        return hypot(dx, dy)
    }

    /// Closed-loop pointer simulation: hand deltas are added onto wherever the
    /// guided cursor currently is, the way relative mouse events arrive after
    /// a warp. Without this loop the assist would not accumulate.
    private struct Simulator {
        var brain: CursorBrain
        var cursor: CGPoint
        var time: Double
        var maxFrameTravel: CGFloat = 0
        var maxWarpOffset: CGFloat = 0
        var lastAssistStep: CGFloat = 0

        init(config: SnapConfig = .balanced, start: CGPoint, startTime: Double = 100) {
            self.brain = CursorBrain(config: config)
            self.brain.reset(time: startTime, position: start)
            self.cursor = start
            self.time = startTime
        }

        @discardableResult
        mutating func step(_ delta: CGVector, dt: Double = 1.0 / 120.0, targets: [Target], bypass: Bool = false) -> BrainOutput {
            time += dt
            let before = brain.cursor
            let output = brain.handleMove(time: time, handDelta: delta, bypass: bypass, targets: targets)
            cursor = output.position
            maxFrameTravel = max(maxFrameTravel, hypot(cursor.x - before.x, cursor.y - before.y))
            let unsteered = CGPoint(x: before.x + delta.dx, y: before.y + delta.dy)
            let assistStep = hypot(cursor.x - unsteered.x, cursor.y - unsteered.y)
            lastAssistStep = assistStep
            maxWarpOffset = max(maxWarpOffset, assistStep)
            return output
        }

        /// Smoothstep hand motion: straight-line travel of `distance` along
        /// `direction` over `duration`, fed as relative hand deltas.
        @discardableResult
        mutating func flick(direction: CGVector, distance: Double, duration: Double = 0.24, hz: Double = 120, targets: [Target], bypass: Bool = false) -> [BrainOutput] {
            let length = hypot(direction.dx, direction.dy)
            let ux = direction.dx / length
            let uy = direction.dy / length
            let steps = Int(round(duration * hz))
            let dt = 1.0 / hz
            var outputs: [BrainOutput] = []
            var previous = 0.0
            for index in 1...steps {
                let u = Double(index) / Double(steps)
                let progress = 3 * u * u - 2 * u * u * u
                let travel = distance * (progress - previous)
                previous = progress
                outputs.append(step(CGVector(dx: ux * travel, dy: uy * travel), dt: dt, targets: targets, bypass: bypass))
            }
            return outputs
        }

        mutating func idle(_ duration: Double) {
            time += duration
            brain.tick(time)
        }
    }

    // MARK: - Velocity tracking

    func testVelocityTrackerMeasuresConstantMotion() {
        var tracker = VelocityTracker()
        tracker.add(TimedPoint(time: 0.00, position: .zero))
        tracker.add(TimedPoint(time: 0.01, position: CGPoint(x: 5, y: 0)))
        tracker.add(TimedPoint(time: 0.02, position: CGPoint(x: 10, y: 0)))
        let velocity = tracker.velocity()
        XCTAssertEqual(velocity.dx, 500, accuracy: 0.01)
        XCTAssertEqual(velocity.dy, 0, accuracy: 0.01)
    }

    func testVelocityTrackerReturnsZeroAfterALongGap() {
        var tracker = VelocityTracker()
        tracker.add(TimedPoint(time: 0.0, position: .zero))
        tracker.add(TimedPoint(time: 0.1, position: CGPoint(x: 50, y: 0)))
        tracker.add(TimedPoint(time: 0.2, position: CGPoint(x: 100, y: 0)))
        tracker.add(TimedPoint(time: 0.4, position: CGPoint(x: 300, y: 0)))
        let velocity = tracker.velocity()
        XCTAssertEqual(velocity.dx, 0, accuracy: 0.001)
    }

    // MARK: - Candidate scoring

    func testRankUsesNearestPointOnWideTarget() {
        let wide = button(700, 470, 300, 60)
        let ranked = CursorBrain.rank(
            targets: [wide],
            cursor: CGPoint(x: 500, y: 480),
            velocity: CGVector(dx: 500, dy: 0),
            speed: 500,
            config: SnapConfig()
        )
        XCTAssertEqual(ranked.count, 1)
        XCTAssertEqual(ranked[0].angleDegrees, 0, accuracy: 0.01)
        XCTAssertEqual(ranked[0].distance, 200, accuracy: 0.01)
    }

    func testRankIgnoresTargetsBehindOrWideOffAxis() {
        let ahead = button(620, 480, 80, 40)
        let behind = button(300, 480, 60, 40)
        let offAxis = button(600, 700, 60, 30)
        let ranked = CursorBrain.rank(
            targets: [behind, offAxis, ahead],
            cursor: CGPoint(x: 500, y: 500),
            velocity: CGVector(dx: 500, dy: 0),
            speed: 500,
            config: SnapConfig()
        )
        XCTAssertEqual(ranked.map { $0.target }, [ahead])
    }

    func testRankPrefersTargetContainingProjectedLandingPoint() {
        let near = button(550, 470, 60, 60, title: "near")
        let far = button(700, 470, 60, 30, title: "far")
        let ranked = CursorBrain.rank(
            targets: [far, near],
            cursor: CGPoint(x: 500, y: 500),
            velocity: CGVector(dx: 600, dy: 0),
            speed: 600,
            config: SnapConfig()
        )
        XCTAssertEqual(ranked.count, 2)
        XCTAssertEqual(ranked[0].target, near)
        XCTAssertTrue(ranked[0].leadInside)
        XCTAssertFalse(ranked[1].leadInside)
    }

    func testRankSkipsTargetUnderCursor() {
        let target = button(480, 480, 120, 40)
        let ranked = CursorBrain.rank(
            targets: [target],
            cursor: CGPoint(x: 500, y: 500),
            velocity: CGVector(dx: 500, dy: 0),
            speed: 500,
            config: SnapConfig()
        )
        XCTAssertTrue(ranked.isEmpty)
    }

    // MARK: - Alignment falloff

    func testAlignmentIsFullInsideAndZeroBeyond() {
        XCTAssertEqual(CursorBrain.alignment(angleDegrees: 0, full: 10, limit: 24), 1)
        XCTAssertEqual(CursorBrain.alignment(angleDegrees: 10, full: 10, limit: 24), 1)
        XCTAssertEqual(CursorBrain.alignment(angleDegrees: 24, full: 10, limit: 24), 0)
        XCTAssertEqual(CursorBrain.alignment(angleDegrees: 30, full: 10, limit: 24), 0)
        let mid = CursorBrain.alignment(angleDegrees: 17, full: 10, limit: 24)
        XCTAssertGreaterThan(mid, 0.3)
        XCTAssertLessThan(mid, 0.8)
        // Monotonic falloff
        let quarter = CursorBrain.alignment(angleDegrees: 20.5, full: 10, limit: 24)
        XCTAssertLessThan(quarter, mid)
    }

    // MARK: - Core guidance behaviour

    func testFlickTowardTargetAddsBoundedForwardSteering() {
        let target = button(1100, 483, 100, 34) // centre y = 500, ahead of the cursor
        var sim = Simulator(start: CGPoint(x: 500, y: 500))
        let handDistance = 200.0
        let outputs = sim.flick(direction: CGVector(dx: 1, dy: 0), distance: handDistance, targets: [target])

        XCTAssertTrue(outputs.contains(where: { $0.assistStrength > 0 }), "Expected steering toward an aligned target")
        let rawEndpointX = 500.0 + handDistance
        XCTAssertGreaterThan(Double(sim.cursor.x), rawEndpointX + 25, "Cursor should travel farther than the hand")
        XCTAssertLessThanOrEqual(Double(sim.cursor.x), rawEndpointX + sim.brain.config.assistMaxPerGesture + 0.01)
        XCTAssertEqual(Double(sim.cursor.x), rawEndpointX + sim.brain.totalAssistDistance, accuracy: 0.01)
        // Smooth: no frame moves anywhere near a teleport.
        XCTAssertLessThan(sim.maxFrameTravel, 15)
        XCTAssertEqual(sim.cursor.y, 500, accuracy: 0.01)
    }

    func testAssistIsGentlerForSlowHandMovement() {
        let target = button(1300, 483, 100, 34)
        var slow = Simulator(start: CGPoint(x: 500, y: 500))
        let slowDelta = 80.0 / 60.0
        for _ in 0..<60 {
            slow.step(CGVector(dx: slowDelta, dy: 0), dt: 1.0 / 60.0, targets: [target])
        }
        let slowAssist = slow.brain.totalAssistDistance

        var fast = Simulator(start: CGPoint(x: 500, y: 500))
        let fastDelta = 400.0 / 120.0
        for _ in 0..<48 {
            fast.step(CGVector(dx: fastDelta, dy: 0), dt: 1.0 / 120.0, targets: [target])
        }
        let fastAssist = fast.brain.totalAssistDistance

        // Both are roughly assistGain x hand travel (80pt slow, 160pt fast).
        XCTAssertGreaterThan(slowAssist, 25)
        XCTAssertLessThan(slowAssist, 65)
        XCTAssertGreaterThan(fastAssist, slowAssist * 1.4)
        XCTAssertLessThan(fastAssist, 120)
        XCTAssertLessThan(slowAssist, 80)
        XCTAssertLessThan(fastAssist, 160)
    }

    func testVeryFastFlickIsCapped() {
        // At 1000px/s the raw gain would add 600px/s; the cap holds it at 420.
        let target = button(1500, 483, 100, 34)
        var sim = Simulator(config: SnapConfig(maxRange: 1400), start: CGPoint(x: 500, y: 500))
        let dt = 1.0 / 120.0
        for _ in 0..<24 { // 0.2s at 1000px/s = 200pt hand travel
            sim.step(CGVector(dx: 1000 * dt, dy: 0), dt: dt, targets: [target])
        }
        // 0.2s x 420px/s is 84pt at most; ramp-up makes it a little less.
        XCTAssertGreaterThan(sim.brain.totalAssistDistance, 45)
        XCTAssertLessThan(sim.brain.totalAssistDistance, 86)
    }

    func testNoMovementMeansNoSteeringOrDrift() {
        let target = button(1100, 483, 100, 34)
        var sim = Simulator(start: CGPoint(x: 500, y: 500))
        sim.flick(direction: CGVector(dx: 1, dy: 0), distance: 150, targets: [target])
        let restingCursor = sim.cursor
        let assistAtRest = sim.brain.totalAssistDistance
        let sceneBeforeIdle = sim.brain.scene(at: sim.time)
        XCTAssertFalse(sceneBeforeIdle.isEmpty)

        // No events for a second: nothing moves, no further displacement.
        sim.idle(1.0)
        XCTAssertEqual(sim.cursor, restingCursor)
        XCTAssertEqual(sim.brain.totalAssistDistance, assistAtRest, accuracy: 0.0001)

        // Zero-delta events while stationary must not steer either.
        for _ in 0..<30 {
            let out = sim.step(.zero, dt: 1.0 / 120.0, targets: [target])
            XCTAssertEqual(out.assistStrength, 0, accuracy: 0.0001)
        }
        XCTAssertEqual(sim.cursor, restingCursor)
        XCTAssertEqual(sim.brain.totalAssistDistance, assistAtRest, accuracy: 0.0001)

        let config = sim.brain.config
        let faded = sim.brain.scene(at: sim.time + config.hintHoldTime + config.hintFadeTime + 0.05)
        XCTAssertTrue(faded.isEmpty)
    }

    func testSlightlyOffCentreFlickIsGuidedTowardTarget() {
        // Target 318pt straight ahead, like the end-to-end panel. A 250pt hand
        // flick aimed 8 degrees off would end 48pt short/below the button.
        let start = CGPoint(x: 500, y: 650)
        let target = button(420, 310, 160, 44) // centre (500, 332)
        let toTarget = unit(start, target.center) // straight up
        let handDirection = rotated(toTarget, degrees: 8.0) // aim 8 degrees off

        var assisted = Simulator(start: start)
        let handDistance = 250.0
        assisted.flick(direction: handDirection, distance: handDistance, duration: 0.28, targets: [target])
        let rawEndpoint = CGPoint(x: start.x + handDirection.dx * handDistance, y: start.y + handDirection.dy * handDistance)

        XCTAssertGreaterThan(assisted.brain.totalAssistDistance, 50, "Expected meaningful guidance")
        let rawMiss = distanceToRect(rawEndpoint, target.rect)
        let assistedMiss = distanceToRect(assisted.cursor, target.rect)
        XCTAssertGreaterThan(rawMiss, 35, "Sanity: the unassisted flick should miss")
        XCTAssertLessThan(assistedMiss, rawMiss * 0.4, "Guidance should pull the cursor much closer to the target")

        // Diagnostics for tuning; harmless in normal test output.
        let rawCenter = hypot(rawEndpoint.x - target.center.x, rawEndpoint.y - target.center.y)
        let assistedCenter = hypot(assisted.cursor.x - target.center.x, assisted.cursor.y - target.center.y)
        print(String(format: "assist: total=%.1f rawMiss=%.1f assistedMiss=%.1f rawToCenter=%.1f assistedToCenter=%.1f cursor=(%.1f,%.1f) rect=%@", assisted.brain.totalAssistDistance, rawMiss, assistedMiss, rawCenter, assistedCenter, assisted.cursor.x, assisted.cursor.y, NSStringFromRect(target.rect)))
    }

    func testPerpendicularMovementTowardOtherTargetIsNotAssisted() {
        let target = button(450, 120, 120, 34) // straight ahead (up)
        var sim = Simulator(start: CGPoint(x: 500, y: 500))
        let outputs = sim.flick(direction: CGVector(dx: 1, dy: 0), distance: 120, targets: [target])
        XCTAssertTrue(outputs.allSatisfy { $0.assistStrength == 0 }, "Moving perpendicular to a target must not steer toward it")
        XCTAssertEqual(sim.brain.totalAssistDistance, 0, accuracy: 0.0001)
        XCTAssertEqual(sim.cursor.x, 620, accuracy: 0.01)
        XCTAssertEqual(sim.cursor.y, 500, accuracy: 0.01)
    }

    func testCandidatesBeyondAssistAngleGetNoSteering() {
        // Target straight up; move up-right at roughly 40 degrees off. It stays
        // out of candidate range for the whole short flick, so no steering.
        let target = button(440, 100, 120, 40) // centre (500, 120)
        var sim = Simulator(start: CGPoint(x: 500, y: 420))
        let direction = rotated(CGVector(dx: 0, dy: -1), degrees: 40)
        let outputs = sim.flick(direction: direction, distance: 90, duration: 0.14, targets: [target])
        XCTAssertTrue(outputs.allSatisfy { $0.assistStrength == 0 })
        XCTAssertEqual(sim.brain.totalAssistDistance, 0, accuracy: 0.0001)
        XCTAssertTrue(outputs.allSatisfy { $0.phase == .idle })
        XCTAssertTrue(sim.brain.scene(at: sim.time).isEmpty)
    }

    func testBypassDisablesGuidance() {
        let target = button(1100, 483, 100, 34)
        var sim = Simulator(start: CGPoint(x: 500, y: 500))
        let outputs = sim.flick(direction: CGVector(dx: 1, dy: 0), distance: 200, targets: [target], bypass: true)
        XCTAssertTrue(outputs.allSatisfy { $0.assistStrength == 0 })
        XCTAssertEqual(sim.brain.totalAssistDistance, 0, accuracy: 0.0001)
        XCTAssertEqual(sim.cursor.x, 700, accuracy: 0.01)
        XCTAssertTrue(sim.brain.scene(at: sim.time).isEmpty)
    }

    func testFreeAimSettingPersistsAcrossResetAndTurnsOff() {
        let target = button(680, 483, 120, 34)
        var sim = Simulator(start: CGPoint(x: 500, y: 500))
        sim.brain.setBypass(true)
        sim.brain.reset(time: sim.time + 0.05, position: sim.cursor)
        let bypassed = sim.flick(direction: CGVector(dx: 1, dy: 0), distance: 200, targets: [target], bypass: true)
        XCTAssertTrue(bypassed.allSatisfy { $0.assistStrength == 0 })
        XCTAssertEqual(sim.cursor.x, 700, accuracy: 0.01)

        sim.brain.setBypass(false)
        sim.brain.reset(time: sim.time + 0.1, position: CGPoint(x: 500, y: 500))
        let guided = sim.flick(direction: CGVector(dx: 1, dy: 0), distance: 200, targets: [target])
        XCTAssertGreaterThan(sim.brain.totalAssistDistance, 0)
        XCTAssertTrue(guided.contains { $0.assistStrength > 0 })
    }

    func testGuidanceStopsInsideTargetAndLeavingIsOneToOne() {
        let target = button(680, 483, 120, 34) // centre (740, 500), 180pt ahead
        var sim = Simulator(start: CGPoint(x: 500, y: 500))
        var reached = false
        for _ in 0..<60 {
            sim.step(CGVector(dx: 4, dy: 0), dt: 1.0 / 120.0, targets: [target])
            if target.rect.contains(sim.cursor) {
                reached = true
                break
            }
        }
        XCTAssertTrue(reached, "A steady move at the target should reach it")

        // Inside the target nothing is steering: warpTo is nil and travel is 1:1.
        let insideStart = sim.cursor
        let insideOut = sim.step(CGVector(dx: 2, dy: 0), dt: 1.0 / 120.0, targets: [target])
        XCTAssertEqual(insideOut.assistStrength, 0, accuracy: 0.0001)
        XCTAssertEqual(sim.cursor.x, insideStart.x + 2, accuracy: 0.01)

        // Now leave downward, away from the target. No pull back, no latch.
        let leavingStart = sim.cursor
        var leavingSteps: [BrainOutput] = []
        for _ in 0..<12 {
            leavingSteps.append(sim.step(CGVector(dx: 0, dy: 4), dt: 1.0 / 120.0, targets: [target]))
        }
        XCTAssertTrue(leavingSteps.allSatisfy { $0.assistStrength == 0 }, "Leaving a target must be unassisted")
        XCTAssertEqual(sim.cursor.x, leavingStart.x, accuracy: 0.01)
        XCTAssertEqual(sim.cursor.y, leavingStart.y + 48, accuracy: 0.01)
        XCTAssertFalse(target.rect.contains(sim.cursor))
    }

    func testButtonAndDragResetGuidance() {
        let target = button(680, 483, 120, 34)
        var sim = Simulator(start: CGPoint(x: 500, y: 500))
        // Build up some steering first.
        for _ in 0..<20 {
            sim.step(CGVector(dx: 4, dy: 0), dt: 1.0 / 120.0, targets: [target])
        }
        XCTAssertGreaterThan(sim.brain.totalAssistDistance, 0)

        sim.time += 1.0 / 120.0
        let buttonOut = sim.brain.handleButton(time: sim.time, bypass: false)
        XCTAssertEqual(buttonOut.assistStrength, 0, accuracy: 0.0001)
        XCTAssertEqual(buttonOut.phase, .idle)
        XCTAssertTrue(sim.brain.scene(at: sim.time).isEmpty)

        let dragStart = sim.brain.cursor
        let dragOut = sim.brain.handleDrag(time: sim.time + 0.01, handDelta: CGVector(dx: 10, dy: 5))
        XCTAssertEqual(dragOut.assistStrength, 0, accuracy: 0.0001)
        XCTAssertEqual(dragOut.phase, .idle)
        XCTAssertEqual(dragOut.position.x, dragStart.x + 10, accuracy: 0.01)
        XCTAssertEqual(dragOut.position.y, dragStart.y + 5, accuracy: 0.01)
        XCTAssertTrue(sim.brain.scene(at: sim.time + 0.01).isEmpty)
    }

    // MARK: - Smoothness and stability

    func testSteeringRampsSmoothlyInsteadOfPulsing() {
        let target = button(1400, 483, 100, 34)
        var sim = Simulator(config: SnapConfig(maxRange: 1400), start: CGPoint(x: 500, y: 500))
        let dt = 1.0 / 120.0
        let handStep = 400.0 * dt
        var steps: [CGFloat] = []
        for _ in 0..<60 {
            sim.step(CGVector(dx: handStep, dy: 0), dt: dt, targets: [target])
            steps.append(sim.lastAssistStep)
        }
        let steady = steps[55...59].reduce(CGFloat.zero, +) / 5
        XCTAssertGreaterThan(steady, 1.4)
        let firstAssist = steps.first(where: { $0 > 0 }) ?? 0
        XCTAssertGreaterThan(firstAssist, 0.01)
        XCTAssertLessThan(firstAssist, steady * 0.5, "Steering should fade in, not jump to full strength")
        var maxJump: CGFloat = 0
        for index in 1..<steps.count {
            maxJump = max(maxJump, abs(steps[index] - steps[index - 1]))
        }
        XCTAssertLessThan(maxJump, steady * 0.35, "Per-report steering should ramp, not pulse")
        XCTAssertLessThan(sim.maxWarpOffset, steady * 1.2)
    }

    func testPrimaryTargetHysteresisPreventsFlipFlop() {
        let left = button(340, 100, 120, 40, title: "Left")
        let right = button(540, 100, 120, 40, title: "Right")
        var sim = Simulator(start: CGPoint(x: 500, y: 500))
        let dt = 1.0 / 120.0
        let distancePerStep = CGFloat(360.0 * dt)
        func stepTowards(angleFromUp degrees: Double) -> String? {
            let radians = degrees * .pi / 180.0
            let direction = CGVector(dx: sin(radians), dy: -cos(radians))
            sim.step(CGVector(dx: direction.dx * distancePerStep, dy: direction.dy * distancePerStep), dt: dt, targets: [left, right])
            return sim.brain.scene(at: sim.time).entries.first?.target.title
        }

        // Alternate small tilts either side of straight up, 100ms per side so
        // the smoothed hand velocity fully follows each side. The raw best
        // target flips; hysteresis should keep the primary steady.
        var observed: [String] = []
        for block in 0..<5 {
            let tilt = block % 2 == 0 ? 1.5 : -1.5
            for _ in 0..<12 {
                if let title = stepTowards(angleFromUp: tilt) {
                    observed.append(title)
                }
            }
        }
        XCTAssertFalse(observed.isEmpty)
        XCTAssertEqual(Set(observed).count, 1, "Primary target flip-flopped: \(Set(observed))")

        // A decisive turn toward the other target does switch the primary.
        let initial = observed[0]
        let goal = initial == "Right" ? left : right
        let goalAngle = atan2(Double(goal.center.x - sim.cursor.x), Double(sim.cursor.y - goal.center.y)) * 180.0 / .pi
        var lastTitle: String?
        for _ in 0..<24 {
            if let title = stepTowards(angleFromUp: goalAngle) {
                lastTitle = title
            }
        }
        XCTAssertEqual(lastTitle, initial == "Right" ? "Left" : "Right")
    }

    // MARK: - Text blocks, Dock and menus

    func testControlsOutrankTextBlocksAtTheSameAlignment() {
        let text = Target(rect: CGRect(x: 800, y: 470, width: 120, height: 60), role: "AXStaticText", title: "Paragraph")
        let control = button(800, 485, 60, 30, title: "Button")
        let ranked = CursorBrain.rank(
            targets: [text, control],
            cursor: CGPoint(x: 500, y: 500),
            velocity: CGVector(dx: 500, dy: 0),
            speed: 500,
            config: .balanced
        )
        XCTAssertEqual(ranked.count, 2)
        XCTAssertEqual(ranked[0].target.role, "AXButton")
        XCTAssertEqual(ranked[1].target.role, "AXStaticText")
        XCTAssertEqual(ranked[1].score - ranked[0].score, SnapConfig.balanced.textScorePenaltyDegrees, accuracy: 0.001)
    }

    func testTextBlocksSteerMoreGentlyThanControls() {
        let rect = CGRect(x: 800, y: 470, width: 160, height: 60)
        let control = Target(rect: rect, role: "AXButton", title: "Button")
        let text = Target(rect: rect, role: "AXStaticText", title: "Paragraph")

        func run(_ target: Target) -> (assist: Double, lastStrength: Double, finalCursor: CGPoint) {
            var sim = Simulator(start: CGPoint(x: 500, y: 500))
            var last: BrainOutput?
            for _ in 0..<36 {
                last = sim.step(CGVector(dx: 400.0 / 120.0, dy: 0), dt: 1.0 / 120.0, targets: [target])
            }
            return (sim.brain.totalAssistDistance, last?.assistStrength ?? 0, sim.brain.cursor)
        }

        let controlRun = run(control)
        let textRun = run(text)
        XCTAssertGreaterThan(controlRun.assist, 40)
        XCTAssertGreaterThan(textRun.assist, 15)
        XCTAssertLessThan(textRun.assist, controlRun.assist * 0.7)
        XCTAssertEqual(controlRun.lastStrength, 1, accuracy: 0.01)
        XCTAssertEqual(textRun.lastStrength, SnapConfig.balanced.textAssistStrength, accuracy: 0.02)
        XCTAssertLessThan(textRun.finalCursor.x, controlRun.finalCursor.x)
    }

    func testDockIconsAndMenuBarItemsAreOrdinaryTargets() {
        let dockIcon = Target(rect: CGRect(x: 850, y: 1345, width: 69, height: 85), role: "AXDockItem", title: "Strawberry")
        let menuItem = Target(rect: CGRect(x: 44, y: 0, width: 93, height: 30), role: "AXMenuBarItem", title: "File")
        XCTAssertFalse(CursorBrain.isTextRole(dockIcon.role))
        XCTAssertFalse(CursorBrain.isTextRole(menuItem.role))

        // A Dock icon below the cursor should attract a downward movement at
        // full control strength, not the gentler text strength.
        var sim = Simulator(start: CGPoint(x: 884, y: 1200))
        var last: BrainOutput?
        for _ in 0..<24 {
            last = sim.step(CGVector(dx: 0, dy: 200.0 / 120.0), dt: 1.0 / 120.0, targets: [dockIcon])
        }
        XCTAssertEqual(last?.assistStrength ?? 0, 1, accuracy: 0.02)
        XCTAssertGreaterThan(sim.brain.totalAssistDistance, 10)
    }

    // MARK: - Overlay scene

    func testSceneShowsFanAndFadesAfterMovementStops() {
        let target = button(800, 300, 100, 34)
        var sim = Simulator(start: CGPoint(x: 350, y: 317), startTime: 10)
        for _ in 0..<60 {
            sim.step(CGVector(dx: 200.0 / 120.0, dy: 0), dt: 1.0 / 120.0, targets: [target])
        }
        let lastTime = sim.time
        let aiming = sim.brain.scene(at: lastTime)
        XCTAssertEqual(aiming.phase, .aiming)
        XCTAssertFalse(aiming.entries.isEmpty)
        XCTAssertEqual(aiming.opacity, 1, accuracy: 0.001)
        XCTAssertTrue(aiming.entries[0].isPrimary)
        XCTAssertNotNil(aiming.highlight)
        XCTAssertEqual(aiming.cursor, sim.brain.cursor)

        let config = sim.brain.config
        let midFade = sim.brain.scene(at: lastTime + config.hintHoldTime + config.hintFadeTime * 0.5)
        XCTAssertEqual(midFade.opacity, 0.5, accuracy: 0.01)
        let ended = sim.brain.scene(at: lastTime + config.hintHoldTime + config.hintFadeTime + 0.02)
        XCTAssertTrue(ended.isEmpty)
    }

    func testCurveStartsAtCursorAndEndsAtTarget() {
        let start = CGPoint(x: 500, y: 500)
        let end = CGPoint(x: 700, y: 300)
        let curve = OverlayGeometry.curve(from: start, to: end, rank: 0, primary: true)
        XCTAssertEqual(curve.start, start)
        XCTAssertEqual(curve.end, end)
        let midPoint = CGPoint(x: (curve.control1.x + curve.control2.x) / 2, y: (curve.control1.y + curve.control2.y) / 2)
        let chordMid = CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
        XCTAssertGreaterThan(abs(midPoint.y - chordMid.y), 1)
        let cross = (end.x - start.x) * (midPoint.y - start.y) - (end.y - start.y) * (midPoint.x - start.x)
        XCTAssertNotEqual(cross, 0)
    }

    func testResetClearsCandidatesAndSteering() {
        let target = button(680, 483, 120, 34)
        var sim = Simulator(start: CGPoint(x: 500, y: 500))
        for _ in 0..<20 {
            sim.step(CGVector(dx: 4, dy: 0), dt: 1.0 / 120.0, targets: [target])
        }
        XCTAssertGreaterThan(sim.brain.totalAssistDistance, 0)
        sim.brain.reset(time: sim.time + 0.1, position: sim.cursor)
        XCTAssertTrue(sim.brain.scene(at: sim.time + 0.1).isEmpty)
        let before = sim.brain.cursor
        let out = sim.brain.handleMove(time: sim.time + 0.11, handDelta: CGVector(dx: 1, dy: 0), bypass: false, targets: [target])
        XCTAssertEqual(out.assistStrength, 0, accuracy: 0.0001)
        XCTAssertEqual(out.position.x, before.x + 1, accuracy: 0.01)
        XCTAssertEqual(out.position.y, before.y, accuracy: 0.01)
    }
}
