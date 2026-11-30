import XCTest
@testable import ZipsquealCore

final class ReadoutTests: XCTestCase {
    private func rec(_ transcript: String, _ command: String, _ result: String) -> ActionRecord {
        ActionRecord(time: Date(), transcript: transcript, command: command, result: result)
    }

    func testSpokenHeadlineIsOnlyAQuotedTranscript() {
        let r = ActionRecord(time: Date(), transcript: "Select issues.", command: "select", result: "ok")
        let head = Readout.split(Readout.render(r).text).headline
        XCTAssertEqual(Readout.spoken(head), "Select issues.")
        XCTAssertNil(Readout.spoken("Transcribing…"))
        XCTAssertNil(Readout.spoken("“unterminated"))
        XCTAssertNil(Readout.spoken("“"))
    }

    func testKeyLabelUsesMenuGlyphs() {
        XCTAssertEqual(Readout.keyLabel("ctrl+option+d"), "⌃ ⌥ D")
        XCTAssertEqual(Readout.keyLabel("option+space"), "⌥ Space")
        XCTAssertEqual(Readout.keyLabel("cmd+shift+f5"), "⌘ ⇧ F5")
        XCTAssertEqual(Readout.keyLabel(HotkeySpec.defaultDictation.description), "⌃ ⌥ D")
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

    func testVoiceDetectorRejectShowsScoreNotText() {
        // #33: wrongly dropped quiet speech must be visible, the phantom text must not.
        var r = rec("you", "empty", "skipped: audio noSpeech")
        r.voiceScore = 0.12
        let out = Readout.render(r, voiceThreshold: 0.5)
        XCTAssertEqual(out.text, "No speech heard\nvoice 0.12 · threshold 0.5")
        XCTAssertEqual(out.state, .refused, "#36: nothing done on purpose")
        XCTAssertNil(Readout.spoken(Readout.split(out.text).headline), "not tagged YOU: it isn't a transcript")
        XCTAssertFalse(out.text.contains("you"))
        XCTAssertEqual(Readout.render(r).text, "No speech heard\nvoice 0.12")
        r.voiceScore = nil
        XCTAssertEqual(Readout.render(r).text, "No speech heard")
    }

    func testVoiceCancelShowsCancelled() {
        let out = Readout.render(rec("cancel", "empty", "skipped: cancelled by voice"))
        XCTAssertEqual(out.text, "Cancelled: recording discarded")
        XCTAssertEqual(out.state, .refused)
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

final class ReadoutStyleTests: XCTestCase {
    func testEveryStateHasADistinctCaption() {
        let captions = ReadoutState.allCases.map(\.caption)
        XCTAssertEqual(Set(captions).count, ReadoutState.allCases.count)
        XCTAssertFalse(captions.contains(""))
    }

    func testSplitTakesTheFirstLineAsHeadline() {
        let r = Readout.split("“open signal”\nswitchTo → Signal: ok  (120 ms)")
        XCTAssertEqual(r.headline, "“open signal”")
        XCTAssertEqual(r.detail, "switchTo → Signal: ok  (120 ms)")
    }

    func testSplitOneLineHasNoDetail() {
        XCTAssertEqual(Readout.split("Transcribing…").headline, "Transcribing…")
        XCTAssertNil(Readout.split("Transcribing…").detail)
        XCTAssertNil(Readout.split("trailing\n  \n").detail)
        XCTAssertEqual(Readout.split("trailing\n  \n").headline, "trailing")
    }

    func testRenderedRecordsSplitIntoTranscriptAndOutcome() {
        var r = ActionRecord(time: Date(), transcript: "pick 7", command: "pick", result: "ok")
        r.matched = "Reply"
        let parts = Readout.split(Readout.render(r).text)
        XCTAssertEqual(parts.headline, "“pick 7”")
        XCTAssertEqual(parts.detail, "pick → Reply: ok")
    }

    func testVersionLine() {
        XCTAssertEqual(Readout.versionLine(short: "0.1.0", git: "a9fca4b"), "Version 0.1.0 (a9fca4b)")
        XCTAssertEqual(Readout.versionLine(short: "0.1.0", git: "v0.1.0-3-gabc1234-dirty"), "Version 0.1.0 (v0.1.0-3-gabc1234-dirty)")
        XCTAssertEqual(Readout.versionLine(short: "0.1.0", git: nil), "Version 0.1.0")
        XCTAssertEqual(Readout.versionLine(short: "0.1.0", git: ""), "Version 0.1.0")
        XCTAssertEqual(Readout.versionLine(short: nil, git: "abc"), "Development build (not bundled)")
        XCTAssertEqual(Readout.versionLine(short: "", git: nil), "Development build (not bundled)")
    }
}

final class AboutCommandTests: XCTestCase {
    func testSpokenAboutParses() {
        let g = CommandGrammar()
        for t in ["About Zipsqueal", "about zipsqueal.", "About zip squeal", "about zipsquil"] {
            XCTAssertEqual(g.parse(t), .about, t)
        }
        XCTAssertNotEqual(g.parse("about"), .about)
        XCTAssertFalse(Command.about.needsAccessibility)
        XCTAssertEqual(Command.about.logName, "about")
    }
}
