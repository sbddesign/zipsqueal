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

    func testAbortStopsHoldAndToggleRecordings() {
        // Review of 7ff8e2c: Settings opened while a hold key is down.
        for (k, mode) in [(PushToTalk.Key.command, HotkeyMode.hold), (.dictation, .hold),
                          (.command, .toggle(maxSeconds: 60)), (.dictation, .toggle(maxSeconds: 60))] {
            var p = PushToTalk(command: k == .command ? mode : .hold, dictation: k == .dictation ? mode : .hold)
            XCTAssertEqual(p.keyDown(k, now: 0), .start(k))
            XCTAssertEqual(p.abort(), .discard(k), "\(k) \(mode)")
            XCTAssertFalse(p.isRecording)
            XCTAssertFalse(p.wantsEscape)
            p.keysReregistered() // the hotkeys were unregistered: the release never comes
            XCTAssertEqual(p.keyUp(k), .none, "a late release after Settings changes nothing")
            XCTAssertEqual(p.keyDown(k, now: 10), .start(k), "the next recording starts normally")
        }
        var idle = PushToTalk()
        XCTAssertEqual(idle.abort(), .none)
    }

    func testCapTimerFiresDuringMenuTracking() {
        // AppKit tracks menus in NSEventTrackingRunLoopMode, which is one of
        // the common modes. Register it as common here (no AppKit in tests)
        // and run only that mode: the cap timer must fire, a default-mode
        // timer must not.
        let tracking = RunLoop.Mode("NSEventTrackingRunLoopMode")
        CFRunLoopAddCommonMode(CFRunLoopGetCurrent(), CFRunLoopMode(tracking.rawValue as CFString))
        var common = 0, plain = 0
        let t1 = commonModesTimer(interval: 0.02, on: .current) { common += 1 }
        let t2 = Timer(timeInterval: 0.02, repeats: true) { _ in plain += 1 }
        RunLoop.current.add(t2, forMode: .default)
        let end = Date().addingTimeInterval(0.3)
        while Date() < end { RunLoop.current.run(mode: tracking, before: Date().addingTimeInterval(0.05)) }
        t1.invalidate(); t2.invalidate()
        XCTAssertGreaterThan(common, 3)
        XCTAssertEqual(plain, 0, "precondition: a default-mode timer is paused during tracking")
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

    // #31 hands-free sessions.
    func testSessionOpensAndClosesOnTheKey() {
        var p = PushToTalk(command: .session)
        XCTAssertEqual(p.keyDown(.command, now: 0), .startSession(.command))
        XCTAssertEqual(p.keyDown(.command, now: 0.05), .none, "key repeat")
        XCTAssertEqual(p.keyUp(.command), .none, "releasing doesn't end a session")
        XCTAssertTrue(p.inSession)
        XCTAssertTrue(p.wantsEscape, "Esc ends it")
        XCTAssertTrue(p.wantsTick, "the session cap is checked")
        XCTAssertEqual(p.keyDown(.dictation, now: 1), .none, "the other key is ignored")
        XCTAssertEqual(p.keyUp(.dictation), .none)
        XCTAssertEqual(p.keyDown(.command, now: 9), .endSession(.command, timedOut: false))
        XCTAssertFalse(p.isRecording)
    }

    func testSessionEndsOnEscAbortAndByItself() {
        var p = PushToTalk(command: .session)
        _ = p.keyDown(.command, now: 0)
        XCTAssertEqual(p.cancel(), .endSession(.command, timedOut: false))
        _ = p.keyUp(.command); _ = p.keyDown(.command, now: 1)
        XCTAssertEqual(p.abort(), .endSession(.command, timedOut: false), "Settings opening ends it, keeping what was done")
        _ = p.keyUp(.command); _ = p.keyDown(.command, now: 2)
        p.sessionEnded() // 20 s of silence or "stop listening"
        XCTAssertFalse(p.inSession)
        _ = p.keyUp(.command)
        XCTAssertEqual(p.keyDown(.command, now: 3), .startSession(.command), "the next press opens a new one")
        XCTAssertEqual(p.tick(now: 3 + 599), .none)
        XCTAssertEqual(p.tick(now: 3 + 600), .endSession(.command, timedOut: true), "hard cap: 10 min by default")
        XCTAssertFalse(p.inSession)
    }

    func testSessionCapIsConfigurable() {
        var p = PushToTalk(dictation: .session(maxSeconds: 120))
        XCTAssertEqual(p.keyDown(.dictation, now: 0), .startSession(.dictation))
        XCTAssertEqual(p.tick(now: 119), .none)
        XCTAssertEqual(p.tick(now: 120), .endSession(.dictation, timedOut: true))
    }
}
