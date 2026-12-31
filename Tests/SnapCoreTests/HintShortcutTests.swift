import XCTest
import CoreGraphics
@testable import SnapCore

final class HintShortcutTests: XCTestCase {

    func testOptionLMatches() {
        XCTAssertTrue(HintShortcut.matches(keyCode: HintShortcut.keyCode, flags: [.maskAlternate]))
    }

    func testCapsLockDoesNotBlockOptionL() {
        XCTAssertTrue(HintShortcut.matches(keyCode: HintShortcut.keyCode, flags: [.maskAlternate, .maskAlphaShift]))
    }

    func testPlainLAndOtherKeysDoNotMatch() {
        XCTAssertFalse(HintShortcut.matches(keyCode: HintShortcut.keyCode, flags: []))
        XCTAssertFalse(HintShortcut.matches(keyCode: 0, flags: [.maskAlternate]))
        XCTAssertFalse(HintShortcut.matches(keyCode: 38, flags: [.maskAlternate]))
    }

    func testConflictingModifiersBlockOptionL() {
        XCTAssertFalse(HintShortcut.matches(keyCode: HintShortcut.keyCode, flags: [.maskAlternate, .maskShift]))
        XCTAssertFalse(HintShortcut.matches(keyCode: HintShortcut.keyCode, flags: [.maskAlternate, .maskCommand]))
        XCTAssertFalse(HintShortcut.matches(keyCode: HintShortcut.keyCode, flags: [.maskAlternate, .maskControl]))
        XCTAssertFalse(HintShortcut.matches(keyCode: HintShortcut.keyCode, flags: [.maskAlternate, .maskSecondaryFn]))
    }
}
