import ApplicationServices
import CoreGraphics

/// Active event tap for pointer events. Handlers may return a replacement
/// event (for example, a mouseMoved with a steered position); returning nil
/// passes the original event through untouched.
final class EventTap {
    typealias Handler = (CGEventType, CGEvent) -> CGEvent?

    private let handler: Handler
    private var port: CFMachPort?
    private var source: CFRunLoopSource?

    /// Called when the system disables the tap (usually a slow callback) and
    /// this class has already re-enabled it.
    var onTapDisabled: ((CGEventType) -> Void)?

    init(handler: @escaping Handler) {
        self.handler = handler
    }

    deinit {
        stop()
    }

    func start() -> Bool {
        guard port == nil else { return true }
        var mask: CGEventMask = 0
        let types: [CGEventType] = [
            .mouseMoved,
            .leftMouseDown, .leftMouseUp, .leftMouseDragged,
            .rightMouseDown, .rightMouseUp, .rightMouseDragged,
            .otherMouseDown, .otherMouseUp, .otherMouseDragged,
            .scrollWheel,
            .flagsChanged, .keyDown, .keyUp,
        ]
        for type in types {
            mask |= CGEventMask(1) << CGEventMask(type.rawValue)
        }
        let userInfo = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: snapCursorTapCallback,
            userInfo: userInfo
        ) else {
            return false
        }
        let runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        port = tap
        source = runLoopSource
        CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    func stop() {
        if let port {
            CGEvent.tapEnable(tap: port, enable: false)
            CFMachPortInvalidate(port)
        }
        if let source {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        port = nil
        source = nil
    }

    func reEnable() {
        guard let port else { return }
        CGEvent.tapEnable(tap: port, enable: true)
    }

    /// Returns a replacement event to deliver instead of the original, or nil
    /// to pass the original through.
    fileprivate func dispatch(type: CGEventType, event: CGEvent) -> CGEvent? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            reEnable()
            onTapDisabled?(type)
            return nil
        }
        return handler(type, event)
    }
}

private func snapCursorTapCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    refcon: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    if let refcon {
        let tap = Unmanaged<EventTap>.fromOpaque(refcon).takeUnretainedValue()
        if let replacement = tap.dispatch(type: type, event: event) {
            return Unmanaged.passRetained(replacement)
        }
    }
    return Unmanaged.passUnretained(event)
}
