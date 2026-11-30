import XCTest
@testable import ZipsquealCore

final class ConfigLoadTests: XCTestCase {
    private func load(_ s: String) -> Result<Config, ConfigIssues> { ConfigLoader.load(s) }
    private func issues(_ s: String) -> [ConfigIssue] {
        if case let .failure(e) = load(s) { return e.issues }
        XCTFail("expected issues")
        return []
    }
    private func ok(_ s: String, file: StaticString = #filePath, line: UInt = #line) -> Config {
        switch load(s) {
        case let .success(c): return c
        case let .failure(e):
            XCTFail("unexpected issues:\n\(e)", file: file, line: line)
            return .defaults
        }
    }

    func testOldDefaultFileGetsNewPhrases() {
        // #21: the owner's file, written by 0.1.0's `config init`, spells out
        // the old unfocus list. It must still accept "unfocused".
        let c = ok(#"{"version":1,"phrases":{"unfocus":["unfocus","defocus","blur"],"escape":["escape","press escape","cancel"]}}"#)
        XCTAssertEqual(c.phrases[.unfocus], Config.defaults.phrases[.unfocus])
        XCTAssertEqual(CommandGrammar(config: c).parse("Unfocused."), .unfocus)
        XCTAssertEqual(CommandGrammar(config: c).parse("Escaped."), .escape)
        // A list the user really changed is kept as is.
        let u = ok(#"{"version":1,"phrases":{"unfocus":["unfocus","leave field"]}}"#)
        XCTAssertEqual(u.phrases[.unfocus], [["unfocus"], ["leave", "field"]])
        XCTAssertEqual(CommandGrammar(config: u).parse("Unfocused."), .noMatch(text: "Unfocused."))
    }

    func testNewDefaultVariantsYieldToExistingBindings() {
        // Review of 88399bc: a 0.1.0 file with the shipped unfocus list and a
        // user macro on "unfocused" must keep loading, and keep its macro.
        let text = #"{"version":1,"phrases":{"unfocus":["unfocus","defocus","blur"]},"commands":[{"say":["unfocused"],"keys":"cmd+t"}]}"#
        let c = ok(text)
        let g = CommandGrammar(config: c)
        XCTAssertEqual(g.parse("Unfocused."), .macro(0))
        XCTAssertEqual(g.parse("defocused"), .unfocus, "an unclaimed new variant still works")
        XCTAssertEqual(g.parse("unfocus"), .unfocus)
        // Same without a phrases section at all.
        let d = ok(#"{"version":1,"commands":[{"say":["escaped"],"keys":"cmd+e"}]}"#)
        XCTAssertEqual(CommandGrammar(config: d).parse("Escaped."), .macro(0))
        XCTAssertEqual(CommandGrammar(config: d).parse("escape"), .escape)
        // Every phrase case must be in builtInBefore21 or be newer: guard
        // against a future case accidentally inheriting "already built in".
        for ph in Config.Phrase.allCases where Config.builtInBefore21[ph] != nil {
            XCTAssertTrue(Config.builtInBefore21[ph]!.isSubset(of: Set(Config.defaults.phrases[ph] ?? [])), "\(ph)")
        }
        // A configured app alias keeps switching apps (review of c90c88d).
        let a = ok(#"{"version":1,"apps":[{"name":"Signal","aliases":["unfocused"]}]}"#)
        XCTAssertEqual(CommandGrammar(config: a).parse("Unfocused.", appNames: ["Signal"]), .switchTo(app: "Signal"))
        XCTAssertEqual(CommandGrammar(config: a).parse("defocused", appNames: ["Signal"]), .unfocus)
        // With bare app names off the alias only works after a verb, so the
        // built-in phrase can have the bare word.
        let off = ok(#"{"version":1,"bareAppNames":false,"apps":[{"name":"Signal","aliases":["unfocused"]}]}"#)
        XCTAssertEqual(CommandGrammar(config: off).parse("Unfocused.", appNames: ["Signal"]), .unfocus)
        XCTAssertEqual(CommandGrammar(config: off).parse("go to unfocused", appNames: ["Signal"]), .switchTo(app: "Signal"))
        // A user verb that a new default phrase would shadow keeps working.
        let v = ok(#"{"version":1,"verbs":{"switch":["switch to","go to","open","focus","on"]}}"#)
        XCTAssertEqual(CommandGrammar(config: v).parse("on Signal", appNames: ["Signal"]), .switchTo(app: "signal"))
        XCTAssertEqual(CommandGrammar(config: v).parse("on focus"), .switchTo(app: "focus"), "\"on focus\" yields to the user's verb")
        // But a phrase list the user set themselves still collides loudly.
        XCTAssertEqual(issues(#"{"version":1,"phrases":{"unfocus":["unfocused"]},"commands":[{"say":["unfocused"],"keys":"cmd+t"}]}"#).count, 1)
    }

    func testDefaultFileLeavesVerbsAndPhrasesOut() throws {
        let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(ConfigLoader.defaultFileText().utf8)) as? [String: Any])
        XCTAssertNil(obj["verbs"])
        XCTAssertNil(obj["phrases"])
    }

    func testShippedDefaultFilePasses() {
        let c = ok(ConfigLoader.defaultFileText())
        XCTAssertEqual(c.verbs[.switch], Config.defaults.verbs[.switch])
        XCTAssertEqual(c.phrases[.escape], Config.defaults.phrases[.escape])
        XCTAssertEqual(c.commandHotkey, .default)
        XCTAssertEqual(c.commands.count, 3)
        XCTAssertEqual(c.apps.first?.name, "cmux")
    }

    func testMinimalFileIsDefaults() {
        let c = ok(#"{ "version": 1 }"#)
        XCTAssertEqual(c.verbs[.click], Config.defaults.verbs[.click])
        XCTAssertTrue(c.commands.isEmpty)
    }

    func testSyntaxErrorHasLineAndColumn() {
        // A missing colon. (Foundation tolerates trailing commas, so they
        // are not a test of syntax errors.)
        let text = "{\n  \"version\": 1,\n  \"apps\": [ { \"name\" \"cmux\" } ]\n}\n"
        let i = issues(text)
        XCTAssertEqual(i.count, 1)
        XCTAssertTrue(i[0].message.hasPrefix("not valid JSON"))
        XCTAssertEqual(i[0].position?.line, 3)
        XCTAssertTrue(i[0].description.hasPrefix("3:"), i[0].description)
    }

    func testBadFilesAreRejectedNotCrashing() {
        for bad in ["", "[]", "42", "null", "{", #"{"version": "1"}"#, #"{"version": true}"#, "\u{0}"] {
            if case .success = load(bad) { XCTFail("accepted \(bad.debugDescription)") }
        }
    }

    func testUnknownKeyPointsAtIt() {
        let text = """
        {
          "version": 1,
          "comands": []
        }
        """
        let i = issues(text)
        XCTAssertEqual(i.map(\.path), ["comands"])
        XCTAssertEqual(i[0].position?.description, "3:14")
        XCTAssertTrue(i[0].description.hasPrefix("3:14 comands: unknown key"))
    }

    func testRiskyKeysNeedConfirm() {
        let text = """
        {
          "version": 1,
          "commands": [
            { "say": ["close tab"], "keys": "cmd+w" },
            { "say": ["quit it"], "keys": "cmd+q", "confirm": true },
            { "say": ["wipe"], "keys": "delete" }
          ]
        }
        """
        let i = issues(text)
        XCTAssertEqual(i.map(\.path), ["commands[0].keys", "commands[2].keys"])
        XCTAssertEqual(i[0].position?.line, 4)
        XCTAssertTrue(i[0].message.contains("confirm"))
    }

    func testMacroNeedsExactlyOneOfKeysOrAction() {
        let i = issues(#"{"version":1,"commands":[{"say":["a"]},{"say":["b"],"keys":"cmd+t","action":"escape"}]}"#)
        XCTAssertEqual(i.map(\.path), ["commands[0]", "commands[1]"])
    }

    func testNoShellAction() {
        let i = issues(#"{"version":1,"commands":[{"say":["deploy"],"action":{"shell":"rm -rf ~"}}]}"#)
        XCTAssertEqual(i.map(\.path), ["commands[0].action.shell"])
        XCTAssertEqual(issues(#"{"version":1,"commands":[{"say":["x"],"action":"run"}]}"#).map(\.path), ["commands[0].action"])
    }

    func testVerbThatIsAPrefixOfAPhraseIsRejected() {
        // A switch verb "show" would swallow "show numbers".
        let i = issues(#"{"version":1,"verbs":{"switch":["show","go to"]}}"#)
        XCTAssertEqual(Set(i.map(\.path)), ["verbs.switch[0]"])
        XCTAssertTrue(i.contains { $0.message.contains("\"show numbers\"") })
        XCTAssertTrue(i.contains { $0.message.contains("\"show hints\"") })
        // The built-in "press" (click) vs "press escape" is fine: it's a default.
        if case .failure = ConfigLoader.load(#"{"version":1,"verbs":{"click":["press","click"]}}"#) {
            XCTFail("a default verb spelled out must not be rejected")
        }
    }

    func testSamePhraseTwiceIsRejected() {
        let i = issues(#"{"version":1,"commands":[{"say":["escape"],"keys":"cmd+t"},{"say":["new tab"],"keys":"cmd+t"},{"say":["New tab!"],"keys":"cmd+n"}]}"#)
        XCTAssertEqual(i.map(\.path), ["commands[0].say[0]", "commands[2].say[0]"])
    }

    func testSameHotkeyTwice() {
        XCTAssertEqual(issues(#"{"version":1,"hotkeys":{"command":"option+space","dictation":"alt+space"}}"#).map(\.path), ["hotkeys"])
        XCTAssertEqual(issues(#"{"version":1,"hotkeys":{"command":"space"}}"#).map(\.path), ["hotkeys.command"])
    }

    func testAllIssuesAreReported() {
        let i = issues(#"{"version":2,"bareAppNames":"yes","vocabulary":[""],"apps":[{"aliases":["x"]}]}"#)
        XCTAssertEqual(Set(i.map(\.path)), ["version", "bareAppNames", "vocabulary[0]", "apps[0].name"])
    }

    func testLocatorPaths() {
        let text = "{\n \"a\": [ 1, { \"b\": \"x\\\"y\" } ],\n \"c\": true\n}"
        let l = JSONLocator(text)
        XCTAssertEqual(l.position(of: "a[1].b")?.description, "2:19")
        XCTAssertEqual(l.position(of: "c")?.description, "3:7")
        XCTAssertEqual(l.position(of: "a[1].missing")?.description, "2:12", "falls back to the parent")
    }
}

extension ConfigLoadTests {
    func testVoiceThreshold() {
        XCTAssertEqual(Config.defaults.voiceThreshold, 0.5)
        XCTAssertEqual(ok(#"{"version":1,"voiceThreshold":0.3}"#).voiceThreshold, 0.3)
        XCTAssertEqual(ok(#"{"version":1,"voiceThreshold":0}"#).voiceThreshold, 0, "0 turns the detector off")
        XCTAssertEqual(ok(#"{"version":1,"voiceThreshold":1}"#).voiceThreshold, 1)
        for bad in ["1.5", "-0.1", "true", "\"0.5\"", "null"] {
            XCTAssertThrowsError(try ConfigLoader.load(#"{"version":1,"voiceThreshold":"# + bad + "}").get(), bad)
        }
        // The default file round-trips with the key in it.
        XCTAssertEqual(ok(ConfigLoader.defaultFileText()).voiceThreshold, 0.5)
    }
}

final class ConfigGrammarTests: XCTestCase {
    let running = ["Finder", "Brave Browser", "Signal", "Hermes", "Obsidian", "cmux", "Terminal"]

    private func grammar(_ json: String, prompt: String? = nil) -> CommandGrammar {
        let res = ConfigLoader.load(json)
        guard case let .success(c) = res else { XCTFail("bad config: \(res)"); return CommandGrammar() }
        return CommandGrammar(config: c, prompt: prompt)
    }

    func testAliases() {
        let g = grammar(#"{"version":1,"apps":[{"name":"cmux","aliases":["seamux","see mux"]}]}"#)
        XCTAssertEqual(g.parse("Seamux.", appNames: running), .switchTo(app: "cmux"))
        XCTAssertEqual(g.parse("go to see mux", appNames: running), .switchTo(app: "cmux"))
        // Not running: a bare alias does nothing.
        XCTAssertEqual(g.parse("Seamux.", appNames: ["Finder"]), .noMatch(text: "Seamux."))
    }

    func testCustomVerbsReplaceDefaults() {
        let g = grammar(#"{"version":1,"verbs":{"switch":["take me to"]}}"#)
        XCTAssertEqual(g.parse("Take me to Signal.", appNames: running), .switchTo(app: "signal"))
        // "go to" is no longer a switch verb, and "go to signal" isn't an app name.
        XCTAssertEqual(g.parse("go to Signal", appNames: running), .noMatch(text: "go to Signal"))
    }

    func testBareAppNamesCanBeTurnedOff() {
        let g = grammar(#"{"version":1,"bareAppNames":false}"#)
        XCTAssertEqual(g.parse("Signal.", appNames: running), .noMatch(text: "Signal."))
    }

    func testPhrasesWinOverVerbPrefixes() {
        // Built-in: "focus" is a switch verb, "unfocus"/"defocus" are phrases;
        // "number" is a pick verb, "numbers" shows them.
        let g = CommandGrammar()
        XCTAssertEqual(g.parse("unfocus", appNames: running), .unfocus)
        XCTAssertEqual(g.parse("Defocus.", appNames: running), .unfocus)
        XCTAssertEqual(g.parse("focus Signal", appNames: running), .switchTo(app: "signal"))
        XCTAssertEqual(g.parse("numbers"), .showNumbers)
        XCTAssertEqual(g.parse("show numbers"), .showNumbers)
        XCTAssertEqual(g.parse("number 7"), .pick(7))
        // A user phrase that starts like a verb still wins.
        let u = grammar(#"{"version":1,"phrases":{"escape":["press the escape key"]}}"#)
        XCTAssertEqual(u.parse("press the escape key"), .escape)
    }

    func testCommonMishearingsOfShortCommands() {
        // #21: the owner said "unfocus", whisper wrote "Unfocused."
        let g = CommandGrammar()
        let running = ["Signal", "Obsidian", "Hermes"]
        for t in ["Unfocused.", "un focus", "On focus.", "defocused", "De-focus."] {
            XCTAssertEqual(g.parse(t, appNames: running), .unfocus, t)
        }
        for t in ["Escaped.", "escape key", "Canceled.", "cancelled"] {
            XCTAssertEqual(g.parse(t, appNames: running), .escape, t)
        }
        XCTAssertEqual(g.parse("Show number."), .showNumbers)
        XCTAssertEqual(g.parse("show the numbers"), .showNumbers)
        XCTAssertEqual(g.parse("Hide number"), .hideNumbers)
        // The switch verb still works, and doesn't take the mishearings.
        XCTAssertEqual(g.parse("focus Signal", appNames: running), .switchTo(app: "signal"))
        XCTAssertEqual(g.parse("focused", appNames: running), .noMatch(text: "focused"))
        // pick still works next to the "show number" phrase.
        XCTAssertEqual(g.parse("number 7"), .pick(7))
    }

    func testMacrosAndScope() {
        let g = grammar(#"{"version":1,"commands":[{"say":["new tab"],"keys":"cmd+t","apps":["Brave Browser"]},{"say":["go back"],"action":{"click":"Back"}}]}"#)
        XCTAssertEqual(g.parse("New tab.", frontApp: "Brave Browser"), .macro(0))
        XCTAssertEqual(g.parse("New tab.", frontApp: "brave browser"), .macro(0))
        XCTAssertEqual(g.parse("New tab.", frontApp: "Signal"), .noMatch(text: "New tab."))
        XCTAssertEqual(g.parse("go back", frontApp: "Signal"), .macro(1), "a macro beats the go-to verb")
        XCTAssertEqual(g.config.commands[1].run, .action(.click(label: "Back")))
    }

    func testPromptEchoIsNoise() {
        let prompt = vocabularyPrompt(appNames: ["Brave Browser", "Signal"])
        let g = CommandGrammar(prompt: prompt)
        // Whisper repeating its prompt from near-silence.
        XCTAssertEqual(g.parse("Go to, click, next field."), .empty)
        XCTAssertEqual(g.parse("next field, escape, show numbers"), .empty)
        XCTAssertEqual(g.parse("Brave Browser, Signal,"), .empty)
        // Real two-word commands that also appear in the prompt still work.
        XCTAssertEqual(g.parse("next field"), .nextField)
        XCTAssertEqual(g.parse("Signal.", appNames: ["Signal"]), .switchTo(app: "signal"))
        XCTAssertEqual(g.parse("switch to Signal", appNames: ["Signal"]), .switchTo(app: "signal"))
    }
}

final class ConfirmGateTests: XCTestCase {
    let close = Config.Macro(say: [["close", "tab"]], run: .keys(try! HotkeySpec.parseCombo("cmd+w")), apps: nil, confirm: true)
    let quit = Config.Macro(say: [["quit", "app"]], run: .keys(try! HotkeySpec.parseCombo("cmd+q")), apps: nil, confirm: true)
    func key(_ m: Config.Macro, rev: Int = 1, pid: Int32 = 100) -> ConfirmGate.Key {
        ConfirmGate.Key(revision: rev, macro: m, targetPID: pid)
    }

    func testSayItTwice() {
        var g = ConfirmGate()
        XCTAssertFalse(g.confirm(key(close), now: 0))
        XCTAssertTrue(g.confirm(key(close), now: 3))
        XCTAssertFalse(g.confirm(key(close), now: 4), "a confirmation is used up")
    }

    func testTooLate() {
        var g = ConfirmGate()
        XCTAssertFalse(g.confirm(key(close), now: 0))
        XCTAssertFalse(g.confirm(key(close), now: 6))
        XCTAssertTrue(g.confirm(key(close), now: 7), "the late one re-armed it")
    }

    func testReloadThatPutsAnotherMacroInTheSlotDoesNotConfirm() {
        // Review of d220197: arm "close tab", reload so "quit app" sits at the
        // same index, say "quit app" once.
        var g = ConfirmGate()
        XCTAssertFalse(g.confirm(key(close, rev: 1), now: 0))
        XCTAssertFalse(g.confirm(key(quit, rev: 2), now: 1))
        // Even the same macro after a reload needs saying twice again.
        var h = ConfirmGate()
        XCTAssertFalse(h.confirm(key(close, rev: 1), now: 0))
        XCTAssertFalse(h.confirm(key(close, rev: 2), now: 1))
        XCTAssertTrue(h.confirm(key(close, rev: 2), now: 2))
    }

    func testSwitchingAppsBetweenRepetitionsDoesNotConfirm() {
        var g = ConfirmGate()
        XCTAssertFalse(g.confirm(key(close, pid: 100), now: 0))
        XCTAssertFalse(g.confirm(key(close, pid: 200), now: 1), "armed for app 100, said again in app 200")
        XCTAssertTrue(g.confirm(key(close, pid: 200), now: 2))
    }

    func testResetDisarms() {
        var g = ConfirmGate()
        XCTAssertFalse(g.confirm(key(close), now: 0))
        g.reset() // e.g. an unconfirmed macro or any other command in between
        XCTAssertFalse(g.confirm(key(close), now: 1))
    }

    func testClockGoingBackwardsDoesNotConfirm() {
        var g = ConfirmGate()
        XCTAssertFalse(g.confirm(key(close), now: 10))
        XCTAssertFalse(g.confirm(key(close), now: 9))
    }
}

final class ConfigSchemaTests: XCTestCase {
    /// The schema in the repo and the validator must agree on the shape.
    func testSchemaMatchesValidatorKeys() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("schema/config.schema.json")
        let schema = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let props = try XCTUnwrap(schema["properties"] as? [String: Any])
        XCTAssertEqual(Set(props.keys), ["version", "note", "hotkeys", "verbs", "phrases", "bareAppNames", "apps", "commands", "vocabulary", "historyLimit", "voiceThreshold"])
        let verbs = try XCTUnwrap((props["verbs"] as? [String: Any])?["properties"] as? [String: Any])
        XCTAssertEqual(Set(verbs.keys).subtracting(["note"]), Set(Config.Verb.allCases.map(\.rawValue)))
        let phrases = try XCTUnwrap((props["phrases"] as? [String: Any])?["properties"] as? [String: Any])
        XCTAssertEqual(Set(phrases.keys).subtracting(["note"]), Set(Config.Phrase.allCases.map(\.rawValue)))
    }
}
