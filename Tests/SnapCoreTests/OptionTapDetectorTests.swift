import XCTest
import CoreGraphics
@testable import SnapCore

final class OptionTapDetectorTests: XCTestCase {

    func testCleanTapWithinLimitCompletes() {
        var detector = OptionTapDetector(maxDuration: 0.5)
        XCTAssertFalse(detector.flagChanged(optionDown: true, otherModifiers: false, mouseButtonsDown: false, at: 10.0))
        XCTAssertTrue(detector.flagChanged(optionDown: false, otherModifiers: false, mouseButtonsDown: false, at: 10.12))
    }

    func testLongHoldDoesNotComplete() {
        var detector = OptionTapDetector(maxDuration: 0.5)
        _ = detector.flagChanged(optionDown: true, otherModifiers: false, mouseButtonsDown: false, at: 10.0)
        XCTAssertFalse(detector.flagChanged(optionDown: false, otherModifiers: false, mouseButtonsDown: false, at: 10.51))
    }

    func testReleaseWithoutPressDoesNotComplete() {
        var detector = OptionTapDetector(maxDuration: 0.5)
        XCTAssertFalse(detector.flagChanged(optionDown: false, otherModifiers: false, mouseButtonsDown: false, at: 10.05))
    }

    func testAnotherModifierBlocksTap() {
        var detector = OptionTapDetector(maxDuration: 0.5)
        _ = detector.flagChanged(optionDown: true, otherModifiers: true, mouseButtonsDown: false, at: 10.0)
        XCTAssertFalse(detector.flagChanged(optionDown: false, otherModifiers: false, mouseButtonsDown: false, at: 10.12))

        _ = detector.flagChanged(optionDown: true, otherModifiers: false, mouseButtonsDown: false, at: 10.2)
        // Command is pressed while Option stays down.
        XCTAssertFalse(detector.flagChanged(optionDown: true, otherModifiers: true, mouseButtonsDown: false, at: 10.23))
        XCTAssertFalse(detector.flagChanged(optionDown: true, otherModifiers: false, mouseButtonsDown: false, at: 10.26))
        XCTAssertFalse(detector.flagChanged(optionDown: false, otherModifiers: false, mouseButtonsDown: false, at: 10.3))
    }

    func testOtherKeyDuringHoldBlocksTap() {
        var detector = OptionTapDetector(maxDuration: 0.5)
        _ = detector.flagChanged(optionDown: true, otherModifiers: false, mouseButtonsDown: false, at: 10.0)
        detector.noteOtherInput()
        XCTAssertFalse(detector.flagChanged(optionDown: false, otherModifiers: false, mouseButtonsDown: false, at: 10.1))

        _ = detector.flagChanged(optionDown: true, otherModifiers: false, mouseButtonsDown: false, at: 11.0)
        XCTAssertTrue(detector.flagChanged(optionDown: false, otherModifiers: false, mouseButtonsDown: false, at: 11.08))
    }

    func testMouseButtonDuringOrBeforeHoldBlocksTap() {
        var detector = OptionTapDetector(maxDuration: 0.5)
        _ = detector.flagChanged(optionDown: true, otherModifiers: false, mouseButtonsDown: true, at: 10.0)
        XCTAssertFalse(detector.flagChanged(optionDown: false, otherModifiers: false, mouseButtonsDown: false, at: 10.1))

        _ = detector.flagChanged(optionDown: true, otherModifiers: false, mouseButtonsDown: false, at: 11.0)
        detector.noteOtherInput()
        XCTAssertFalse(detector.flagChanged(optionDown: false, otherModifiers: false, mouseButtonsDown: false, at: 11.08))
    }

    func testConflictingModifierFlagsAndCapsLock() {
        XCTAssertFalse(OptionTapDetector.hasConflictingModifiers([.maskAlternate]))
        XCTAssertFalse(OptionTapDetector.hasConflictingModifiers([.maskAlternate, .maskAlphaShift]))
        XCTAssertTrue(OptionTapDetector.hasConflictingModifiers([.maskAlternate, .maskCommand]))
        XCTAssertTrue(OptionTapDetector.hasConflictingModifiers([.maskAlternate, .maskShift]))
        XCTAssertTrue(OptionTapDetector.hasConflictingModifiers([.maskAlternate, .maskControl]))
        XCTAssertTrue(OptionTapDetector.hasConflictingModifiers([.maskAlternate, .maskSecondaryFn]))
    }

    func testResetClearsHoldInProgress() {
        var detector = OptionTapDetector(maxDuration: 0.5)
        _ = detector.flagChanged(optionDown: true, otherModifiers: false, mouseButtonsDown: false, at: 10.0)
        detector.reset()
        XCTAssertFalse(detector.flagChanged(optionDown: false, otherModifiers: false, mouseButtonsDown: false, at: 10.05))
        // After reset, a fresh tap still works.
        _ = detector.flagChanged(optionDown: true, otherModifiers: false, mouseButtonsDown: false, at: 12.0)
        XCTAssertTrue(detector.flagChanged(optionDown: false, otherModifiers: false, mouseButtonsDown: false, at: 12.05))
    }
}
