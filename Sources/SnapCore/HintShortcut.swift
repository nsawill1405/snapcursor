import CoreGraphics

/// Global shortcut for the target-hint overlay: Option + L. Caps Lock does not
/// block it, while Command, Control, Shift and Fn do so normal shortcuts keep
/// their meaning. The key code is L's virtual key code on ANSI and ISO layouts.
public enum HintShortcut {
    public static let keyCode: Int64 = 37
    public static let displayName = "⌥L"

    public static func matches(keyCode: Int64, flags: CGEventFlags) -> Bool {
        guard keyCode == HintShortcut.keyCode else { return false }
        guard flags.contains(.maskAlternate) else { return false }
        return !OptionTapDetector.hasConflictingModifiers(flags)
    }
}
