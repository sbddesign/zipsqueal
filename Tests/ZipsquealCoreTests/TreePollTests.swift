import XCTest
@testable import ZipsquealCore

final class TreePollTests: XCTestCase {
    /// Fake monotonic clock: each walk costs `walkMs`, sleeps advance it.
    private final class Rig {
        var t = 1_000
        var i = 0
        var sleeps: [Int] = []
        let counts: [Int]
        let walkMs: Int
        init(_ counts: [Int], walkMs: Int = 0) {
            self.counts = counts
            self.walkMs = walkMs
        }

        func run(_ p: TreePoll = TreePoll(), baseline: Int = 12) -> TreePoll.Result<Int> {
            p.run(baseline: baseline,
                  sample: {
                      self.t += self.walkMs
                      defer { self.i += 1 }
                      let c = self.counts[min(self.i, self.counts.count - 1)]
                      return (c, self.i) // payload: which sample this was
                  },
                  nowMs: { self.t },
                  sleepMs: { self.sleeps.append($0); self.t += $0 })
        }
    }

    func testShellThatFillsLateIsStillCaught() {
        // Review case: 12 → 13 and flat for a while, web content at 2 s.
        // Must not stop at 1 s as "settled".
        let counts = [13, 13, 13, 13, 13, 13, 13, 13, 607, 607, 607, 607, 607]
        let r = Rig(counts).run()
        XCTAssertEqual(r.outcome, .filledAndSettled)
        XCTAssertEqual(r.samples.first { $0.count == 607 }?.ms, 2000)
        XCTAssertEqual(r.samples.last?.ms, 2750)
    }

    func testAlreadyFilledAtFirstSampleIsSuccessNotNeverGrew() {
        // Review case: baseline 12, first post-flag walk already 607.
        let r = Rig([607]).run(baseline: 12)
        XCTAssertEqual(r.outcome, .filledAndSettled)
        XCTAssertEqual(r.baseline, 12)
        XCTAssertEqual(r.samples.map(\.count), [607, 607, 607, 607])
    }

    func testShellThatNeverFillsRunsToTimeout() {
        let r = Rig([13]).run(TreePoll(intervalMs: 250, timeoutMs: 3000))
        XCTAssertEqual(r.outcome, .stillShell)
        XCTAssertEqual(r.samples.count, 13) // 0, 250, ..., 3000
        XCTAssertEqual(r.samples.last?.ms, 3000)
    }

    func testTimestampsIncludeWalkTime() {
        // Each walk takes 200 ms. Samples stay on the 250 ms schedule, and
        // each timestamp is when its walk finished.
        let r = Rig([13, 13, 13, 13], walkMs: 200).run(TreePoll(intervalMs: 250, timeoutMs: 750))
        XCTAssertEqual(r.samples.map(\.ms), [200, 450, 700, 950])
        XCTAssertEqual(Rig([13], walkMs: 200).run(TreePoll(intervalMs: 250, timeoutMs: 750)).samples.count, 4)
    }

    func testSlowWalkSkipsMissedTicksInsteadOfBunching() {
        // A 600 ms walk overruns two ticks; the next sample waits for the
        // next due tick instead of firing immediately.
        let rig = Rig([13], walkMs: 600)
        let r = rig.run(TreePoll(intervalMs: 250, timeoutMs: 2000))
        XCTAssertEqual(r.samples.map(\.ms), [600, 1350, 2100])
        XCTAssertTrue(rig.sleeps.allSatisfy { $0 > 0 })
    }

    func testStillChangingAtTimeout() {
        let r = Rig([50, 60, 70, 80, 90]).run(TreePoll(intervalMs: 100, timeoutMs: 400))
        XCTAssertEqual(r.outcome, .filledStillChanging)
        XCTAssertEqual(r.samples.map(\.ms), [0, 100, 200, 300, 400])
    }

    func testFinalPayloadIsTheLastSample() {
        let r = Rig([13, 607, 607, 607, 607]).run()
        XCTAssertEqual(r.last, r.samples.count - 1)
    }

    func testZeroTimeoutSamplesOnce() {
        let r = Rig([5]).run(TreePoll(intervalMs: 250, timeoutMs: 0))
        XCTAssertEqual(r.outcome, .stillShell)
        XCTAssertEqual(r.samples, [TreePoll.Sample(ms: 0, count: 5)])
    }

    func testTimeline() {
        let s = [0, 250, 500, 750, 1000].enumerated().map { TreePoll.Sample(ms: $1, count: [13, 13, 412, 790, 790][$0]) }
        XCTAssertEqual(TreePoll.timeline(baseline: 12, s), "before 12 → 0 ms 13 · 500 ms 412 · 750 ms 790 · 1000 ms 790")
    }
}
