import XCTest
@testable import ZipsquealCore

final class CommandParserTests: XCTestCase {
    func testVerbsWithWhisperCasingAndPunctuation() {
        XCTAssertEqual(CommandParser.parse("Switch to Brave."), .switchTo(app: "brave"))
        XCTAssertEqual(CommandParser.parse(" go to Signal!"), .switchTo(app: "signal"))
        XCTAssertEqual(CommandParser.parse("Focus Obsidian"), .switchTo(app: "obsidian"))
        XCTAssertEqual(CommandParser.parse("Window, Daily notes."), .window(title: "daily notes"))
        XCTAssertEqual(CommandParser.parse("Click Send."), .click(label: "send"))
        XCTAssertEqual(CommandParser.parse("press new chat"), .click(label: "new chat"))
        XCTAssertEqual(CommandParser.parse("Click on Send."), .click(label: "send"))
    }

    func testFieldCommands() {
        XCTAssertEqual(CommandParser.parse("Next field."), .nextField)
        XCTAssertEqual(CommandParser.parse("Previous field"), .previousField)
        XCTAssertEqual(CommandParser.parse("prev field"), .previousField)
        // Only the exact phrase is a field command.
        XCTAssertEqual(CommandParser.parse("next field please"), .noMatch(text: "next field please"))
    }

    func testTypeKeepsOriginalText() {
        XCTAssertEqual(CommandParser.parse("Type, Hello there, Bob."), .type(text: "Hello there, Bob."))
        XCTAssertEqual(CommandParser.parse("type: ls -la"), .type(text: "ls -la"))
        XCTAssertEqual(CommandParser.parse("Type."), .empty)
        XCTAssertEqual(CommandParser.parse("type,hello"), .type(text: "hello"))
        XCTAssertEqual(CommandParser.parse("type. Hello there, see you at 5."), .type(text: "Hello there, see you at 5."))
    }

    func testVerbWithoutTargetIsEmpty() {
        XCTAssertEqual(CommandParser.parse("Click."), .empty)
        XCTAssertEqual(CommandParser.parse("switch to"), .empty)
    }

    // Owner run 1: running apps on the owner's Mac.
    let apps = ["Finder", "Brave Browser", "Buzz", "Signal", "Hermes", "Obsidian", "cmux", "Terminal"]

    func testPlainSpeechIsNoMatchNotDictation() {
        XCTAssertEqual(CommandParser.parse("hello there", appNames: apps), .noMatch(text: "hello there"))
        XCTAssertEqual(CommandParser.parse("Sounds good, see you then.", appNames: apps),
                       .noMatch(text: "Sounds good, see you then."))
        // Run 1: typed into Hermes while the owner was trying to get out.
        XCTAssertEqual(CommandParser.parse("Defocus and put.", appNames: apps), .noMatch(text: "Defocus and put."))
    }

    func testLoneAppNameSwitches() {
        // Run 1 transcripts that were typed into cmux, Finder and Hermes.
        for t in ["Signal.", "Signal,", "Obsidian.", "Hermes."] {
            guard case .switchTo = CommandParser.parse(t, appNames: apps) else {
                return XCTFail("\(t) should switch")
            }
        }
        XCTAssertEqual(CommandParser.parse("Signal.", appNames: apps), .switchTo(app: "signal"))
        XCTAssertEqual(CommandParser.parse("Brave", appNames: apps), .switchTo(app: "brave"))
        // Not running: no switch, nothing typed.
        XCTAssertEqual(CommandParser.parse("Safari.", appNames: apps), .noMatch(text: "Safari."))
        // No app list (e.g. before launch): never guesses.
        XCTAssertEqual(CommandParser.parse("Signal."), .noMatch(text: "Signal."))
    }

    func testLoneWordThatIsNotAnApp() {
        XCTAssertEqual(CommandParser.parse("Yeah.", appNames: apps), .noMatch(text: "Yeah."))
        XCTAssertEqual(CommandParser.parse("Fine.", appNames: apps), .noMatch(text: "Fine."))
    }

    func testOpenIsGoTo() {
        // Run 1: "Open Terminal." was typed into cmux.
        XCTAssertEqual(CommandParser.parse("Open Terminal.", appNames: apps), .switchTo(app: "terminal"))
        XCTAssertEqual(CommandParser.parse("Go To Hermes."), .switchTo(app: "hermes"))
    }

    func testEscapeAndUnfocus() {
        XCTAssertEqual(CommandParser.parse("Escape."), .escape)
        XCTAssertEqual(CommandParser.parse("cancel"), .escape)
        XCTAssertEqual(CommandParser.parse("Press escape!"), .escape)
        XCTAssertEqual(CommandParser.parse("Unfocus."), .unfocus)
        XCTAssertEqual(CommandParser.parse("Defocus"), .unfocus)
    }

    func testTypeIsTheOnlyCommandThatTypes() {
        XCTAssertEqual(CommandParser.parse("type hello", appNames: apps), .type(text: "hello"))
        XCTAssertEqual(CommandParser.parse("Type Signal.", appNames: apps), .type(text: "Signal."))
    }

    func testDictationKeyTypesWhatWasSaid() {
        XCTAssertEqual(CommandParser.dictation("Signal."), .dictation(text: "Signal."))
        XCTAssertEqual(CommandParser.dictation(" Meet at www.example.com "), .dictation(text: "Meet at www.example.com"))
        XCTAssertEqual(CommandParser.dictation("[BLANK_AUDIO]"), .empty)
    }

    func testRunOneHallucinationsAreSkipped() {
        // Every one of these came from near-silence in owner run 1.
        let invented = [
            "Subs by www.zeoranger.co.uk",
            "and the other side.",
            "Go to www.beadaholique.com to purchase beading supplies",
            "...",
        ]
        for t in invented {
            XCTAssertEqual(CommandParser.parse(t, appNames: apps), .empty, t)
        }
        // With the dictation key held, the distinctive ones are still
        // dropped. "and the other side." is ordinary English there; the
        // audio gate (it came from 0-187 ms of audio) is what stops it.
        for t in ["Subs by www.zeoranger.co.uk", "Go to www.beadaholique.com to purchase beading supplies", "..."] {
            XCTAssertEqual(CommandParser.dictation(t), .empty, t)
        }
    }

    func testWebAddressesInExplicitCommandsSurvive() {
        // Review of 8e77c5c: a blanket ".com" filter emptied these.
        XCTAssertEqual(CommandParser.parse("type example.com", appNames: apps), .type(text: "example.com"))
        XCTAssertEqual(CommandParser.parse("click example.com", appNames: apps), .click(label: "example com"))
        XCTAssertEqual(CommandParser.parse("type see www.example.co.uk", appNames: apps), .type(text: "see www.example.co.uk"))
        // ...while the run-1 ad is still dropped.
        XCTAssertEqual(CommandParser.parse("Go to www.beadaholique.com to purchase beading supplies", appNames: apps), .empty)
    }

    func testOrdinarySpeechMentioningCaptionsSurvives() {
        // Review of 54bfcd5: a bare "captions by" match emptied these.
        let s = "please enable captions by default"
        XCTAssertEqual(CommandParser.parse("type " + s, appNames: apps), .type(text: s))
        XCTAssertEqual(CommandParser.dictation(s), .dictation(text: s))
        XCTAssertEqual(CommandParser.dictation("Captions by default are on."), .dictation(text: "Captions by default are on."))
        XCTAssertEqual(CommandParser.dictation("subs by the end of the week"), .dictation(text: "subs by the end of the week"))
    }

    func testCreditLinesAreDropped() {
        // Observed in run 1, and whisper's best-known general one.
        for t in ["Subs by www.zeoranger.co.uk", "Subtitles by the Amara.org community", "Captions by example.tv"] {
            XCTAssertEqual(CommandParser.parse(t), .empty, t)
            XCTAssertEqual(CommandParser.dictation(t), .empty, t)
        }
    }

    func testDictationKeepsCommonPhrases() {
        // With the dictation key held, these are what the speaker meant.
        XCTAssertEqual(CommandParser.dictation("Thank you."), .dictation(text: "Thank you."))
        XCTAssertEqual(CommandParser.dictation("you"), .dictation(text: "you"))
        XCTAssertEqual(CommandParser.dictation("and the other side."), .dictation(text: "and the other side."))
        // In command mode they are dropped quietly (they would be no-match anyway).
        XCTAssertEqual(CommandParser.parse("Thank you."), .empty)
    }

    func testHallucinationFilterKeepsRealSpeech() {
        XCTAssertFalse(Hallucination.isLikely("go to the other window"))
        XCTAssertFalse(Hallucination.isLikely("Go to Hermes."))
        XCTAssertFalse(Hallucination.isLikely("thank you for the help", inCommandMode: false))
    }

    func testWhisperNonSpeechMarkers() {
        XCTAssertEqual(CommandParser.parse("[BLANK_AUDIO]"), .empty)
        XCTAssertEqual(CommandParser.parse(" (silence) "), .empty)
        XCTAssertEqual(CommandParser.parse("[Music] click send"), .click(label: "send"))
        XCTAssertEqual(CommandParser.parse("*keyboard clicking*"), .empty)
        XCTAssertEqual(CommandParser.parse(""), .empty)
    }

    func testNormalizeWords() {
        XCTAssertEqual(Normalize.words("Don't Café—cmux.app"), ["dont", "cafe", "cmux", "app"])
    }
}

final class HotkeySpecTests: XCTestCase {
    func testDefaultIsOptionSpace() {
        XCTAssertEqual(HotkeySpec.default.keyCode, 49)
        XCTAssertEqual(HotkeySpec.default.modifiers, HotkeySpec.optionKey)
    }

    func testParse() throws {
        let h = try HotkeySpec.parse("Ctrl + Shift + F5")
        XCTAssertEqual(h.keyCode, 96)
        XCTAssertEqual(h.modifiers, HotkeySpec.controlKey | HotkeySpec.shiftKey)
        XCTAssertEqual(try HotkeySpec.parse("cmd+option+k").keyCode, 40)
    }

    func testRejects() {
        XCTAssertThrowsError(try HotkeySpec.parse("space")) { XCTAssertEqual($0 as? HotkeySpec.ParseError, .noModifier) }
        XCTAssertThrowsError(try HotkeySpec.parse("option")) { XCTAssertEqual($0 as? HotkeySpec.ParseError, .noKey) }
        XCTAssertThrowsError(try HotkeySpec.parse("option+a+b")) { XCTAssertEqual($0 as? HotkeySpec.ParseError, .twoKeys) }
        XCTAssertThrowsError(try HotkeySpec.parse("hyper+space")) {
            XCTAssertEqual($0 as? HotkeySpec.ParseError, .unknownToken("hyper"))
        }
    }
}

final class FieldStepTests: XCTestCase {
    func testStep() {
        XCTAssertNil(stepFieldIndex(count: 0, current: nil, forward: true))
        XCTAssertEqual(stepFieldIndex(count: 3, current: nil, forward: true), 0)
        XCTAssertEqual(stepFieldIndex(count: 3, current: nil, forward: false), 2)
        XCTAssertEqual(stepFieldIndex(count: 3, current: 2, forward: true), 0)
        XCTAssertEqual(stepFieldIndex(count: 3, current: 0, forward: false), 2)
        XCTAssertEqual(stepFieldIndex(count: 3, current: 1, forward: true), 2)
    }
}

final class ActionRecordTests: XCTestCase {
    func testJSONLineIsOneLineAndRoundTrips() throws {
        var r = ActionRecord(time: Date(timeIntervalSince1970: 1_800_000_000), transcript: "Click\nSend",
                             command: "click", result: "ok")
        r.timings.releaseToActionMs = 412.5
        let line = r.jsonLine()
        XCTAssertFalse(line.contains("\n"))
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        XCTAssertEqual(try dec.decode(ActionRecord.self, from: Data(line.utf8)), r)
    }

    func testVocabularyPromptIsCapped() {
        let p = vocabularyPrompt(appNames: Array(repeating: "Obsidian", count: 200), maxChars: 120)
        XCTAssertLessThanOrEqual(p.count, 120)
        XCTAssertTrue(p.contains("Obsidian"))
    }
}
