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
        for t in ["Show history.", "history", "open history"] { XCTAssertEqual(g.parse(t), .showHistory, t) }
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
