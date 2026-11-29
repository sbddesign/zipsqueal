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
        XCTAssertEqual(CommandParser.parse("next field please"), .dictation(text: "next field please"))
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

    func testDictationFallback() {
        XCTAssertEqual(CommandParser.parse("Sounds good, see you then."),
                       .dictation(text: "Sounds good, see you then."))
        XCTAssertEqual(CommandParser.parse("Sounds good", dictationFallback: false), .empty)
    }

    func testVerbMustBeWholeWords() {
        // "switchboard" is not "switch to".
        XCTAssertEqual(CommandParser.parse("switchboard to"), .dictation(text: "switchboard to"))
        XCTAssertEqual(CommandParser.parse("clicking around"), .dictation(text: "clicking around"))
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
