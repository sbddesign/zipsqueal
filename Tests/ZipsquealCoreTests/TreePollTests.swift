import XCTest
@testable import ZipsquealCore

final class TreePollTests: XCTestCase {
    /// Feeds counts in order and records the sleeps.
    private func run(_ counts: [Int], _ p: TreePoll = TreePoll()) -> (TreePoll.Outcome, [TreePoll.Sample], Int) {
        var i = 0, slept = 0
        let r = p.run(count: { defer { i += 1 }; return counts[min(i, counts.count - 1)] },
                      sleep: { slept += $0 })
        return (r.outcome, r.samples, slept)
    }

    func testGrowsThenSettlesStopsEarly() {
        // Owner run 1 shape: shell, then the web content arrives.
        let (o, s, slept) = run([13, 13, 412, 790, 790, 790, 790, 790])
        XCTAssertEqual(o, .grewAndSettled)
        XCTAssertEqual(s.map(\.count), [13, 13, 412, 790, 790, 790, 790])
        XCTAssertEqual(slept, 1500)
    }

    func testNeverGrowsRunsToTimeout() {
        let (o, s, slept) = run([12, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13, 13], TreePoll(intervalMs: 250, timeoutMs: 3000))
        // 13 > 12 counts as growth, but it is the shell; caller compares
        // against electronShellThreshold. Here growth was 1, settled.
        XCTAssertEqual(o, .grewAndSettled)
        XCTAssertEqual(s.count, 5)
        XCTAssertEqual(slept, 1000)

        let (o2, s2, slept2) = run([13], TreePoll(intervalMs: 250, timeoutMs: 3000))
        XCTAssertEqual(o2, .neverGrew)
        XCTAssertEqual(s2.count, 13) // 0 ms + 12 more samples
        XCTAssertEqual(slept2, 3000)
    }

    func testStillChangingAtTimeout() {
        let (o, s, _) = run([10, 20, 30, 40, 50], TreePoll(intervalMs: 100, timeoutMs: 400))
        XCTAssertEqual(o, .stillChanging)
        XCTAssertEqual(s.map(\.ms), [0, 100, 200, 300, 400])
    }

    func testZeroTimeoutSamplesOnce() {
        let (o, s, slept) = run([5], TreePoll(intervalMs: 250, timeoutMs: 0))
        XCTAssertEqual(o, .neverGrew)
        XCTAssertEqual(s, [TreePoll.Sample(ms: 0, count: 5)])
        XCTAssertEqual(slept, 0)
    }

    func testTimelineCollapsesRepeats() {
        let s = [0, 250, 500, 750, 1000].enumerated().map { TreePoll.Sample(ms: $1, count: [13, 13, 412, 790, 790][$0]) }
        XCTAssertEqual(TreePoll.timeline(s), "0 ms 13 · 500 ms 412 · 750 ms 790 · 1000 ms 790")
    }
}
