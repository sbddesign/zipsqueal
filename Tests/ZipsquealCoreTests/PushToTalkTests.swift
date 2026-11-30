import XCTest
@testable import ZipsquealCore

final class PushToTalkTests: XCTestCase {
    func testHold() {
        var p = PushToTalk()
        XCTAssertEqual(p.keyDown(.command, now: 0), .start(.command))
        XCTAssertEqual(p.keyDown(.command, now: 0.1), .none, "key repeat")
        XCTAssertFalse(p.wantsEscape)
        XCTAssertEqual(p.keyUp(.command), .finish(.command, timedOut: false))
        XCTAssertFalse(p.isRecording)
    }

    func testToggle() {
        var p = PushToTalk(dictation: .toggle(maxSeconds: 60))
        XCTAssertEqual(p.keyDown(.dictation, now: 0), .start(.dictation))
        XCTAssertEqual(p.keyUp(.dictation), .none, "releasing doesn't stop a toggle")
        XCTAssertTrue(p.wantsEscape)
        XCTAssertEqual(p.keyDown(.dictation, now: 5), .finish(.dictation, timedOut: false))
        XCTAssertFalse(p.wantsEscape)
    }

    func testToggleNeedsARealSecondPress() {
        var p = PushToTalk(command: .toggle(maxSeconds: 60))
        XCTAssertEqual(p.keyDown(.command, now: 0), .start(.command))
        XCTAssertEqual(p.keyDown(.command, now: 0.5), .none, "still held: key repeat, not a second press")
        _ = p.keyUp(.command)
        XCTAssertEqual(p.keyDown(.command, now: 2), .finish(.command, timedOut: false))
    }

    func testTimeoutStopsAndReleasesEsc() {
        var p = PushToTalk(dictation: .toggle(maxSeconds: 60))
        _ = p.keyDown(.dictation, now: 0); _ = p.keyUp(.dictation)
        XCTAssertEqual(p.tick(now: 59), .none)
        XCTAssertTrue(p.wantsEscape)
        XCTAssertEqual(p.tick(now: 60), .finish(.dictation, timedOut: true))
        XCTAssertFalse(p.wantsEscape, "Esc must not stay grabbed after a timeout")
        XCTAssertEqual(p.keyDown(.dictation, now: 61), .start(.dictation), "next press starts fresh")
    }

    func testCancelDiscardsAndReleasesEsc() {
        var p = PushToTalk(command: .toggle(maxSeconds: 30))
        _ = p.keyDown(.command, now: 0)
        XCTAssertEqual(p.cancel(), .discard(.command))
        XCTAssertFalse(p.wantsEscape)
        XCTAssertEqual(p.cancel(), .none)
    }

    func testErrorReleasesEsc() {
        var p = PushToTalk(command: .toggle(maxSeconds: 30))
        _ = p.keyDown(.command, now: 0)
        p.failed() // mic didn't start
        XCTAssertFalse(p.wantsEscape)
        XCTAssertFalse(p.isRecording)
    }

    func testModeChangeMidRecordingAppliesToTheNextOne() {
        var p = PushToTalk(command: .toggle(maxSeconds: 30))
        _ = p.keyDown(.command, now: 0); _ = p.keyUp(.command)
        p.modes[.command] = .hold // Settings saved while recording
        XCTAssertTrue(p.wantsEscape, "the running toggle recording keeps its rules")
        XCTAssertEqual(p.keyDown(.command, now: 3), .finish(.command, timedOut: false))
        XCTAssertFalse(p.wantsEscape, "and Esc is released when it ends")
        XCTAssertEqual(p.keyDown(.command, now: 4), .none, "still physically down from the stop press")
        _ = p.keyUp(.command)
        XCTAssertEqual(p.keyDown(.command, now: 5), .start(.command))
        XCTAssertFalse(p.wantsEscape, "now hold mode")
        XCTAssertEqual(p.keyUp(.command), .finish(.command, timedOut: false))
    }

    func testReregisteringKeysForgetsHeldKeys() {
        // Toggle stop on a key-down, then the hotkeys are swapped before the
        // key-up arrives: the lost release must not swallow the next press.
        var p = PushToTalk(dictation: .toggle(maxSeconds: 60))
        _ = p.keyDown(.dictation, now: 0); _ = p.keyUp(.dictation)
        XCTAssertEqual(p.keyDown(.dictation, now: 2), .finish(.dictation, timedOut: false))
        p.keysReregistered() // the key-up for that press is never delivered
        XCTAssertEqual(p.keyDown(.dictation, now: 5), .start(.dictation))
    }

    func testOtherKeyWhileRecordingIsIgnored() {
        var p = PushToTalk(command: .toggle(maxSeconds: 30))
        _ = p.keyDown(.command, now: 0)
        XCTAssertEqual(p.keyDown(.dictation, now: 1), .none)
        XCTAssertEqual(p.keyUp(.dictation), .none)
        XCTAssertEqual(p.recordingKey, .command)
    }

    func testHoldReleaseOfOtherKeyDoesNotStop() {
        var p = PushToTalk()
        _ = p.keyDown(.command, now: 0)
        XCTAssertEqual(p.keyUp(.dictation), .none)
        XCTAssertTrue(p.isRecording)
    }
}
