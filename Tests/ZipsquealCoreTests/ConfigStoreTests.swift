import XCTest
@testable import ZipsquealCore

/// Real file-system watcher tests (review of d220197).
final class ConfigStoreWatchTests: XCTestCase {
    var dir: URL!
    var file: URL!
    var store: ConfigStore!
    var calls = 0

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("zsq-watch-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        file = dir.appendingPathComponent("config.json")
        try Data(#"{"version":1}"#.utf8).write(to: file)
        store = ConfigStore(url: file, queue: .main)
        store.debounce = 0.05
        calls = 0
        store.watch { [unowned self] in self.calls += 1 }
    }

    override func tearDownWithError() throws {
        store = nil
        try? FileManager.default.removeItem(at: dir)
    }

    private func spin(_ seconds: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    private func waitForCall(_ n: Int, _ msg: String) {
        let deadline = Date().addingTimeInterval(3)
        while calls < n, Date() < deadline { spin(0.02) }
        XCTAssertEqual(calls, n, msg)
    }

    func testInPlaceWriteIsSeen() throws {
        let inode = try FileManager.default.attributesOfItem(atPath: file.path)[.systemFileNumber] as? Int
        let h = try FileHandle(forWritingTo: file)
        try h.truncate(atOffset: 0)
        try h.write(contentsOf: Data(#"{"version":1,"bareAppNames":false}"#.utf8))
        try h.close()
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: file.path)[.systemFileNumber] as? Int, inode,
                       "precondition: same inode, i.e. really in place")
        waitForCall(1, "in-place write")
    }

    func testAtomicReplaceIsSeenAndWatchFollowsTheNewFile() throws {
        try Data(#"{"version":1,"vocabulary":["a"]}"#.utf8).write(to: file, options: .atomic)
        waitForCall(1, "atomic replace")
        // After the replace, an in-place write to the *new* inode must still be seen.
        spin(0.1)
        let h = try FileHandle(forWritingTo: file)
        try h.seekToEnd()
        try h.write(contentsOf: Data(" ".utf8))
        try h.close()
        waitForCall(2, "in-place write after a replace")
    }

    func testOtherFilesInTheDirectoryAreIgnored() throws {
        try Data("x".utf8).write(to: dir.appendingPathComponent("other.txt"))
        spin(0.4)
        XCTAssertEqual(calls, 0)
    }

    func testBurstIsDebouncedIntoOneCall() throws {
        for i in 0..<5 { try Data(#"{"version":1,"note":"\#(i)"}"#.utf8).write(to: file, options: .atomic) }
        waitForCall(1, "burst")
        spin(0.3)
        XCTAssertEqual(calls, 1)
    }
}
