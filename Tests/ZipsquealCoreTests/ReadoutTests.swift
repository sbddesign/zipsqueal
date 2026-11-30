import XCTest
@testable import ZipsquealCore

final class ReadoutTests: XCTestCase {
    private func rec(_ transcript: String, _ command: String, _ result: String) -> ActionRecord {
        ActionRecord(time: Date(), transcript: transcript, command: command, result: result)
    }

    func testPhantomTranscriptsAreNeverShown() {
        // Owner run 2: these were skipped but still displayed.
        for (t, res) in [("Subs by www.zeoranger.co.uk", "skipped: audio tooShort"),
                         ("and the other side.", "skipped: audio tooShort"),
                         ("Go to www.beadaholique.com", "skipped: empty"),
                         ("you", "skipped: audio tooQuiet")] {
            let out = Readout.render(rec(t, "empty", res))
            XCTAssertEqual(out.text, "(ignored noise)")
            XCTAssertFalse(out.text.contains("www"))
        }
    }

    func testStates() {
        XCTAssertEqual(Readout.render(rec("Signal", "switch-to", "ok")).state, .done)
        XCTAssertEqual(Readout.render(rec("hello", "no-match", "no-match: nothing done")).state, .refused)
        XCTAssertEqual(Readout.render(rec("click x", "click", "ambiguous: 2 matches")).state, .refused)
        XCTAssertEqual(Readout.render(rec("click x", "click", "failed: cannotComplete")).state, .error)
        XCTAssertEqual(Readout.render(rec("click x", "click", "needs Accessibility (not granted); nothing done")).state, .error)
    }

    func testRealSpeechIsShown() {
        let out = Readout.render(rec("hello there", "no-match", "no-match: nothing done"))
        XCTAssertTrue(out.text.contains("hello there"))
    }

    func testWhichCommandsNeedAccessibility() {
        XCTAssertFalse(Command.switchTo(app: "signal").needsAccessibility)
        XCTAssertFalse(Command.noMatch(text: "x").needsAccessibility)
        XCTAssertFalse(Command.empty.needsAccessibility)
        XCTAssertFalse(Command.hideNumbers.needsAccessibility)
        for c: Command in [.click(label: "x"), .window(title: "x"), .nextField, .type(text: "x"),
                           .dictation(text: "x"), .escape, .unfocus, .showNumbers, .pick(1)] {
            XCTAssertTrue(c.needsAccessibility, "\(c)")
        }
    }
}
