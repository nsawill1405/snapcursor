import AppKit
import ApplicationServices
import CoreGraphics
import SnapCore

enum Diagnostics {
    static func listWindows() {
        print("AXTrusted=\(AXIsProcessTrusted()) listen=\(CGPreflightListenEventAccess()) post=\(CGPreflightPostEventAccess())")
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let info = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            print("no windows")
            return
        }
        for window in info {
            let layer = window[kCGWindowLayer as String] as? Int ?? 0
            guard layer == 0 else { continue }
            let owner = window[kCGWindowOwnerName as String] as? String ?? "?"
            let pid = window[kCGWindowOwnerPID as String] as? Int ?? 0
            let number = window[kCGWindowNumber as String] as? Int ?? 0
            let name = window[kCGWindowName as String] as? String ?? ""
            guard let boundsDict = window[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: boundsDict) else { continue }
            print("pid=\(pid) win=\(number) app=\(owner) name=\(name) bounds=(\(Int(rect.minX)),\(Int(rect.minY)) \(Int(rect.width))x\(Int(rect.height)))")
        }
    }

    static func runScan(arguments: [String], pid: pid_t? = nil) -> Int32 {
        let cursor = CGEvent(source: nil)?.location ?? .zero
        var point = cursor
        if arguments.count >= 2, let x = Double(arguments[0]), let y = Double(arguments[1]) {
            point = CGPoint(x: x, y: y)
        }
        print("AXTrusted=\(AXIsProcessTrusted()) listen=\(CGPreflightListenEventAccess()) post=\(CGPreflightPostEventAccess()) point=(\(Int(point.x)),\(Int(point.y))) pid=\(pid.map(String.init) ?? "hit-test")")
        guard AXIsProcessTrusted() else {
            print("Not trusted for Accessibility")
            return 2
        }
        let screens = NSScreen.screens.map { "\(NSStringFromRect($0.frame)) @\($0.backingScaleFactor)x" }.joined(separator: " | ")
        print("screens: \(screens)")

        let scanner = TargetScanner()
        var outcome: ScanOutcome?
        let completion: (ScanOutcome) -> Void = { result in
            outcome = result
        }
        let deadline = Date().addingTimeInterval(10.0)
        var result: ScanOutcome?
        while Date() < deadline {
            outcome = nil
            let start = MonoClock.now()
            let accepted: Bool
            if let pid {
                accepted = scanner.requestScan(pid: pid, near: point, config: .balanced, startedAt: start, completion: completion)
            } else {
                accepted = scanner.requestScan(near: point, config: .balanced, startedAt: start, completion: completion)
            }
            if !accepted {
                usleep(5000)
                continue
            }
            while outcome == nil && Date() < deadline {
                RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.005))
            }
            guard let slice = outcome else { break }
            if !slice.hasMore {
                result = slice
                break
            }
        }
        guard let result else {
            print("scan timed out")
            return 1
        }
        print("scan app=\(result.appName ?? "?") hover=\(result.hoveredRole ?? "?") targets=\(result.targets.count) visited=\(result.nodesVisited) ms=\(Int(result.durationMs)) totalMs=\(Int(result.scanTotalMs)) truncated=\(result.truncated ? "yes" : "no") error=\(result.error ?? "none")")
        let sorted = result.targets.sorted { a, b in
            let da = hypot(a.center.x - point.x, a.center.y - point.y)
            let db = hypot(b.center.x - point.x, b.center.y - point.y)
            return da < db
        }
        for (index, target) in sorted.prefix(60).enumerated() {
            let rect = "(\(Int(target.rect.minX)),\(Int(target.rect.minY)) \(Int(target.rect.width))x\(Int(target.rect.height)))"
            let name = index + 1
            print("\(name). \(target.role) \(rect) \(target.title)")
        }
        return 0
    }
}
