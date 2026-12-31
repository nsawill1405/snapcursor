import AppKit
import ApplicationServices
import CoreGraphics
import SnapCore

/// Wires the event tap, the AX scanner, the prediction brain and the overlay
/// together. Everything here runs on the main thread.
///
/// While enabled, SnapCursor takes pointer control: the mouse is disassociated
/// from the cursor (`CGAssociateMouseAndMouseCursorPosition(false)`), hardware
/// deltas are read from the event tap, the brain turns them into a guided
/// cursor position, and that position is written back with
/// `CGWarpMouseCursorPosition` plus a replacement event. The cursor therefore
/// makes exactly one smooth move per report.
final class EngineController {
    private(set) var config: SnapConfig
    private(set) var enabled = true
    private(set) var freeAim = false
    private(set) var showHints = false
    private(set) var lastScanOutcome: ScanOutcome?
    private(set) var tapStatus: String = "not started"
    /// Counts mouseMoved events handled by the brain. The end-to-end test uses
    /// it to pace synthetic events one at a time.
    private(set) var processedMoveCount: UInt64 = 0

    var onStateChange: (() -> Void)?
    /// Total steering displacement applied so far, for diagnostics and tests.
    var assistDistance: Double { brain.totalAssistDistance }

    private var brain: CursorBrain
    private let overlay = OverlayController()
    private let scanner = TargetScanner()
    private var eventTap: EventTap?
    private var ticker: DispatchSourceTimer?
    private var targets: [Target] = []
    private var lastScanStart: Double = -1_000_000
    private var lastScanPoint: CGPoint = .zero
    private var pendingScanAt: Double?
    private var scanCount = 0
    private var lastLoggedScanSignature = ""
    private var lastOverlayScene: OverlayScene = .empty
    private var workspaceObserver: NSObjectProtocol?
    private var screenObserver: NSObjectProtocol?
    private var screenBounds: [CGRect] = []
    private var started = false
    private var targetsInvalidatedAt: Double = -1
    private var tapDisableCount = 0
    private var lastLoggedAssistBucket = 0
    private var optionTapDetector = OptionTapDetector()
    private var swallowedHintKeyUp = false
    private let sliceFollowUpDelay: Double = 0.016
    private let backgroundRefreshNormal: Double = 1.2
    private let backgroundRefreshHeavy: Double = 2.4
    private let backgroundSliceDelay: Double = 0.12

    // Virtual cursor state.
    private var cursorControlled = false
    /// Warp displacements written to the cursor that the window server may
    /// fold into the deltas of the next hardware report. Each entry is removed
    /// (and subtracted) from the first report whose timestamp is at or after
    /// the warp.
    private var pendingWarps: [(time: UInt64, delta: CGVector)] = []

    init(strength: Strength = .balanced) {
        let initial = strength.config
        config = initial
        brain = CursorBrain(config: initial)
        refreshScreenBounds()
    }

    deinit {
        if cursorControlled {
            CGAssociateMouseAndMouseCursorPosition(1)
        }
        if let workspaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(workspaceObserver)
        }
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
        }
        ticker?.cancel()
    }

    // MARK: - Lifecycle

    @discardableResult
    func start() -> Bool {
        guard !started else { return tapStatus == "active" }
        started = true

        let tap = EventTap { [weak self] type, event in
            self?.handleTap(type: type, event: event)
        }
        tap.onTapDisabled = { [weak self] type in
            self?.handleTapDisabled(type)
        }
        if tap.start() {
            eventTap = tap
            tapStatus = "active"
        } else {
            tapStatus = "failed"
            Log.warn("Event tap creation failed. AXTrusted=\(AXIsProcessTrusted()) listen=\(CGPreflightListenEventAccess()) post=\(CGPreflightPostEventAccess())")
        }
        startTicker()
        observeWorkspace()
        observeScreens()
        refreshScreenBounds()

        if enabled && tapStatus == "active" {
            beginCursorControl()
        }
        let cursor = cursorControlled ? brain.cursor : currentCursor()
        lastScanPoint = cursor
        requestScan(near: cursor, now: MonoClock.now())
        let screens = NSScreen.screens.map { NSStringFromRect($0.frame) }.joined(separator: " | ")
        Log.info("Engine starting: tap=\(tapStatus) enabled=\(enabled) cursorControl=\(cursorControlled) AXTrusted=\(AXIsProcessTrusted()) screens=[\(screens)]")
        return tapStatus == "active"
    }

    func stop() {
        endCursorControl()
        eventTap?.stop()
        eventTap = nil
        ticker?.cancel()
        ticker = nil
        if let workspaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(workspaceObserver)
            self.workspaceObserver = nil
        }
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
            self.screenObserver = nil
        }
        overlay.apply(.empty)
        lastOverlayScene = .empty
        started = false
        tapStatus = "stopped"
    }

    private func startTicker() {
        ticker?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + .milliseconds(16), repeating: .milliseconds(16), leeway: .milliseconds(2))
        timer.setEventHandler { [weak self] in
            self?.tick()
        }
        timer.resume()
        ticker = timer
    }

    private func observeWorkspace() {
        guard workspaceObserver == nil else { return }
        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.frontmostAppChanged()
        }
    }

    private func observeScreens() {
        guard screenObserver == nil else { return }
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.refreshScreenBounds()
            self?.scanner.invalidateCache()
        }
    }

    private func refreshScreenBounds() {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else {
            screenBounds = []
            return
        }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &ids, &count) == .success else {
            screenBounds = []
            return
        }
        screenBounds = ids.prefix(Int(count)).map { CGDisplayBounds($0) }
    }

    private func handleTapDisabled(_ type: CGEventType) {
        tapDisableCount += 1
        Log.warn("Event tap was disabled (type \(type.rawValue)); re-enabled, count=\(tapDisableCount)")
        onStateChange?()
    }

    private func frontmostAppChanged() {
        let now = MonoClock.now()
        brain.reset(time: now, position: cursorControlled ? brain.cursor : currentCursor())
        // Never steer toward the previous app's buttons while the new app is
        // being scanned, and ignore any scan that began before the switch.
        targets = []
        lastScanOutcome = nil
        targetsInvalidatedAt = now
        scanner.invalidateCache()
        pendingScanAt = now + 0.02
        refreshOverlay(now: now, force: true)
        onStateChange?()
    }

    // MARK: - Cursor control

    private func beginCursorControl() {
        guard !cursorControlled else { return }
        let location = currentCursor()
        pendingWarps.removeAll()
        brain.reset(time: MonoClock.now(), position: location)
        let error = CGAssociateMouseAndMouseCursorPosition(0)
        guard error == .success else {
            Log.warn("Could not disassociate mouse from cursor (error \(error.rawValue))")
            return
        }
        cursorControlled = true
        Log.info("Cursor control started at (\(Int(location.x)),\(Int(location.y)))")
    }

    private func endCursorControl() {
        guard cursorControlled else { return }
        cursorControlled = false
        pendingWarps.removeAll()
        CGAssociateMouseAndMouseCursorPosition(1)
        Log.info("Cursor control released")
    }

    /// Raw hardware delta for this report, with any warp displacements that
    /// the window server folded into the event's deltas removed.
    private func physicalHandDelta(from event: CGEvent) -> CGVector {
        var dx = Double(event.getIntegerValueField(.mouseEventDeltaX))
        var dy = Double(event.getIntegerValueField(.mouseEventDeltaY))
        if pendingWarps.isEmpty {
            return CGVector(dx: dx, dy: dy)
        }
        let eventTime = event.timestamp
        var remaining: [(time: UInt64, delta: CGVector)] = []
        for warp in pendingWarps {
            if warp.time <= eventTime {
                dx -= warp.delta.dx
                dy -= warp.delta.dy
            } else {
                remaining.append(warp)
            }
        }
        pendingWarps = remaining
        return CGVector(dx: dx, dy: dy)
    }

    /// Moves the real cursor to `new`, records the warp so its delta can be
    /// compensated out of the next hardware report, and returns an event copy
    /// that tells apps where the cursor actually went.
    private func moveCursor(from old: CGPoint, to new: CGPoint, event: CGEvent) -> CGEvent? {
        let warpDelta = CGVector(dx: new.x - old.x, dy: new.y - old.y)
        CGWarpMouseCursorPosition(new)
        let warpTime = DispatchTime.now().uptimeNanoseconds
        pendingWarps.append((time: warpTime, delta: warpDelta))
        guard let copy = event.copy() else { return nil }
        copy.location = new
        copy.setIntegerValueField(.mouseEventDeltaX, value: Int64(warpDelta.dx.rounded()))
        copy.setIntegerValueField(.mouseEventDeltaY, value: Int64(warpDelta.dy.rounded()))
        return copy
    }

    private func eventAtCursor(_ event: CGEvent) -> CGEvent? {
        guard let copy = event.copy() else { return nil }
        copy.location = brain.cursor
        return copy
    }

    private func clampToScreens(_ point: CGPoint) -> CGPoint {
        if screenBounds.isEmpty { return point }
        for rect in screenBounds where rect.contains(point) {
            return point
        }
        var best = point
        var bestDistance = CGFloat.greatestFiniteMagnitude
        for rect in screenBounds {
            let clamped = CGPoint(
                x: min(max(point.x, rect.minX), rect.maxX),
                y: min(max(point.y, rect.minY), rect.maxY)
            )
            let distance = hypot(clamped.x - point.x, clamped.y - point.y)
            if distance < bestDistance {
                bestDistance = distance
                best = clamped
            }
        }
        return best
    }

    // MARK: - Settings

    func setEnabled(_ value: Bool) {
        guard enabled != value else { return }
        enabled = value
        let now = MonoClock.now()
        if value {
            beginCursorControl()
            pendingScanAt = nil
            requestScan(near: cursorControlled ? brain.cursor : currentCursor(), now: now)
            Log.info("Enabled")
        } else {
            endCursorControl()
            brain.reset(time: now, position: currentCursor())
            optionTapDetector.reset()
            scanner.invalidateCache()
            pendingScanAt = nil
            refreshOverlay(now: now, force: true)
            Log.info("Paused")
        }
        onStateChange?()
    }

    func setFreeAim(_ value: Bool) {
        guard freeAim != value else { return }
        freeAim = value
        brain.setBypass(value)
        refreshOverlay(now: MonoClock.now(), force: true)
        Log.info("Free aim \(value ? "on" : "off")")
        onStateChange?()
    }

    func setStrength(_ strength: Strength) {
        config = strength.config
        brain.updateConfig(config)
        if enabled {
            let due = MonoClock.now() + 0.02
            pendingScanAt = min(pendingScanAt ?? .greatestFiniteMagnitude, due)
        }
        Log.info("Strength -> \(strength.rawValue)")
    }

    func setShowHints(_ value: Bool) {
        guard showHints != value else { return }
        showHints = value
        if value && freeAim {
            // Hints only make sense while guidance is active, so turning them
            // on resumes guidance if free aim was left enabled.
            setFreeAim(false)
        }
        refreshOverlay(now: MonoClock.now(), force: true)
        Log.info("Hints \(value ? "on" : "off")")
        onStateChange?()
    }

    // MARK: - Events

    /// Returns a replacement event when the cursor moved, or nil to pass the
    /// original event through untouched.
    private func handleTap(type: CGEventType, event: CGEvent) -> CGEvent? {
        let now = Double(event.timestamp) * 1e-9

        switch type {
        case .flagsChanged:
            handleFlagsChanged(event, now: now)
            return nil

        case .keyDown:
            let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
            // Option emits flagsChanged; a keyDown for Option itself must not
            // count as another key cancelling the tap.
            if keyCode != 58 && keyCode != 61 {
                optionTapDetector.noteOtherInput()
            }
            if HintShortcut.matches(keyCode: keyCode, flags: event.flags) {
                guard enabled else { return nil }
                swallowedHintKeyUp = true
                if event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
                    setShowHints(!showHints)
                }
                return nil
            }
            return nil

        case .keyUp:
            if swallowedHintKeyUp && event.getIntegerValueField(.keyboardEventKeycode) == HintShortcut.keyCode {
                swallowedHintKeyUp = false
                return nil
            }
            return nil

        case .mouseMoved:
            guard enabled, cursorControlled else { return nil }
            let handDelta = physicalHandDelta(from: event)
            let oldPosition = brain.cursor
            let output = brain.handleMove(time: now, handDelta: handDelta, bypass: freeAim, targets: targets)
            // The window server stores cursor positions as integer points and
            // truncates fractional warps, so quantise here. That also keeps
            // warp deltas (which the OS adds to the next report's deltas) on
            // the same integer grid as hardware deltas.
            let rounded = CGPoint(x: output.position.x.rounded(), y: output.position.y.rounded())
            let newPosition = clampToScreens(rounded)
            if newPosition != output.position {
                brain.setCursorPosition(newPosition)
            }
            let replacement = moveCursor(from: oldPosition, to: newPosition, event: event)
            handleScanTriggers(point: newPosition, now: now)
            refreshOverlay(now: now)
            processedMoveCount &+= 1
            return replacement

        case .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            optionTapDetector.noteOtherInput()
            guard enabled, cursorControlled else { return nil }
            let handDelta = physicalHandDelta(from: event)
            let oldPosition = brain.cursor
            _ = brain.handleDrag(time: now, handDelta: handDelta)
            let rounded = CGPoint(x: brain.cursor.x.rounded(), y: brain.cursor.y.rounded())
            let newPosition = clampToScreens(rounded)
            if newPosition != brain.cursor {
                brain.setCursorPosition(newPosition)
            }
            let replacement = moveCursor(from: oldPosition, to: newPosition, event: event)
            refreshOverlay(now: now, force: true)
            scanner.invalidateCache()
            scheduleRescan(after: 0.2)
            return replacement

        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            optionTapDetector.noteOtherInput()
            guard enabled else { return nil }
            _ = brain.handleButton(time: now, bypass: freeAim)
            refreshOverlay(now: now, force: true)
            scanner.invalidateCache()
            scheduleRescan(after: 0.30)
            return cursorControlled ? eventAtCursor(event) : nil

        case .leftMouseUp, .rightMouseUp, .otherMouseUp:
            guard enabled else { return nil }
            scanner.invalidateCache()
            scheduleRescan(after: 0.20)
            return cursorControlled ? eventAtCursor(event) : nil

        case .scrollWheel:
            optionTapDetector.noteOtherInput()
            guard enabled else { return nil }
            scanner.invalidateCache()
            scheduleRescan(after: 0.12)
            return cursorControlled ? eventAtCursor(event) : nil

        default:
            return nil
        }
    }

    /// Option is the free-aim toggle: a clean tap flips it, while Option used
    /// as a modifier (held with another key, click, drag or scroll) is ignored.
    private func handleFlagsChanged(_ event: CGEvent, now: Double) {
        guard enabled else {
            optionTapDetector.reset()
            return
        }
        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        let isOptionKey = keyCode == 58 || keyCode == 61
        let optionDown = event.flags.contains(.maskAlternate)
        let otherModifiers = OptionTapDetector.hasConflictingModifiers(event.flags)
        let mouseButtonsDown = NSEvent.pressedMouseButtons != 0
        let completedTap = optionTapDetector.flagChanged(
            optionDown: optionDown,
            otherModifiers: otherModifiers,
            mouseButtonsDown: mouseButtonsDown,
            at: now
        )
        // Non-Option modifier changes still need to mark an in-progress hold
        // as contaminated, so feed them too (they can only return true when
        // Option goes from down to up).
        if completedTap && isOptionKey {
            setFreeAim(!freeAim)
        }
    }

    private func tick() {
        let now = MonoClock.now()
        brain.tick(now)
        let bucket = Int(assistDistance / 100)
        if bucket > lastLoggedAssistBucket {
            lastLoggedAssistBucket = bucket
            Log.info(String(format: "ASSIST total=%.0fpt", assistDistance))
        }
        if enabled, let pending = pendingScanAt, now >= pending {
            if scanner.isBusy {
                pendingScanAt = now + sliceFollowUpDelay
            } else {
                pendingScanAt = nil
                requestScan(near: cursorControlled ? brain.cursor : currentCursor(), now: now)
            }
        }
        refreshOverlay(now: now)
    }

    private func scheduleRescan(after delay: Double) {
        pendingScanAt = MonoClock.now() + delay
    }

    private func refreshOverlay(now: Double, force: Bool = false) {
        let scene = (enabled && showHints) ? brain.scene(at: now) : .empty
        if force || scene != lastOverlayScene {
            lastOverlayScene = scene
            overlay.apply(scene)
        }
    }

    private func currentCursor() -> CGPoint {
        CGEvent(source: nil)?.location ?? brain.cursor
    }

    // MARK: - Target scanning

    private func handleScanTriggers(point: CGPoint, now: Double) {
        guard enabled else { return }
        if scanner.isBusy {
            // Remember that the pointer moved while a scan was running so a
            // fresh request starts as soon as this one finishes.
            let due = now + sliceFollowUpDelay
            pendingScanAt = min(pendingScanAt ?? .greatestFiniteMagnitude, due)
            return
        }
        let age = now - lastScanStart
        if age < 0 { return }
        let moved = hypot(point.x - lastScanPoint.x, point.y - lastScanPoint.y)
        if moved > 110 && age > 0.12 {
            requestScan(near: point, now: now)
        }
    }

    private func requestScan(near point: CGPoint, now: Double) {
        guard enabled, !scanner.isBusy else { return }
        lastScanStart = now
        lastScanPoint = point
        let accepted = scanner.requestScan(near: point, config: config, startedAt: now) { [weak self] outcome in
            self?.handleScanOutcome(outcome)
        }
        if !accepted {
            lastScanStart = -1_000_000
        }
    }

    private func handleScanOutcome(_ outcome: ScanOutcome) {
        if outcome.startedAt < targetsInvalidatedAt {
            // Started before an app switch, so it describes the old app.
            return
        }
        if let error = outcome.error {
            Log.warn("Scan failed: \(error)")
            onStateChange?()
            scheduleScan(noLaterThan: MonoClock.now() + 0.4)
            return
        }

        targets = outcome.targets
        lastScanOutcome = outcome
        scanCount += 1

        let now = MonoClock.now()
        if outcome.hasMore {
            if outcome.refreshing {
                // Keep serving the previous snapshot while the refresh spread
                // out in small background slices.
                scheduleScan(noLaterThan: now + backgroundSliceDelay)
            } else if enabled {
                // First walk: continue immediately so targets appear quickly.
                requestScan(near: cursorControlled ? brain.cursor : currentCursor(), now: now)
            }
        } else {
            let isHeavy = outcome.scanTotalMs > 250
            scheduleScan(noLaterThan: now + (isHeavy ? backgroundRefreshHeavy : backgroundRefreshNormal))
        }

        let signature = "\(outcome.appName ?? "?")|\(outcome.targets.count)|\(outcome.truncated)|\(outcome.fromCache)"
        if scanCount <= 4 || (!outcome.hasMore && signature != lastLoggedScanSignature) || scanCount % 30 == 0 {
            lastLoggedScanSignature = signature
            Log.info(String(
                format: "SCAN #%d app=%@ hover=%@ targets=%d visited=%d ms=%.0f totalMs=%.0f cache=%@ more=%@ truncated=%@ error=%@",
                scanCount,
                outcome.appName ?? "?",
                outcome.hoveredRole ?? "?",
                outcome.targets.count,
                outcome.nodesVisited,
                outcome.durationMs,
                outcome.scanTotalMs,
                outcome.fromCache ? "yes" : "no",
                outcome.hasMore ? "yes" : "no",
                outcome.truncated ? "yes" : "no",
                outcome.error ?? "none"
            ))
        }
        if !outcome.hasMore || scanCount <= 2 {
            onStateChange?()
        }
    }

    /// Schedules the next scan without pushing back an earlier pending one
    /// (for example a click-triggered invalidation scheduled during a slice).
    private func scheduleScan(noLaterThan due: Double) {
        if let pending = pendingScanAt {
            pendingScanAt = min(pending, due)
        } else {
            pendingScanAt = due
        }
    }
}
