import XCTest
@testable import ZipsquealCore

final class HistoryTests: XCTestCase {
    private var dir: URL!
    private var url: URL { dir.appendingPathComponent("history.json") }

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("zsq-history-\(UUID().uuidString)")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private func entry(_ t: String, _ i: Int = 0) -> HistoryEntry {
        HistoryEntry(time: Date(timeIntervalSince1970: 1_800_000_000 + Double(i)), text: t, mode: "dictation", state: "done", app: "Hermes")
    }

    private func record(_ transcript: String, _ command: String, _ result: String) -> ActionRecord {
        ActionRecord(time: Date(), transcript: transcript, command: command, result: result)
    }

    func testAppendPersistsAndReloads() throws {
        let s = HistoryStore(url: url, limit: 10)
        s.append(entry("hello there", 1))
        s.append(entry("second", 2))
        let again = HistoryStore(url: url, limit: 10)
        XCTAssertEqual(again.entries.map(\.text), ["hello there", "second"])
        XCTAssertEqual(again.last?.text, "second")
        XCTAssertEqual(again.entries[0].time, Date(timeIntervalSince1970: 1_800_000_001))
    }

    func testFileIsOwnerOnly() throws {
        HistoryStore(url: url, limit: 10).append(entry("private"))
        let perms = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(perms?.intValue, 0o600)
    }

    func testLimitKeepsNewest() {
        let s = HistoryStore(url: url, limit: 3)
        for i in 1...5 { s.append(entry("t\(i)", i)) }
        XCTAssertEqual(s.entries.map(\.text), ["t3", "t4", "t5"])
        XCTAssertEqual(HistoryStore(url: url, limit: 3).entries.count, 3)
        // A smaller limit on load trims too.
        XCTAssertEqual(HistoryStore(url: url, limit: 2).entries.map(\.text), ["t4", "t5"])
    }

    func testShrinkingLimitTrimsAndSaves() {
        let s = HistoryStore(url: url, limit: 5)
        for i in 1...5 { s.append(entry("t\(i)", i)) }
        s.setLimit(2)
        XCTAssertEqual(s.entries.map(\.text), ["t4", "t5"])
        XCTAssertEqual(HistoryStore(url: url, limit: 5).entries.map(\.text), ["t4", "t5"])
    }

    func testZeroIsOffAndDeletesTheFile() {
        let s = HistoryStore(url: url, limit: 5)
        s.append(entry("secret"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        s.setLimit(0)
        XCTAssertEqual(s.entries, [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        s.append(entry("not kept"))
        XCTAssertEqual(s.entries, [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testStartingWithZeroDeletesAnOldFile() {
        HistoryStore(url: url, limit: 5).append(entry("old"))
        let s = HistoryStore(url: url, limit: 0)
        XCTAssertEqual(s.entries, [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testClear() {
        let s = HistoryStore(url: url, limit: 5)
        var changes = 0
        s.onChange = { changes += 1 }
        s.append(entry("a"))
        s.clear()
        XCTAssertEqual(s.entries, [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(changes, 2)
    }

    func testCorruptFileStartsEmpty() throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: url)
        let s = HistoryStore(url: url, limit: 5)
        XCTAssertEqual(s.entries, [])
        s.append(entry("fresh"))
        XCTAssertEqual(HistoryStore(url: url, limit: 5).entries.map(\.text), ["fresh"])
    }

    func testWhatGetsKept() {
        // Kept: dictation, commands that ran, commands that matched nothing.
        let ok = HistoryEntry.from(record("Hello, world.", "dictation", "ok"), mode: "dictation")
        XCTAssertEqual(ok?.text, "Hello, world.")
        XCTAssertEqual(ok?.state, "done")
        XCTAssertEqual(HistoryEntry.from(record("what time is it", "no-match", "no-match: nothing done"), mode: "command")?.state, "refused")
        XCTAssertEqual(HistoryEntry.from(record("type hi", "type", "failed: no focused element"), mode: "command")?.state, "error")
        // Not kept: noise, phantoms, blanks, and the history commands.
        XCTAssertNil(HistoryEntry.from(record("Subs by www.zeoranger.co.uk", "empty", "skipped: audio tooShort"), mode: "command"))
        XCTAssertNil(HistoryEntry.from(record("you", "dictation", "skipped: audio tooQuiet"), mode: "dictation"))
        XCTAssertNil(HistoryEntry.from(record("  ", "dictation", "ok"), mode: "dictation"))
        XCTAssertNil(HistoryEntry.from(record("copy last", "copy-last", "ok"), mode: "command"))
        XCTAssertNil(HistoryEntry.from(record("show history", "show-history", "ok"), mode: "command"))
    }

    func testPhrasesParse() {
        let g = CommandGrammar()
        for t in ["Show history.", "history"] { XCTAssertEqual(g.parse(t), .showHistory, t) }
        for t in ["Copy last.", "copy that", "copy the last one"] { XCTAssertEqual(g.parse(t), .copyLast, t) }
        XCTAssertEqual(Command.copyLast.logName, "copy-last")
        XCTAssertEqual(Command.showHistory.logName, "show-history")
        XCTAssertFalse(Command.copyLast.needsAccessibility)
        XCTAssertFalse(Command.showHistory.needsAccessibility)
    }

    func testConfigHistoryLimit() {
        func load(_ v: String) -> Result<Config, ConfigIssues> { ConfigLoader.load("{ \"version\": 1, \"historyLimit\": \(v) }") }
        XCTAssertEqual(Config.defaults.historyLimit, 200)
        XCTAssertEqual(try load("0").get().historyLimit, 0)
        XCTAssertEqual(try load("5000").get().historyLimit, 5000)
        for bad in ["-1", "5001", "1.5", "true", "\"200\"", "null"] {
            guard case let .failure(e) = load(bad) else { return XCTFail("accepted \(bad)") }
            XCTAssertEqual(e.issues.map(\.path), ["historyLimit"], bad)
        }
        XCTAssertEqual(try ConfigLoader.load(ConfigLoader.defaultFileText()).get().historyLimit, 200)
    }
}

final class LogRedactionTests: XCTestCase {
    func testRedactedRecordKeepsNoSpeech() throws {
        var r = ActionRecord(time: Date(timeIntervalSince1970: 1_800_000_000), transcript: "Reply to Maru about dinner",
                             command: "no-match", result: "no-match: nothing done (to press \"Reply to Maru\", say \"click Reply to Maru\")")
        r.target = "Reply to Maru about dinner"
        r.matched = "Reply to Maru"
        r.runnerUp = "Reply all"
        r.frontApp = "Signal"
        r.method = "AXPress"
        r.score = 0.71
        r.timings.releaseToActionMs = 412.5
        r.timings.releaseToTranscriptMs = 300
        let red = r.redactedForLog()
        let line = red.jsonLine()
        for secret in ["Maru", "dinner", "Reply"] { XCTAssertFalse(line.contains(secret), "\(secret) in \(line)") }
        XCTAssertEqual(red.transcript, "(redacted: history off)")
        XCTAssertEqual(red.transcriptChars, 26)
        XCTAssertEqual(red.result, "no-match: nothing done")
        // What debugging and summarize-log.py need is kept.
        let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
        XCTAssertEqual(obj["command"] as? String, "no-match")
        XCTAssertEqual(obj["frontApp"] as? String, "Signal")
        XCTAssertEqual(obj["method"] as? String, "AXPress")
        let t = try XCTUnwrap(obj["timings"] as? [String: Any])
        XCTAssertEqual(t["releaseToActionMs"] as? Double, 412.5)
        XCTAssertEqual(t["releaseToTranscriptMs"] as? Double, 300)
        XCTAssertNotNil(obj["time"])
    }

    func testRedactionKeepsPlainResults() {
        let ok = ActionRecord(time: Date(), transcript: "copy last", command: "copy-last", result: "ok").redactedForLog()
        XCTAssertEqual(ok.result, "ok")
        let amb = ActionRecord(time: Date(), transcript: "click reply", command: "click",
                               result: "ambiguous: 2 matches (Reply, Reply all); nothing done").redactedForLog()
        XCTAssertEqual(amb.result, "ambiguous: 2 matches")
        let failed = ActionRecord(time: Date(), transcript: "hi", command: "dictation", result: "failed: kAXErrorCannotComplete").redactedForLog()
        XCTAssertEqual(failed.result, "failed: kAXErrorCannotComplete")
    }

    func testUnredactedLineHasNoCharCount() {
        XCTAssertFalse(ActionRecord(time: Date(), transcript: "hi", command: "dictation", result: "ok").jsonLine().contains("transcriptChars"))
    }
}

final class HistoryRetentionTests: XCTestCase {
    private var dir: URL!
    private var url: URL { dir.appendingPathComponent("history.json") }

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("zsq-retention-\(UUID().uuidString)")
    }

    override func tearDownWithError() throws {
        // Undo the lock some tests set, then remove.
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)
        try? FileManager.default.removeItem(at: dir)
    }

    private func entry(_ t: String) -> HistoryEntry {
        HistoryEntry(time: Date(), text: t, mode: "dictation", state: "done", app: nil)
    }

    func testLimitLoweredWhileClosedIsWrittenBack() {
        let s = HistoryStore(url: url, limit: 5)
        for i in 1...5 { s.append(entry("t\(i)")) }
        // Launch 2 with a lower limit, nothing appended.
        _ = HistoryStore(url: url, limit: 2)
        // Launch 3 with a higher limit: the dropped entries must not return.
        XCTAssertEqual(HistoryStore(url: url, limit: 5).entries.map(\.text), ["t4", "t5"])
    }

    func testFailedClearKeepsEntriesAndReportsThenRetries() throws {
        let s = HistoryStore(url: url, limit: 5)
        s.append(entry("secret"))
        // A read-only folder makes the delete fail.
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dir.path)
        XCTAssertFalse(s.clear())
        XCTAssertEqual(s.entries.map(\.text), ["secret"], "list emptied though the file is still there")
        XCTAssertNotNil(s.fileError)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        // Retry after the lock is gone.
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)
        XCTAssertTrue(s.clear())
        XCTAssertEqual(s.entries, [])
        XCTAssertNil(s.fileError)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testStartupWithHistoryOffReportsAFailedDelete() throws {
        HistoryStore(url: url, limit: 5).append(entry("old"))
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dir.path)
        let s = HistoryStore(url: url, limit: 0)
        XCTAssertNotNil(s.fileError)
        XCTAssertEqual(s.entries, [])
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)
        XCTAssertTrue(s.clear())
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testMissingFileIsNotAnError() {
        let s = HistoryStore(url: url, limit: 0)
        XCTAssertNil(s.fileError)
        XCTAssertTrue(s.clear())
    }

    func testRefusesToDeleteADirectory() throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let inside = url.appendingPathComponent("keep.txt")
        try Data("keep".utf8).write(to: inside)
        let off = HistoryStore(url: url, limit: 0)
        XCTAssertNotNil(off.fileError)
        XCTAssertTrue(FileManager.default.fileExists(atPath: inside.path), "deleted a folder recursively")
        let on = HistoryStore(url: url, limit: 5)
        on.append(entry("x"))
        XCTAssertNotNil(on.fileError)
        XCTAssertFalse(on.clear())
        XCTAssertTrue(FileManager.default.fileExists(atPath: inside.path))
    }

    func testFailedSaveIsReported() throws {
        let s = HistoryStore(url: url, limit: 5)
        s.append(entry("a"))
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dir.path)
        s.append(entry("b"))
        XCTAssertNotNil(s.fileError)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)
        s.append(entry("c"))
        XCTAssertNil(s.fileError)
        XCTAssertEqual(HistoryStore(url: url, limit: 5).entries.map(\.text), ["a", "b", "c"])
    }
}

final class HistoryFailurePathTests: XCTestCase {
    private var dir: URL!
    private var url: URL { dir.appendingPathComponent("history.json") }
    private let fm = FileManager.default

    override func setUpWithError() throws {
        dir = fm.temporaryDirectory.appendingPathComponent("zsq-fail-\(UUID().uuidString)")
    }

    override func tearDownWithError() throws {
        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)
        try? fm.removeItem(at: dir)
    }

    private func lock(_ mode: Int) throws { try fm.setAttributes([.posixPermissions: mode], ofItemAtPath: dir.path) }

    private func entry(_ t: String) -> HistoryEntry {
        HistoryEntry(time: Date(), text: t, mode: "dictation", state: "done", app: nil)
    }

    func testRetryAfterFailedSaveSavesAndDeletesNothing() throws {
        let s = HistoryStore(url: url, limit: 5)
        s.append(entry("a"))
        try lock(0o555)
        s.append(entry("b"))
        XCTAssertEqual(s.failedOp, .save)
        try lock(0o755)
        // Retry without recording anything new.
        XCTAssertTrue(s.retry())
        XCTAssertNil(s.fileError)
        XCTAssertNil(s.failedOp)
        XCTAssertEqual(s.entries.map(\.text), ["a", "b"])
        XCTAssertEqual(HistoryStore(url: url, limit: 5).entries.map(\.text), ["a", "b"])
    }

    func testRetryAfterFailedDeleteDeletes() throws {
        let s = HistoryStore(url: url, limit: 5)
        s.append(entry("a"))
        try lock(0o555)
        XCTAssertFalse(s.clear())
        XCTAssertEqual(s.failedOp, .delete)
        try lock(0o755)
        XCTAssertTrue(s.retry())
        XCTAssertEqual(s.entries, [])
        XCTAssertFalse(fm.fileExists(atPath: url.path))
    }

    func testLastIsNilWhileOffEvenIfDeleteFailed() throws {
        let s = HistoryStore(url: url, limit: 5)
        s.append(entry("secret"))
        try lock(0o555)
        s.setLimit(0)
        XCTAssertNotNil(s.fileError)
        XCTAssertFalse(s.entries.isEmpty, "precondition: the failed delete kept the entries")
        XCTAssertNil(s.last, "copy last would hand back a transcript after history was turned off")
        // The window and both copy paths see nothing either.
        XCTAssertEqual(s.visibleEntries, [])
        XCTAssertFalse(s.canCopy)
        var written: [String] = []
        XCTAssertEqual(s.copyLast { written.append($0) }, .failure(.off))
        XCTAssertEqual(written, [], "clipboard written while history is off")
        // The error stays visible for Retry.
        XCTAssertNotNil(s.fileError)
        XCTAssertEqual(s.failedOp, .delete)
    }

    func testParentWithoutSearchPermissionIsNotDeleted() throws {
        HistoryStore(url: url, limit: 5).append(entry("secret"))
        // Readable but not searchable: fileExists says false, the file is still there.
        try lock(0o644)
        XCTAssertFalse(fm.fileExists(atPath: url.path), "precondition: the path looks missing")
        let s = HistoryStore(url: url, limit: 0)
        XCTAssertNotNil(s.fileError, "reported success with the file still on disk")
        XCTAssertEqual(s.failedOp, .delete)
        XCTAssertFalse(s.clear())
        try lock(0o755)
        XCTAssertTrue(fm.fileExists(atPath: url.path))
        XCTAssertTrue(s.retry())
        XCTAssertFalse(fm.fileExists(atPath: url.path))
    }
}

final class CopyLastTests: XCTestCase {
    func testCopyLastWritesNewestAndRefusesWhenEmptyOrOff() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("zsq-cl-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let s = HistoryStore(url: url, limit: 5)
        var written: [String] = []
        XCTAssertEqual(s.copyLast { written.append($0) }, .failure(.empty))
        s.append(HistoryEntry(time: Date(), text: "one", mode: "dictation", state: "done", app: nil))
        s.append(HistoryEntry(time: Date(), text: "two", mode: "dictation", state: "done", app: nil))
        XCTAssertEqual(try s.copyLast { written.append($0) }.get().text, "two")
        XCTAssertTrue(s.canCopy)
        s.setLimit(0)
        XCTAssertEqual(s.copyLast { written.append($0) }, .failure(.off))
        XCTAssertEqual(written, ["two"])
    }
}

/// "show history" / "copy last" arrived after 0.1.0, so under #24's rule
/// they give way to anything a user's file already claims.
final class HistoryPhrasesGiveWayTests: XCTestCase {
    private func load(_ json: String) throws -> Config { try ConfigLoader.load(json).get() }

    func testUserMacroCopyLastKeepsItsBinding() throws {
        let c = try load(#"{"version":1,"commands":[{"say":["copy last"],"keys":"cmd+c"}]}"#)
        let g = CommandGrammar(config: c)
        XCTAssertEqual(g.parse("Copy last."), .macro(0))
        XCTAssertEqual(g.parse("copy that"), .copyLast)
        XCTAssertEqual(g.parse("show history"), .showHistory)
    }

    func testUserMacroHistoryKeepsItsBinding() throws {
        let c = try load(#"{"version":1,"commands":[{"say":["history"],"keys":"cmd+y"}]}"#)
        let g = CommandGrammar(config: c)
        XCTAssertEqual(g.parse("History."), .macro(0))
        XCTAssertEqual(g.parse("show history"), .showHistory)
    }

    func testAppAliasHistoryKeepsItsBinding() throws {
        let c = try load(#"{"version":1,"apps":[{"name":"Safari","aliases":["history"]}]}"#)
        let g = CommandGrammar(config: c)
        XCTAssertEqual(g.parse("history", appNames: ["Safari"]), .switchTo(app: "Safari"))
        // The switch verb keeps its explicit app target.
        XCTAssertEqual(g.parse("open history", appNames: ["Safari"]), .switchTo(app: "Safari"))
        XCTAssertEqual(g.parse("show history", appNames: ["Safari"]), .showHistory)
    }

    func testOpenAliasKeepsAppTargetWithoutBareNames() throws {
        let c = try load(#"{"version":1,"bareAppNames":false,"apps":[{"name":"Safari","aliases":["history"]}]}"#)
        let g = CommandGrammar(config: c)
        XCTAssertEqual(g.parse("open history", appNames: ["Safari"]), .switchTo(app: "Safari"))
        XCTAssertEqual(g.parse("go to history", appNames: ["Safari"]), .switchTo(app: "Safari"))
        XCTAssertEqual(g.parse("show history", appNames: ["Safari"]), .showHistory)
    }

    func testOwnPhraseListStillWins() throws {
        let c = try load(#"{"version":1,"phrases":{"copyLast":["grab that"]}}"#)
        let g = CommandGrammar(config: c)
        XCTAssertEqual(g.parse("grab that"), .copyLast)
        XCTAssertNotEqual(g.parse("copy last"), .copyLast)
    }

    // Notch follow-up: a voice route to zipsqueal's own Settings.
    func testZipsquealSettingsPhrases() {
        let g = CommandGrammar()
        for t in ["Zipsqueal settings.", "zip squeal settings", "Open Zipsqueal settings.", "open zip squeal settings", "show zipsqueal settings"] {
            XCTAssertEqual(g.parse(t), .showSettings, t)
        }
        // Bare "settings" still reaches System Settings.
        XCTAssertEqual(g.parse("settings", appNames: ["System Settings"]), .switchTo(app: "settings"))
        XCTAssertEqual(g.parse("open settings"), .switchTo(app: "settings"))
        XCTAssertEqual(Command.showSettings.logName, "show-settings")
        XCTAssertFalse(Command.showSettings.needsAccessibility)
        XCTAssertNil(HistoryEntry.from(ActionRecord(time: Date(), transcript: "zipsqueal settings", command: "show-settings", result: "ok"), mode: "command"))
    }

    func testZipsquealSettingsGivesWayToUserBindings() throws {
        // New built-in: a user's macro or alias on the same words keeps working.
        let m = try load(#"{"version":1,"commands":[{"say":["zipsqueal settings"],"keys":"cmd+,"}]}"#)
        XCTAssertEqual(CommandGrammar(config: m).parse("zipsqueal settings"), .macro(0))
        XCTAssertEqual(CommandGrammar(config: m).parse("open zipsqueal settings"), .showSettings)
    }

    // #39 review: "open <alias>" keeps reaching an app aliased like the new phrase.
    func testSwitchVerbPlusAliasKeepsItsApp() throws {
        for bare in [true, false] {
            let c = try load(#"{"version":1,"bareAppNames":\#(bare),"apps":[{"name":"Hermes","aliases":["zip squeal settings"]}]}"#)
            let g = CommandGrammar(config: c)
            XCTAssertEqual(g.parse("open zip squeal settings", appNames: ["Hermes"]), .switchTo(app: "Hermes"), "bare \(bare)")
            XCTAssertEqual(g.parse("go to zip squeal settings", appNames: ["Hermes"]), .switchTo(app: "Hermes"), "bare \(bare)")
            // Spellings the alias doesn't cover still open Settings.
            XCTAssertEqual(g.parse("open zipsqueal settings", appNames: ["Hermes"]), .showSettings, "bare \(bare)")
        }
    }
}
