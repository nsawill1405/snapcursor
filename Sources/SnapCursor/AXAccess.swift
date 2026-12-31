import AppKit
import ApplicationServices
import SnapCore

struct AXNodeInfo {
    let role: String
    let frame: CGRect?
    let children: [AXUIElement]
    let enabled: Bool
}

struct AXPressCandidate {
    let element: AXUIElement
    let frame: CGRect
    let role: String
}

/// Target-shape rules shared by the tree walker and the scanner cache.
enum TargetScanRules {
    static let clickableRoles: Set<String> = [
        "AXButton",
        "AXLink",
        "AXCheckBox",
        "AXRadioButton",
        "AXPopUpButton",
        "AXMenuButton",
        "AXMenuItem",
        "AXDisclosureTriangle",
        "AXTab",
        "AXTextField",
        "AXSearchField",
        "AXTextArea",
        "AXComboBox",
        "AXMenuBarItem",
        "AXDockItem",
    ]

    /// Non-interactive text blocks (paragraphs, headings). They are targets
    /// too, but the brain steers toward them more gently and ranks them behind
    /// controls.
    static let textRoles: Set<String> = [
        "AXStaticText",
        "AXHeading",
    ]

    /// Generic containers that some apps make pressable without using a
    /// standard control role. They count as targets only when they actually
    /// expose `AXPress`, and they stay open so nested controls are still found.
    static let pressableContainerRoles: Set<String> = [
        "AXCell",
        "AXRow",
        "AXOutlineRow",
        "AXGroup",
        "AXImage",
        "AXRadioGroup",
        "AXList",
        "AXColumn",
        "AXLayoutItem",
    ]

    /// Generic roles that most often turn out to be custom buttons are probed
    /// first. The walker caps probes at 64 per session.
    static let priorityPressRoles: Set<String> = [
        "AXGroup",
        "AXRadioGroup",
        "AXLayoutItem",
    ]

    static let maxTargetArea: CGFloat = 160_000
    static let minTargetSide: CGFloat = 7
    static let maxTitleLength = 60

    static func isStandardTarget(_ role: String) -> Bool {
        clickableRoles.contains(role) || textRoles.contains(role)
    }

    static func needsFrame(_ role: String) -> Bool {
        clickableRoles.contains(role) || textRoles.contains(role) || pressableContainerRoles.contains(role)
    }

    static func isValidTarget(_ frame: CGRect, role: String, displays: [CGRect], screenUnion: CGRect) -> Bool {
        guard frame.width.isFinite, frame.height.isFinite else { return false }
        if textRoles.contains(role) {
            // Skip decorative labels, icons and tiny timestamps; keep readable
            // lines, comments and paragraphs as soft landing zones.
            guard frame.width >= 60, frame.height >= 14 else { return false }
            guard frame.width * frame.height <= 400_000 else { return false }
        } else {
            guard frame.width >= minTargetSide, frame.height >= minTargetSide else { return false }
            guard frame.width * frame.height <= maxTargetArea else { return false }
        }
        guard frame.intersects(screenUnion) else { return false }
        // Ignore things that are barely peeking onto a screen edge.
        let visible = displays.contains { display in
            let intersection = display.intersection(frame)
            return !intersection.isNull && intersection.width >= 4 && intersection.height >= 4
        }
        return visible
    }
}

/// Thread-safe Accessibility attribute helpers. The node read retries a
/// smaller batch before falling back to single attribute calls, and the
/// fallback only fetches geometry for roles that can become targets.
enum AXAccess {
    private static let batchNames: [String] = [
        kAXRoleAttribute,
        kAXPositionAttribute,
        kAXSizeAttribute,
        kAXChildrenAttribute,
        kAXEnabledAttribute,
    ]
    private static let batchNamesWithoutEnabled: [String] = [
        kAXRoleAttribute,
        kAXPositionAttribute,
        kAXSizeAttribute,
        kAXChildrenAttribute,
    ]

    static func nodeInfo(_ element: AXUIElement) -> AXNodeInfo {
        if let values = copyMultiple(element, names: batchNames),
           let info = parseBatch(values) {
            return info
        }
        if let values = copyMultiple(element, names: batchNamesWithoutEnabled),
           let info = parseBatch(values) {
            return info
        }
        return fallbackNodeInfo(element)
    }

    private static func copyMultiple(_ element: AXUIElement, names: [String]) -> [AnyObject]? {
        var valuesRef: CFArray?
        let error = AXUIElementCopyMultipleAttributeValues(
            element,
            names as CFArray,
            AXCopyMultipleAttributeOptions(rawValue: 0),
            &valuesRef
        )
        guard error == .success, let values = valuesRef as? [AnyObject], values.count >= 4 else {
            return nil
        }
        return values
    }

    private static func parseBatch(_ values: [AnyObject]) -> AXNodeInfo? {
        var role = ""
        var children: [AXUIElement] = []
        var enabled = true
        var origin = CGPoint.zero
        var size = CGSize.zero
        var hasPosition = false
        var hasSize = false

        for (index, value) in values.enumerated() where index < batchNames.count {
            let typeID = CFGetTypeID(value)
            switch index {
            case 0:
                if typeID == CFStringGetTypeID() {
                    role = (value as? String) ?? ""
                }
            case 1:
                if typeID == AXValueGetTypeID() {
                    let axValue = value as! AXValue
                    if AXValueGetType(axValue) == .cgPoint, AXValueGetValue(axValue, .cgPoint, &origin) {
                        hasPosition = true
                    }
                }
            case 2:
                if typeID == AXValueGetTypeID() {
                    let axValue = value as! AXValue
                    if AXValueGetType(axValue) == .cgSize, AXValueGetValue(axValue, .cgSize, &size) {
                        hasSize = true
                    }
                }
            case 3:
                if typeID == CFArrayGetTypeID() {
                    children = (value as? [AXUIElement]) ?? []
                }
            case 4:
                if typeID == CFBooleanGetTypeID() {
                    enabled = CFBooleanGetValue((value as! CFBoolean))
                }
            default:
                break
            }
        }
        guard !role.isEmpty else { return nil }
        let frame: CGRect? = (hasPosition && hasSize) ? CGRect(origin: origin, size: size) : nil
        return AXNodeInfo(role: role, frame: frame, children: children, enabled: enabled)
    }

    private static func fallbackNodeInfo(_ element: AXUIElement) -> AXNodeInfo {
        let role = stringAttribute(element, kAXRoleAttribute) ?? ""
        let children = childrenAttribute(element)
        let needsFrame = TargetScanRules.needsFrame(role)
        let frame = needsFrame ? frameAttribute(element) : nil
        let enabled = needsFrame ? enabledAttribute(element) : true
        return AXNodeInfo(role: role, frame: frame, children: children, enabled: enabled)
    }

    static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, name as CFString, &value)
        guard error == .success else { return nil }
        return value
    }

    static func stringAttribute(_ element: AXUIElement, _ name: String) -> String? {
        guard let value = attribute(element, name) else { return nil }
        return value as? String
    }

    static func elementAttribute(_ element: AXUIElement, _ name: String) -> AXUIElement? {
        guard let value = attribute(element, name) else { return nil }
        guard CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    static func childrenAttribute(_ element: AXUIElement) -> [AXUIElement] {
        guard let value = attribute(element, kAXChildrenAttribute) else { return [] }
        return (value as? [AXUIElement]) ?? []
    }

    static func enabledAttribute(_ element: AXUIElement) -> Bool {
        guard let value = attribute(element, kAXEnabledAttribute) else { return true }
        if let number = value as? NSNumber {
            return number.boolValue
        }
        return true
    }

    static func frameAttribute(_ element: AXUIElement) -> CGRect? {
        guard let positionValue = attribute(element, kAXPositionAttribute),
              let sizeValue = attribute(element, kAXSizeAttribute) else { return nil }
        guard CFGetTypeID(positionValue) == AXValueGetTypeID(),
              CFGetTypeID(sizeValue) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(positionValue as! AXValue, .cgPoint, &origin),
              AXValueGetValue(sizeValue as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: origin, size: size)
    }

    static func supportsPress(_ element: AXUIElement) -> Bool {
        var namesRef: CFArray?
        guard AXUIElementCopyActionNames(element, &namesRef) == .success,
              let names = namesRef as? [String] else { return false }
        return names.contains("AXPress")
    }

    static func title(_ element: AXUIElement, role: String) -> String {
        let keys = [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute]
        for key in keys {
            if let raw = stringAttribute(element, key) {
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    return String(trimmed.prefix(TargetScanRules.maxTitleLength))
                }
            }
        }
        let isTextRole = TargetScanRules.textRoles.contains(role)
        let readsValue = role == "AXTextField" || role == "AXTextArea" || role == "AXComboBox" || role == "AXSearchField" || isTextRole
        if readsValue, let raw = stringAttribute(element, kAXValueAttribute) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return String(trimmed.prefix(TargetScanRules.maxTitleLength))
            }
        }
        return ""
    }

    /// Chromium and Electron apps build their web-content accessibility tree
    /// only when asked. Setting AXManualAccessibility is the documented switch
    /// those embedding frameworks check; apps that don't know it ignore it.
    static func enableManualAccessibility(_ appElement: AXUIElement) {
        AXUIElementSetAttributeValue(appElement, "AXManualAccessibility" as CFString, kCFBooleanTrue)
    }
}
