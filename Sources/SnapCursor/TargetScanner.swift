import AppKit
import ApplicationServices
import SnapCore

struct ScanOutcome {
    let targets: [Target]
    let startedAt: Double
    let durationMs: Double
    let nodesVisited: Int
    let truncated: Bool
    let appName: String?
    let hoveredRole: String?
    let error: String?
    let fromCache: Bool
    let hasMore: Bool
    let refreshing: Bool
    let scanTotalMs: Double

    init(
        targets: [Target],
        startedAt: Double,
        durationMs: Double,
        nodesVisited: Int,
        truncated: Bool,
        appName: String?,
        hoveredRole: String?,
        error: String?,
        fromCache: Bool = false,
        hasMore: Bool = false,
        refreshing: Bool = false,
        scanTotalMs: Double = 0
    ) {
        self.targets = targets
        self.startedAt = startedAt
        self.durationMs = durationMs
        self.nodesVisited = nodesVisited
        self.truncated = truncated
        self.appName = appName
        self.hoveredRole = hoveredRole
        self.error = error
        self.fromCache = fromCache
        self.hasMore = hasMore
        self.refreshing = refreshing
        self.scanTotalMs = scanTotalMs
    }
}

/// Walks the Accessibility tree of the window under the cursor and reports
/// clickable elements near the pointer. Completed walks are cached per window,
/// so moving inside the same window filters cached targets instead of walking
/// AX again. A stale cache is refreshed in short incremental slices; each
/// slice can split pending sibling subtrees across a small worker pool.
/// Runs off the main thread; callers request at most one scan at a time.
final class TargetScanner {
    private let queue = DispatchQueue(label: "dev.william.snapcursor.scanner", qos: .userInteractive)
    private(set) var isBusy = false

    /// How long a completed window snapshot is served without refreshing.
    private let cacheFreshDuration: Double = 0.6

    private var cachedRoot: AXUIElement?
    private var cachedPID: pid_t = 0
    private var cachedTargets: [Target] = []
    private var cachedAt: Double = -1_000_000
    private var cachedActiveMs: Double = 0
    private var cachedHitNodeLimit = false
    private var session: AXWalkSession?

    /// Scans the window under a screen point. Returns false when another scan is running.
    @discardableResult
    func requestScan(
        near point: CGPoint,
        config: SnapConfig,
        startedAt: Double,
        completion: @escaping (ScanOutcome) -> Void
    ) -> Bool {
        if isBusy { return false }
        isBusy = true
        queue.async { [weak self] in
            guard let self else { return }
            let outcome = self.performHitTestScan(near: point, config: config, startedAt: startedAt)
            DispatchQueue.main.async {
                self.isBusy = false
                completion(outcome)
            }
        }
        return true
    }

    /// Diagnostic entry point: scans a specific app's focused window even when
    /// it is not under the pointer.
    @discardableResult
    func requestScan(
        pid: pid_t,
        near point: CGPoint,
        config: SnapConfig,
        startedAt: Double,
        completion: @escaping (ScanOutcome) -> Void
    ) -> Bool {
        if isBusy { return false }
        isBusy = true
        queue.async { [weak self] in
            guard let self else { return }
            let outcome = self.performAppScan(pid: pid, near: point, config: config, startedAt: startedAt)
            DispatchQueue.main.async {
                self.isBusy = false
                completion(outcome)
            }
        }
        return true
    }

    /// Drops the cached window snapshot and any in-progress refresh. Use after
    /// actions that can change the UI, such as clicks, scrolling or app changes.
    func invalidateCache() {
        queue.async { [weak self] in
            self?.resetWindowCache()
        }
    }

    private func resetWindowCache() {
        cachedRoot = nil
        cachedPID = 0
        cachedTargets = []
        cachedAt = -1_000_000
        cachedActiveMs = 0
        cachedHitNodeLimit = false
        session = nil
    }

    // MARK: - Scan entry points

    private func performHitTestScan(near point: CGPoint, config: SnapConfig, startedAt: Double) -> ScanOutcome {
        let clockStart = MonoClock.now()
        let systemWide = AXUIElementCreateSystemWide()
        // The system-wide hit test itself talks to whichever app is under the
        // point, so it needs a timeout too, not only the app element.
        AXUIElementSetMessagingTimeout(systemWide, 0.25)
        var hoveredRef: AXUIElement?
        let hitError = AXUIElementCopyElementAtPosition(systemWide, Float(point.x), Float(point.y), &hoveredRef)
        guard hitError == .success, let hovered = hoveredRef else {
            return errorOutcome(
                "elementAtPosition \(hitError.rawValue)",
                appName: nil,
                hoveredRole: nil,
                startedAt: startedAt,
                clockStart: clockStart
            )
        }

        var pid: pid_t = 0
        AXUIElementGetPid(hovered, &pid)
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, 0.3)
        AXAccess.enableManualAccessibility(appElement)
        AXUIElementSetMessagingTimeout(hovered, 0.25)
        let hoveredRole = AXAccess.stringAttribute(hovered, kAXRoleAttribute)

        // Walk up to the enclosing window (or the highest non-application
        // ancestor), bounded in hops and wall time so a hung app cannot keep
        // the scanner busy for long.
        var root = hovered
        var cursorElement = hovered
        let walkDeadline = clockStart + 0.35
        for _ in 0..<40 {
            if MonoClock.now() > walkDeadline { break }
            AXUIElementSetMessagingTimeout(cursorElement, 0.2)
            let role = AXAccess.stringAttribute(cursorElement, kAXRoleAttribute) ?? ""
            if role == "AXWindow" || role == "AXSheet" || role == "AXPopover" {
                root = cursorElement
                break
            }
            if role == "AXApplication" {
                break
            }
            root = cursorElement
            guard let parent = AXAccess.elementAttribute(cursorElement, kAXParentAttribute) else { break }
            cursorElement = parent
        }
        let appName = NSRunningApplication(processIdentifier: pid)?.localizedName
        return scanWindow(
            root: root,
            pid: pid,
            appName: appName,
            hoveredRole: hoveredRole,
            near: point,
            config: config,
            startedAt: startedAt,
            clockStart: clockStart
        )
    }

    private func performAppScan(pid: pid_t, near point: CGPoint, config: SnapConfig, startedAt: Double) -> ScanOutcome {
        let clockStart = MonoClock.now()
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, 0.3)
        AXAccess.enableManualAccessibility(appElement)

        var root: AXUIElement?
        if let focused = AXAccess.elementAttribute(appElement, kAXFocusedWindowAttribute) {
            root = focused
        } else {
            var windowsRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &windowsRef) == .success,
               let windows = windowsRef as? [AXUIElement],
               let first = windows.first {
                root = first
            }
        }
        let appName = NSRunningApplication(processIdentifier: pid)?.localizedName
        guard let root else {
            return errorOutcome(
                "no window for pid \(pid)",
                appName: appName,
                hoveredRole: nil,
                startedAt: startedAt,
                clockStart: clockStart
            )
        }
        return scanWindow(
            root: root,
            pid: pid,
            appName: appName,
            hoveredRole: AXAccess.stringAttribute(root, kAXRoleAttribute),
            near: point,
            config: config,
            startedAt: startedAt,
            clockStart: clockStart
        )
    }

    // MARK: - Cache and incremental walk

    private func scanWindow(
        root: AXUIElement,
        pid: pid_t,
        appName: String?,
        hoveredRole: String?,
        near point: CGPoint,
        config: SnapConfig,
        startedAt: Double,
        clockStart: Double
    ) -> ScanOutcome {
        let displays = Self.activeDisplayBounds()
        let screenUnion = displays.reduce(CGRect.null) { $0.union($1) }
        let now = MonoClock.now()

        if let cachedRoot, cachedPID == pid, CFEqual(cachedRoot, root) {
            // Same window: keep its cache and any refresh already in progress.
        } else {
            resetWindowCache()
            cachedRoot = root
            cachedPID = pid
        }

        let reach = CGFloat(config.maxRange + 80)
        let searchRect = CGRect(x: point.x - reach, y: point.y - reach, width: reach * 2, height: reach * 2)

        if cachedAt > 0, now - cachedAt <= cacheFreshDuration {
            return ScanOutcome(
                targets: targetsInRange(cachedTargets, searchRect: searchRect),
                startedAt: startedAt,
                durationMs: (MonoClock.now() - clockStart) * 1000,
                nodesVisited: 0,
                truncated: cachedHitNodeLimit,
                appName: appName,
                hoveredRole: hoveredRole,
                error: nil,
                fromCache: true,
                hasMore: false,
                scanTotalMs: cachedActiveMs
            )
        }

        if session == nil {
            session = AXWalkSession(root: root, pid: pid, displays: displays, screenUnion: screenUnion)
        }
        guard let session else {
            return errorOutcome(
                "scanner session unavailable",
                appName: appName,
                hoveredRole: hoveredRole,
                startedAt: startedAt,
                clockStart: clockStart
            )
        }

        let step = session.advance()
        let durationMs = (MonoClock.now() - clockStart) * 1000

        if !step.hasMore {
            let completed = Self.dedupe(step.targets)
            cachedTargets = completed
            cachedAt = MonoClock.now()
            cachedActiveMs = step.activeMs
            cachedHitNodeLimit = step.hitNodeLimit
            self.session = nil
            return ScanOutcome(
                targets: targetsInRange(completed, searchRect: searchRect),
                startedAt: startedAt,
                durationMs: durationMs,
                nodesVisited: step.visited,
                truncated: step.hitNodeLimit,
                appName: appName,
                hoveredRole: hoveredRole,
                error: nil,
                fromCache: false,
                hasMore: false,
                scanTotalMs: step.activeMs
            )
        }

        // The walk is still in progress. Keep serving the previous complete
        // snapshot if there is one; on a first walk show targets as they arrive.
        let visibleTargets: [Target]
        let scanTotalMs: Double
        let isRefreshing = cachedAt > 0
        if isRefreshing {
            visibleTargets = targetsInRange(cachedTargets, searchRect: searchRect)
            scanTotalMs = cachedActiveMs
        } else {
            visibleTargets = targetsInRange(step.targets, searchRect: searchRect)
            scanTotalMs = step.activeMs
        }
        return ScanOutcome(
            targets: visibleTargets,
            startedAt: startedAt,
            durationMs: durationMs,
            nodesVisited: step.visited,
            truncated: true,
            appName: appName,
            hoveredRole: hoveredRole,
            error: nil,
            fromCache: false,
            hasMore: true,
            refreshing: isRefreshing,
            scanTotalMs: scanTotalMs
        )
    }

    private func errorOutcome(
        _ message: String,
        appName: String?,
        hoveredRole: String?,
        startedAt: Double,
        clockStart: Double
    ) -> ScanOutcome {
        ScanOutcome(
            targets: [],
            startedAt: startedAt,
            durationMs: (MonoClock.now() - clockStart) * 1000,
            nodesVisited: 0,
            truncated: false,
            appName: appName,
            hoveredRole: hoveredRole,
            error: message
        )
    }

    private func targetsInRange(_ targets: [Target], searchRect: CGRect) -> [Target] {
        targets.filter { $0.rect.intersects(searchRect) }
    }

    private static func dedupe(_ targets: [Target]) -> [Target] {
        var result: [Target] = []
        result.reserveCapacity(targets.count)
        for candidate in targets {
            var duplicate = false
            for existing in result {
                if existing.role == candidate.role,
                   abs(existing.center.x - candidate.center.x) <= 2,
                   abs(existing.center.y - candidate.center.y) <= 2,
                   abs(existing.rect.width - candidate.rect.width) <= 2,
                   abs(existing.rect.height - candidate.rect.height) <= 2 {
                    duplicate = true
                    break
                }
            }
            if !duplicate {
                result.append(candidate)
            }
        }
        return result
    }

    private static func activeDisplayBounds() -> [CGRect] {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &ids, &count) == .success else { return [] }
        return ids.prefix(Int(count)).map { CGDisplayBounds($0) }
    }
}
