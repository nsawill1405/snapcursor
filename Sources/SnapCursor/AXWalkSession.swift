import AppKit
import ApplicationServices
import SnapCore

/// One incremental walk of an AX window tree. Each `advance()` does a short
/// slice of AX work, and sibling subtrees inside a slice are split across a
/// small worker pool. The session keeps its stack and seen set between slices,
/// so even a large window finishes without one long blocking walk.
final class AXWalkSession {
    struct Step {
        let targets: [Target]
        let visited: Int
        let activeMs: Double
        let hasMore: Bool
        let hitNodeLimit: Bool
    }

    private enum Limits {
        static let workerCount = 4
        static let sliceBudget: Double = 0.008
        static let maxNodesPerWorker = 200
        static let maxNodes = 6000
        static let maxDepth = 90
        static let maxPressProbes = 64
    }

    private final class WalkState: @unchecked Sendable {
        enum Claim {
            case accepted
            case duplicate
            case limitReached
        }

        private let lock = NSLock()
        private var seen = Set<CFHashCode>()
        private var visited = 0
        private let maxNodes: Int

        init(maxNodes: Int) {
            self.maxNodes = maxNodes
        }

        func claim(_ element: AXUIElement) -> Claim {
            lock.lock()
            defer { lock.unlock() }
            let hash = CFHash(element)
            if seen.contains(hash) { return .duplicate }
            if visited >= maxNodes { return .limitReached }
            seen.insert(hash)
            visited += 1
            return .accepted
        }

        var count: Int {
            lock.lock()
            defer { lock.unlock() }
            return visited
        }
    }

    private final class SliceCollector: @unchecked Sendable {
        private let lock = NSLock()
        private var found: [Target] = []
        private var candidates: [AXPressCandidate] = []
        private var remaining: [(element: AXUIElement, depth: Int)] = []

        func merge(
            found: [Target],
            candidates: [AXPressCandidate],
            remaining: [(element: AXUIElement, depth: Int)]
        ) {
            lock.lock()
            defer { lock.unlock() }
            self.found.append(contentsOf: found)
            self.candidates.append(contentsOf: candidates)
            self.remaining.append(contentsOf: remaining)
        }

        func snapshot() -> ([Target], [AXPressCandidate], [(element: AXUIElement, depth: Int)]) {
            lock.lock()
            defer { lock.unlock() }
            return (found, candidates, remaining)
        }
    }

    private struct WorkerResult {
        let found: [Target]
        let candidates: [AXPressCandidate]
        let remaining: [(element: AXUIElement, depth: Int)]
    }

    let root: AXUIElement
    let pid: pid_t
    private let displays: [CGRect]
    private let screenUnion: CGRect
    private let state = WalkState(maxNodes: Limits.maxNodes)
    private var stack: [(element: AXUIElement, depth: Int)]
    private var found: [Target] = []
    private var pressCandidates: [AXPressCandidate] = []
    private var probeOrder: [AXPressCandidate] = []
    private var probeIndex = 0
    private var standardWalkComplete = false
    private var hitNodeLimit = false
    private var activeMs: Double = 0

    init(root: AXUIElement, pid: pid_t, displays: [CGRect], screenUnion: CGRect) {
        self.root = root
        self.pid = pid
        self.displays = displays
        self.screenUnion = screenUnion
        self.stack = [(root, 0)]
    }

    func advance() -> Step {
        let start = MonoClock.now()
        if !standardWalkComplete {
            advanceTraversal(deadline: start + Limits.sliceBudget)
        }
        if standardWalkComplete {
            advanceProbes(deadline: start + Limits.sliceBudget)
        }
        let done = standardWalkComplete && probeIndex >= probeOrder.count
        activeMs += max(0, MonoClock.now() - start) * 1000
        return Step(
            targets: found,
            visited: state.count,
            activeMs: activeMs,
            hasMore: !done,
            hitNodeLimit: hitNodeLimit
        )
    }

    private func advanceTraversal(deadline: Double) {
        var tasks: [(element: AXUIElement, depth: Int)] = []
        while tasks.count < Limits.workerCount, let task = stack.popLast() {
            tasks.append(task)
        }
        if tasks.isEmpty {
            finishTraversal()
            return
        }

        let collector = SliceCollector()
        if tasks.count == 1 {
            let result = Self.walkSubtree(
                root: tasks[0].element,
                depth: tasks[0].depth,
                deadline: deadline,
                state: state,
                displays: displays,
                screenUnion: screenUnion,
                pid: pid
            )
            collector.merge(found: result.found, candidates: result.candidates, remaining: result.remaining)
        } else {
            let group = DispatchGroup()
            let queue = DispatchQueue.global(qos: .userInteractive)
            for task in tasks {
                group.enter()
                queue.async {
                    let result = Self.walkSubtree(
                        root: task.element,
                        depth: task.depth,
                        deadline: deadline,
                        state: self.state,
                        displays: self.displays,
                        screenUnion: self.screenUnion,
                        pid: self.pid
                    )
                    collector.merge(found: result.found, candidates: result.candidates, remaining: result.remaining)
                    group.leave()
                }
            }
            group.wait()
        }

        let merged = collector.snapshot()
        found.append(contentsOf: merged.0)
        pressCandidates.append(contentsOf: merged.1)
        stack.append(contentsOf: merged.2)
        if state.count >= Limits.maxNodes {
            hitNodeLimit = true
        }
        if hitNodeLimit || stack.isEmpty {
            if hitNodeLimit {
                stack.removeAll()
            }
            finishTraversal()
        }
    }

    private func finishTraversal() {
        guard !standardWalkComplete else { return }
        standardWalkComplete = true
        let priority = pressCandidates.filter { TargetScanRules.priorityPressRoles.contains($0.role) }
        let rest = pressCandidates.filter { !TargetScanRules.priorityPressRoles.contains($0.role) }
        probeOrder = Array((priority + rest).prefix(Limits.maxPressProbes))
        probeIndex = 0
    }

    private func advanceProbes(deadline: Double) {
        while probeIndex < probeOrder.count {
            if MonoClock.now() > deadline { break }
            let candidate = probeOrder[probeIndex]
            probeIndex += 1
            if AXAccess.supportsPress(candidate.element) {
                let title = AXAccess.title(candidate.element, role: candidate.role)
                found.append(Target(rect: candidate.frame, role: candidate.role, title: title, pid: Int32(pid)))
            }
        }
    }

    private static func walkSubtree(
        root: AXUIElement,
        depth rootDepth: Int,
        deadline: Double,
        state: WalkState,
        displays: [CGRect],
        screenUnion: CGRect,
        pid: pid_t
    ) -> WorkerResult {
        var localStack: [(element: AXUIElement, depth: Int)] = [(root, rootDepth)]
        var localFound: [Target] = []
        var localCandidates: [AXPressCandidate] = []
        var processed = 0

        while let (element, depth) = localStack.popLast() {
            if processed >= Limits.maxNodesPerWorker || MonoClock.now() > deadline {
                localStack.append((element, depth))
                break
            }
            switch state.claim(element) {
            case .duplicate:
                continue
            case .limitReached:
                return WorkerResult(found: localFound, candidates: localCandidates, remaining: [])
            case .accepted:
                break
            }
            processed += 1
            AXUIElementSetMessagingTimeout(element, 0.2)
            let info = AXAccess.nodeInfo(element)
            let role = info.role
            let isStandard = TargetScanRules.isStandardTarget(role)

            if let frame = info.frame, frame.width > 0, frame.height > 0, info.enabled,
               TargetScanRules.isValidTarget(frame, role: role, displays: displays, screenUnion: screenUnion) {
                if isStandard {
                    let title = AXAccess.title(element, role: role)
                    localFound.append(Target(rect: frame, role: role, title: title, pid: Int32(pid)))
                } else if TargetScanRules.pressableContainerRoles.contains(role) {
                    localCandidates.append(AXPressCandidate(element: element, frame: frame, role: role))
                }
            }

            if depth < Limits.maxDepth && !isStandard {
                let children = info.children
                for child in children.reversed() {
                    localStack.append((child, depth + 1))
                }
            }
        }
        return WorkerResult(found: localFound, candidates: localCandidates, remaining: localStack)
    }
}
