import XCTest
@testable import ZipsquealCore

final class HotkeyConfigTests: XCTestCase {
    private func load(_ s: String) -> Result<Config, ConfigIssues> { ConfigLoader.load(s) }

    func testStringMeansHold() throws {
        let c = try load(#"{"version":1,"hotkeys":{"command":"option+space"}}"#).get()
        XCTAssertEqual(c.commandMode, .hold)
        XCTAssertEqual(c.dictationMode, .hold)
    }

    func testObjectForms() throws {
        let c = try load(#"{"version":1,"hotkeys":{"command":{"keys":"option+space","mode":"hold"},"dictation":{"keys":"ctrl+option+d","mode":"toggle","maxSeconds":90}}}"#).get()
        XCTAssertEqual(c.commandMode, .hold)
        XCTAssertEqual(c.dictationMode, .toggle(maxSeconds: 90))
        XCTAssertEqual(c.dictationHotkey.description, "ctrl+option+d")
        let d = try load(#"{"version":1,"hotkeys":{"dictation":{"keys":"ctrl+option+d","mode":"toggle"}}}"#).get()
        XCTAssertEqual(d.dictationMode, .toggle(maxSeconds: HotkeyMode.defaultMaxSeconds))
    }

    func testBadObjects() {
        func paths(_ s: String) -> [String] {
            if case let .failure(e) = load(s) { return e.issues.map(\.path) }
            return []
        }
        XCTAssertEqual(paths(#"{"version":1,"hotkeys":{"command":{"keys":"option+space","mode":"push"}}}"#), ["hotkeys.command.mode"])
        XCTAssertEqual(paths(#"{"version":1,"hotkeys":{"command":{"keys":"option+space","maxSeconds":30}}}"#), ["hotkeys.command.maxSeconds"])
        XCTAssertEqual(paths(#"{"version":1,"hotkeys":{"command":{"keys":"option+space","mode":"toggle","maxSeconds":0}}}"#), ["hotkeys.command.maxSeconds"])
        XCTAssertEqual(paths(#"{"version":1,"hotkeys":{"command":{"keys":"option+space","mode":"toggle","maxSeconds":true}}}"#), ["hotkeys.command.maxSeconds"])
        XCTAssertEqual(paths(#"{"version":1,"hotkeys":{"command":{"keys":"space"}}}"#), ["hotkeys.command.keys"])
        XCTAssertEqual(paths(#"{"version":1,"hotkeys":{"command":{"mode":"hold"}}}"#), ["hotkeys.command.keys"])
        XCTAssertEqual(paths(#"{"version":1,"hotkeys":{"command":{"keys":"option+space","colour":"red"}}}"#), ["hotkeys.command.colour"])
        XCTAssertEqual(paths(#"{"version":1,"hotkeys":{"command":7}}"#), ["hotkeys.command"])
    }
}

final class ConfigEditorTests: XCTestCase {
    let opt = try! HotkeySpec.parse("option+space")
    let ctrl = try! HotkeySpec.parse("ctrl+option+d")
    let f5 = try! HotkeySpec.parse("cmd+shift+f5")

    // #31: "session" mode loads, rejects maxSeconds, and round-trips through Settings' editor.
    func testSessionMode() throws {
        let c = try ConfigLoader.load(#"{"version":1,"hotkeys":{"command":{"keys":"option+space","mode":"session"}}}"#).get()
        XCTAssertEqual(c.commandMode, .session)
        XCTAssertEqual(c.commandMode, .session(maxSeconds: 0, idleSeconds: 0), "#46: no limits by default")
        let capped = try ConfigLoader.load(#"{"version":1,"hotkeys":{"command":{"keys":"option+space","mode":"session","maxSeconds":1800,"idleSeconds":20}}}"#).get()
        XCTAssertEqual(capped.commandMode, .session(maxSeconds: 1800, idleSeconds: 20))
        let off = try ConfigLoader.load(#"{"version":1,"hotkeys":{"command":{"keys":"option+space","mode":"session","maxSeconds":0,"idleSeconds":0}}}"#).get()
        XCTAssertEqual(off.commandMode, .session(maxSeconds: 0, idleSeconds: 0))
        for bad in [#"{"version":1,"hotkeys":{"command":{"keys":"option+space","mode":"session","maxSeconds":30}}}"#,
                    #"{"version":1,"hotkeys":{"command":{"keys":"option+space","mode":"session","maxSeconds":100000}}}"#,
                    #"{"version":1,"hotkeys":{"command":{"keys":"option+space","mode":"session","idleSeconds":2}}}"#,
                    #"{"version":1,"hotkeys":{"command":{"keys":"option+space","mode":"toggle","idleSeconds":20}}}"#,
                    #"{"version":1,"hotkeys":{"command":{"keys":"option+space","mode":"session","maxSeconds":true}}}"#,
                    #"{"version":1,"hotkeys":{"command":{"keys":"option+space","mode":"forever"}}}"#] {
            if case .success = ConfigLoader.load(bad) { XCTFail(bad) }
        }
        let out = try ConfigEditor.settingHotkeys(in: #"{"version":1}"#,
                                                  command: ConfigEditor.HotkeyChoice(keys: c.commandHotkey, mode: HotkeyMode.session(maxSeconds: 900, idleSeconds: 30)),
                                                  dictation: ConfigEditor.HotkeyChoice(keys: c.dictationHotkey, mode: HotkeyMode.hold)).get()
        let back: HotkeyMode = try ConfigLoader.load(out).get().commandMode
        XCTAssertEqual(back, HotkeyMode.session(maxSeconds: 900, idleSeconds: 30))
    }

    func testKeepsEverythingElse() throws {
        let text = """
        {
          "version": 1,
          "note": "mine",
          "hotkeys": { "command": "option+space", "note": "keep me" },
          "apps": [ { "name": "cmux", "aliases": ["seamux"], "note": "alias note" } ],
          "commands": [ { "say": ["new tab"], "keys": "cmd+t" } ]
        }
        """
        let out = try ConfigEditor.settingHotkeys(in: text,
                                                  command: .init(keys: f5, mode: .hold),
                                                  dictation: .init(keys: ctrl, mode: .toggle(maxSeconds: 45))).get()
        let c = try ConfigLoader.load(out).get()
        XCTAssertEqual(c.commandHotkey, f5)
        XCTAssertEqual(c.dictationMode, .toggle(maxSeconds: 45))
        XCTAssertEqual(c.apps.first?.aliases, [["seamux"]])
        XCTAssertEqual(c.commands.count, 1)
        XCTAssertTrue(out.contains("\"note\" : \"mine\""))
        XCTAssertTrue(out.contains("keep me"))
        XCTAssertTrue(out.contains("alias note"))
        // Stable output: the same edit twice gives the same text.
        let again = try ConfigEditor.settingHotkeys(in: out, command: .init(keys: f5, mode: .hold),
                                                    dictation: .init(keys: ctrl, mode: .toggle(maxSeconds: 45))).get()
        XCTAssertEqual(again, out)
    }

    func testRefusesToOverwriteABrokenFile() {
        // A half-finished edit by an agent must survive.
        let broken = #"{"version":1,"comands":[]}"#
        let r = ConfigEditor.settingHotkeys(in: broken, command: .init(keys: opt, mode: .hold), dictation: .init(keys: ctrl, mode: .hold))
        guard case .failure(.currentFileInvalid) = r else { return XCTFail("\(r)") }
        guard case .failure(.currentFileInvalid) = ConfigEditor.settingHotkeys(in: "{", command: .init(keys: opt, mode: .hold), dictation: .init(keys: ctrl, mode: .hold)) else {
            return XCTFail("syntax error must be refused too")
        }
    }

    func testRejectsAnInvalidResult() {
        let r = ConfigEditor.settingHotkeys(in: #"{"version":1}"#, command: .init(keys: opt, mode: .hold), dictation: .init(keys: opt, mode: .hold))
        guard case let .failure(.resultInvalid(i)) = r else { return XCTFail("\(r)") }
        XCTAssertEqual(i.issues.map(\.path), ["hotkeys"])
    }

    func testNoFileYet() throws {
        let out = try ConfigEditor.settingHotkeys(in: nil, command: .init(keys: opt, mode: .hold), dictation: .init(keys: ctrl, mode: .hold)).get()
        XCTAssertEqual(try ConfigLoader.load(out).get().commandHotkey, opt)
    }
}

final class ConfigStoreSaveTests: XCTestCase {
    var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("zsq-save-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: dir) }

    func testSaveKeepsModeAndIsAtomic() throws {
        let url = dir.appendingPathComponent("config.json")
        try Data(#"{"version":1}"#.utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o640], ofItemAtPath: url.path)
        let store = ConfigStore(url: url)
        let stamp = store.currentStamp()
        XCTAssertEqual(store.save(#"{"version":1,"vocabulary":["a"]}"#, ifUnchangedSince: stamp), .saved(stamp: store.currentStamp()))
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), #"{"version":1,"vocabulary":["a"]}"#)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int, 0o640)
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasSuffix(".tmp") }
        XCTAssertEqual(leftovers, [])
    }

    func testNewFileIs0600() throws {
        let url = dir.appendingPathComponent("config.json")
        let store = ConfigStore(url: url)
        guard case .saved = store.save(#"{"version":1}"#, ifUnchangedSince: store.currentStamp()) else { return XCTFail() }
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int, 0o600)
    }

    func testSecondSaveSeesAnEditMadeRightAfterTheFirst() throws {
        // Review of 7ff8e2c: Save, an editor writes, Save again. The second
        // save must use the stamp of what the first one wrote, not a fresh
        // read that would include the editor's change.
        let url = dir.appendingPathComponent("config.json")
        try Data(#"{"version":1}"#.utf8).write(to: url)
        let store = ConfigStore(url: url)
        guard case let .saved(written) = store.save(#"{"version":1,"note":"settings 1"}"#, ifUnchangedSince: store.currentStamp()) else {
            return XCTFail("first save")
        }
        XCTAssertEqual(written, store.currentStamp(), "the returned stamp is the file now on disk")
        Thread.sleep(forTimeInterval: 0.01)
        try Data(#"{"version":1,"note":"editor"}"#.utf8).write(to: url, options: .atomic) // between the two saves
        XCTAssertEqual(store.save(#"{"version":1,"note":"settings 2"}"#, ifUnchangedSince: written), .changedOnDisk)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), #"{"version":1,"note":"editor"}"#)
    }

    func testLostUpdateIsRefused() throws {
        // Settings opened, then an agent edited the file, then Save.
        let url = dir.appendingPathComponent("config.json")
        try Data(#"{"version":1}"#.utf8).write(to: url)
        let store = ConfigStore(url: url)
        let stampAtOpen = store.currentStamp()
        Thread.sleep(forTimeInterval: 0.01)
        try Data(#"{"version":1,"note":"agent edit"}"#.utf8).write(to: url, options: .atomic)
        XCTAssertEqual(store.save(#"{"version":1}"#, ifUnchangedSince: stampAtOpen), .changedOnDisk)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), #"{"version":1,"note":"agent edit"}"#, "the agent's edit survives")
        // An in-place edit is caught too.
        let s2 = store.currentStamp()
        let h = try FileHandle(forWritingTo: url); try h.seekToEnd(); try h.write(contentsOf: Data(" ".utf8)); try h.close()
        XCTAssertEqual(store.save(#"{"version":1}"#, ifUnchangedSince: s2), .changedOnDisk)
    }
}

final class KeyRecorderTests: XCTestCase {
    func testRecordedSpecsRoundTripThroughParse() throws {
        let s = try XCTUnwrap(HotkeySpec.recorded(keyCode: 49, command: false, shift: false, option: true, control: false))
        XCTAssertEqual(s.description, "option+space")
        XCTAssertEqual(try HotkeySpec.parse(s.description), s)
        let t = try XCTUnwrap(HotkeySpec.recorded(keyCode: 2, command: false, shift: false, option: true, control: true))
        XCTAssertEqual(t.description, "ctrl+option+d")
        XCTAssertEqual(try HotkeySpec.parse(t.description), t)
        let u = try XCTUnwrap(HotkeySpec.recorded(keyCode: 96, command: true, shift: true, option: false, control: false))
        XCTAssertEqual(try HotkeySpec.parse(u.description), u)
    }

    func testNoModifierOrUnknownKey() {
        XCTAssertNil(HotkeySpec.recorded(keyCode: 49, command: false, shift: false, option: false, control: false))
        XCTAssertNil(HotkeySpec.recorded(keyCode: 999, command: true, shift: false, option: false, control: false))
    }

    func testEveryKnownCodeHasANameThatParsesBack() throws {
        for (code, name) in HotkeySpec.keyName {
            let spec = try HotkeySpec.parse("cmd+" + name)
            XCTAssertEqual(spec.keyCode, code, name)
        }
    }
}
