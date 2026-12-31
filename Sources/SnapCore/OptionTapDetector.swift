import CoreGraphics

/// Detects a clean tap of the Option key: Option goes down and comes back up
/// within `maxDuration`, with no other key, mouse button, drag, scroll or
/// conflicting modifier in between. Shift, Control, Command and Fn count as
/// conflicts; Caps Lock does not, so an already-on Caps Lock cannot block it.
///
/// A tap that is part of a shortcut (⌥-click, ⌥⌘-anything, ⌥-arrow) or a long
/// hold returns false, so the toggle never gets in the way of Option's normal
/// modifier use.
public struct OptionTapDetector: Sendable {
    public static let conflictingModifiers: CGEventFlags = [
        .maskCommand,
        .maskControl,
        .maskShift,
        .maskSecondaryFn,
    ]

    public var maxDuration: Double
    private var downTime: Double?
    private var contaminated = false

    public init(maxDuration: Double = 0.5) {
        self.maxDuration = maxDuration
    }

    public static func hasConflictingModifiers(_ flags: CGEventFlags) -> Bool {
        !flags.intersection(conflictingModifiers).isEmpty
    }

    /// Feed every flagsChanged event. Returns true when this release
    /// completes a clean tap. `otherModifiers` and `mouseButtonsDown` describe
    /// anything else held at this instant.
    public mutating func flagChanged(
        optionDown: Bool,
        otherModifiers: Bool,
        mouseButtonsDown: Bool,
        at time: Double
    ) -> Bool {
        if optionDown {
            if downTime == nil {
                downTime = time
                contaminated = otherModifiers || mouseButtonsDown
            } else if otherModifiers || mouseButtonsDown {
                contaminated = true
            }
            return false
        }
        guard let start = downTime else { return false }
        downTime = nil
        let wasContaminated = contaminated
        contaminated = false
        let duration = time - start
        let isClean = !wasContaminated && !otherModifiers && !mouseButtonsDown
        return isClean && duration >= 0 && duration <= maxDuration
    }

    /// Feed key presses, clicks, drags and scrolls that happen while Option is
    /// (or was just) down. They disqualify the tap.
    public mutating func noteOtherInput() {
        if downTime != nil {
            contaminated = true
        }
    }

    public mutating func reset() {
        downTime = nil
        contaminated = false
    }
}
