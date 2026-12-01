import XCTest
@testable import ZipsquealCore

final class PhraseSegmenterTests: XCTestCase {
    /// Frames from (prob, ms) runs.
    private func run(_ seg: inout PhraseSegmenter, _ runs: [(Float, Int)]) -> [PhraseSegmenter.Event] {
        var out: [PhraseSegmenter.Event] = []
        for (p, ms) in runs {
            for _ in 0..<(ms / PhraseSegmenter.frameMs) { if let e = seg.feed(p) { out.append(e) } }
        }
        return out
    }

    func testChainSplitsAtPauses() {
        // "select issues ⏸ next ⏸ next": 0.8 s pauses (the spike's chains).
        var seg = PhraseSegmenter()
        let ev = run(&seg, [(0, 320), (0.99, 960), (0.02, 800), (0.99, 640), (0.02, 800), (0.99, 640), (0.02, 800)])
        XCTAssertEqual(ev.filter { if case .phrase = $0 { true } else { false } }.count, 3)
        XCTAssertEqual(ev.first, .speechStart(frame: 10))
        // The first phrase: speech frames 10..<40, padded by 7 frames (200 ms) each side.
        XCTAssertEqual(ev[1], .phrase(start: 3, end: 47))
    }

    func testShortPauseDoesNotSplit() {
        // A 300 ms gap inside a sentence stays one phrase.
        var seg = PhraseSegmenter()
        let ev = run(&seg, [(0.99, 960), (0.1, 320), (0.99, 960), (0, 800)])
        XCTAssertEqual(ev.filter { if case .phrase = $0 { true } else { false } }.count, 1)
        // A 0.6 s hesitation ("ship it next ⏸ week") stays one phrase too.
        var hes = PhraseSegmenter()
        let h = run(&hes, [(0.99, 1500), (0.02, 608), (0.99, 1200), (0, 800)])
        XCTAssertEqual(h.filter { if case .phrase = $0 { true } else { false } }.count, 1)
    }

    func testClicksAndBreathAreNotPhrases() {
        var seg = PhraseSegmenter()
        XCTAssertTrue(run(&seg, [(0.9, 64), (0, 640), (0.03, 2000)]).allSatisfy { if case .phrase = $0 { false } else { true } })
    }

    func testIdleClockAndLongPhraseCut() {
        var seg = PhraseSegmenter()
        _ = run(&seg, [(0.99, 320), (0, 3200)])
        XCTAssertEqual(seg.idleMs, 3200, accuracy: 64)
        var long = PhraseSegmenter()
        let ev = run(&long, [(0.99, 31_000)])
        XCTAssertEqual(ev.filter { if case .phrase = $0 { true } else { false } }.count, 1, "cut at 30 s without a pause")
    }
}

final class HandsFreeSessionTests: XCTestCase {
    let g = CommandGrammar()
    private func decide(_ s: inout HandsFreeSession, _ text: String, apps: [String] = []) -> HandsFreeSession.Decision {
        s.decide(text: text, command: g.parse(text, appNames: apps), dictation: CommandParser.dictation(text))
    }

    func testOwnersChain() {
        // "select issues… next… next… next" runs every phrase (Stephen's example).
        var s = HandsFreeSession()
        XCTAssertEqual(decide(&s, "Select issues."), .run(.select(label: "issues")))
        for _ in 0..<3 { XCTAssertEqual(decide(&s, "Next."), .run(.moveFocus(forward: true, count: 1))) }
    }

    func testCommandWordsInsideSentencesType() {
        // A command only fires when the whole phrase is one (owner, #31 Q3).
        var s = HandsFreeSession()
        XCTAssertEqual(decide(&s, "Next week we ship the new build."), .type("Next week we ship the new build."))
        XCTAssertEqual(decide(&s, "Please select the issues tab for me."), .type("Please select the issues tab for me."), "spacing is by destination: TypingContinuity")
    }

    func testLoneCommandAfterDictationHolds() {
        // "we should ship it next ⏸ week" (the spike's hesitation): "next" after
        // typed text waits; speech resuming merges it into dictation.
        var s = HandsFreeSession()
        XCTAssertEqual(decide(&s, "We should ship it"), .type("We should ship it"))
        XCTAssertEqual(decide(&s, "Next."), .hold(.moveFocus(forward: true, count: 1)))
        XCTAssertEqual(s.mergedDictation(CommandParser.dictation("next week, after the review.")), .type("next week, after the review."))
        // Left alone for the hold time, a held command runs, and the next one runs at once.
        XCTAssertEqual(decide(&s, "Next."), .hold(.moveFocus(forward: true, count: 1)))
        XCTAssertEqual(s.releaseHold(.moveFocus(forward: true, count: 1)), .run(.moveFocus(forward: true, count: 1)))
        XCTAssertEqual(decide(&s, "Next."), .run(.moveFocus(forward: true, count: 1)))
    }

    func testStopListeningEnds() {
        var s = HandsFreeSession()
        for t in ["Stop listening.", "stop listening"] { XCTAssertEqual(decide(&s, t), .end, t) }
        XCTAssertEqual(decide(&s, "I will stop listening to that podcast."), .type("I will stop listening to that podcast."))
    }

    func testRealThankYouTypesButNoiseIsIgnored() {
        // Command mode drops "thank you" as a likely hallucination; in a
        // session the voice detector already vouched for the audio, so it types.
        var s = HandsFreeSession()
        XCTAssertEqual(decide(&s, "Thank you."), .type("Thank you."))
        XCTAssertEqual(decide(&s, "Subs by www.zeoranger.co.uk"), .ignore)
        XCTAssertEqual(decide(&s, "[BLANK_AUDIO]"), .ignore)
    }

    // #46: "type, I am dictating…" then "I switched…" came out "mode.I switched".
    func testTypedTextIsSeparatedFromWhatFollows() {
        var s = HandsFreeSession()
        XCTAssertEqual(decide(&s, "type, I am dictating this from hands-free mode."), .run(.type(text: "I am dictating this from hands-free mode.")))
        XCTAssertEqual(decide(&s, "I switched over here from Brave."), .type("I switched over here from Brave."))
        XCTAssertEqual(decide(&s, "Type hello"), .hold(.type(text: "hello")), "a type command after text waits like any command")
        XCTAssertEqual(s.releaseHold(.type(text: "hello")), .run(.type(text: "hello")))
        XCTAssertEqual(decide(&s, "and goodbye."), .type("and goodbye."))
        // After a non-typing command, no separator is needed.
        XCTAssertEqual(decide(&s, "Escape."), .hold(.escape))
        _ = s.releaseHold(.escape)
        XCTAssertEqual(decide(&s, "Hello again."), .type("Hello again."))
    }

    func testTypeTheWordEscape() {
        var s = HandsFreeSession()
        XCTAssertEqual(decide(&s, "Type the word next."), .run(.type(text: "next.")))
        // Typed text came first, so the next command waits (#46: typed text counts as text).
        XCTAssertEqual(decide(&s, "Type hello world"), .hold(.type(text: "hello world")))
    }
}

final class HandsFreeEngineTests: XCTestCase {
    /// Feeds (prob, frames) runs; returns events with the frame they came on.
    private func run(_ e: inout HandsFreeEngine, _ runs: [(Float, Int)], onPhrase: (HandsFreeEngine.Event) -> Bool = { _ in false }) -> [(Int, HandsFreeEngine.Event)] {
        var out: [(Int, HandsFreeEngine.Event)] = []
        for (p, n) in runs {
            for _ in 0..<n {
                let f = e.frame
                for ev in e.feed(p) {
                    out.append((f, ev))
                    if case let .phrase(start, _, false) = ev, onPhrase(ev) { e.hold(start: start) }
                }
            }
        }
        return out
    }

    // "next" is held after typed text: phrase 1 is dictation, phrase 2 the held command.
    private func holdSecond() -> (inout HandsFreeEngine, HandsFreeEngine.Event) -> Bool {
        { _, _ in false }
    }

    func testSpeechBeforeTheDeadlineMerges() {
        var e = HandsFreeEngine()
        var phrases = 0
        // 30 frames speech, 21 silence (650 ms) -> phrase at frame 50; held until 54; speech resumes at 53.
        let ev = run(&e, [(0.99, 30), (0, 21), (0, 2), (0.99, 30), (0, 21)]) { _ in phrases += 1; return phrases == 1 }
        let ps = ev.compactMap { if case let .phrase(s, _, m) = $0.1 { (s, m) } else { nil } }
        XCTAssertEqual(ps.count, 2)
        XCTAssertEqual(ps[1].1, true, "merged")
        XCTAssertEqual(ps[1].0, ps[0].0, "from the held phrase's start")
        XCTAssertFalse(ev.contains { $0.1 == .releaseHold })
    }

    func testSilenceReleasesAtTheDeadline() {
        var e = HandsFreeEngine()
        var phrases = 0
        let ev = run(&e, [(0.99, 30), (0, 60)]) { _ in phrases += 1; return true }
        let held = ev.first { if case .phrase = $0.1 { true } else { false } }!.0
        let release = ev.first { $0.1 == .releaseHold }?.0
        // 800 ms hold, 650 of it already spent before the phrase event: 150 ms more (4 frames).
        XCTAssertEqual(release, held + 4)
    }

    // #41 review 3: onset on the deadline frame releases; it never merges, however audio is chunked.
    func testOnsetAtTheDeadlineReleasesInsteadOfMerging() {
        var e = HandsFreeEngine()
        // Phrase at frame 50, deadline 54, next onset exactly at 54.
        let ev = run(&e, [(0.99, 30), (0, 21), (0, 3), (0.99, 30), (0, 21)]) { _ in true }
        let ps = ev.compactMap { if case let .phrase(_, _, m) = $0.1 { m } else { nil } }
        XCTAssertEqual(ps, [false, false], "speech starting at the deadline is a new phrase")
        let order = ev.map(\.1).filter { $0 == .releaseHold || { if case .speechStart = $0 { true } else { false } }($0) }
        XCTAssertEqual(order.count, 3)
        XCTAssertEqual(order[1], .releaseHold, "release comes before the second onset")
    }

    // #41 review 2: a one-frame burst during a hold can't wedge the session.
    private func withIdle() -> HandsFreeEngine {
        var r = HandsFreeSession.Settings()
        r.idleTimeoutMs = 20_000
        return HandsFreeEngine(session: r)
    }

    func testBurstDuringAHoldStillReleasesAndIdles() {
        var e = withIdle()
        var first = true
        let ev = run(&e, [(0.99, 30), (0, 21), (0, 1), (0.9, 1), (0, 21 * 1000 / 32 + 30)]) { _ in defer { first = false }; return first }
        XCTAssertTrue(ev.contains { $0.1 == .releaseHold }, "the held command still resolves")
        XCTAssertTrue(ev.contains { $0.1 == .idle }, "20 s of silence still ends the session")
        XCTAssertFalse(e.merging)
    }

    func testNoIdleTimeoutByDefault() {
        // #46: the owner wants sessions to stay on; silence alone never ends one.
        var e = HandsFreeEngine()
        XCTAssertTrue(run(&e, [(0, 3_600_000 / 32)]).isEmpty)
    }

    func testIdleIsReportedOnceAndNotDuringAHold() {
        var e = withIdle()
        let ev = run(&e, [(0, 21_000 / 32 + 40)])
        XCTAssertEqual(ev.filter { $0.1 == .idle }.count, 1)
    }
}

final class FocusTimelineTests: XCTestCase {
    typealias T = FocusTimeline<String>
    /// A read for the 1600-sample chunk ending at `s`.
    private func o(_ s: Int, _ cap: Double, _ read: Double, _ v: String, end: Double? = nil) -> T.Observation {
        .init(fromSample: s - 1600, sample: s, capturedMs: cap, readStartMs: read, readEndMs: end ?? read + 5, value: v)
    }

    func testPromptReadIsTheTarget() {
        let log = [o(1600, 100, 102, "A"), o(3200, 200, 203, "A"), o(4800, 300, 301, "B")]
        XCTAssertEqual(T.target(at: 2000, in: log), .found("A"), "the read for the chunk that delivered the onset")
        XCTAssertEqual(T.target(at: 4000, in: log), .found("B"))
    }

    // #41 review: the reader stalls while field A is active; the person
    // switches to B before it resumes. The late read sees B: refuse.
    func testStalledReaderAfterAFieldSwitchIsRefused() {
        let log = [o(1600, 100, 101, "A"), o(3200, 200, 900, "B")]
        XCTAssertEqual(T.target(at: 2000, in: log), .late)
        XCTAssertEqual(T.target(at: 1000, in: log), .found("A"), "earlier audio keeps its prompt read")
    }

    // #41 review round 3: the read starts on time, stalls inside AX for
    // 700 ms, and returns field B after a switch from A: refuse.
    func testPromptStartButLateCompletionIsRefused() {
        let log = [o(1600, 100, 102, "B", end: 802)]
        XCTAssertEqual(T.target(at: 1000, in: log), .late)
        // A normal AX read (a few ms) still counts.
        XCTAssertEqual(T.target(at: 1000, in: [o(1600, 100, 102, "A", end: 140)]), .found("A"))
        // Finishing exactly at the limit counts; 1 ms over doesn't.
        XCTAssertEqual(T.target(at: 1000, in: [o(1600, 100, 102, "A", end: 250)]), .found("A"))
        XCTAssertEqual(T.target(at: 1000, in: [o(1600, 100, 102, "A", end: 251)]), .late)
    }

    func testNoReadYetIsMissing() {
        XCTAssertEqual(T.target(at: 5000, in: [o(1600, 100, 101, "A")]), .missing)
        XCTAssertEqual(T.target(at: 0, in: []), .missing)
    }

    // #41 review: an old session's result arriving right after a restart.
    func testStaleResultDoesNotCoverANewSession() {
        XCTAssertEqual(SessionResultDisplay.decide(ownSessionOpen: false, anotherSessionOpen: true), .suppress)
        XCTAssertEqual(SessionResultDisplay.decide(ownSessionOpen: true, anotherSessionOpen: false), .withListening)
        XCTAssertEqual(SessionResultDisplay.decide(ownSessionOpen: false, anotherSessionOpen: false), .plain)
    }
}


final class FocusPacingTests: XCTestCase {
    // #47 review: a reader taking 300 ms per read across many 100 ms pump
    // ticks keeps at most one read outstanding, and audio in the skipped
    // chunks has no target (refused), never a later read's field.
    func testSlowReaderNeverQueuesAndSkippedChunksHaveNoTarget() {
        let pacer = FocusReadPacer()
        var log: [FocusTimeline<String>.Observation] = []
        var queue: [(id: Int, from: Int, to: Int, captured: Double)] = [] // submitted, not started
        var running: (id: Int, until: Double)?
        for tick in 0..<600 { // a minute of pumps
            let now = Double(tick * 100)
            if let r = running, r.until <= now { pacer.finish(r.id); running = nil }
            if running == nil, let r = queue.first {
                queue.removeFirst()
                if pacer.begin(r.id, capturedMs: r.captured, nowMs: now) {
                    log.append(.init(fromSample: r.from, sample: r.to, capturedMs: r.captured, readStartMs: now, readEndMs: now + 300, value: "A"))
                    running = (r.id, now + 300)
                } else {
                    pacer.finish(r.id) // the caller's single release
                }
            }
            if let id = pacer.shouldSubmit() { queue.append((id, tick * 1600, tick * 1600 + 1600, now)) }
            XCTAssertLessThanOrEqual(queue.count + (running == nil ? 0 : 1), 1, "never more than one read outstanding")
        }
        XCTAssertGreaterThan(pacer.skipped, 300, "most ticks are skipped while the reader is busy")
        for s in stride(from: 800, to: 600 * 1600, by: 1600) {
            XCTAssertNotEqual(FocusTimeline.target(at: s, in: log), .found("A"))
        }
    }

    // #47 review: a pump between stale detection and the old read's release
    // must keep its new reservation.
    func testStaleReleaseCannotFreeANewerReservation() {
        let p = FocusReadPacer()
        let old = p.shouldSubmit()!
        XCTAssertFalse(p.begin(old, capturedMs: 0, nowMs: 400), "already too late: no AX call")
        XCTAssertEqual(p.dropped, 1)
        XCTAssertNil(p.shouldSubmit(), "begin doesn't release; finish does")
        p.finish(old)
        let new = p.shouldSubmit()!
        p.finish(old) // the old read's release arriving late: a no-op
        XCTAssertNil(p.shouldSubmit(), "the new reservation still holds the slot")
        XCTAssertTrue(p.begin(new, capturedMs: 500, nowMs: 510))
        p.finish(new)
        XCTAssertNotNil(p.shouldSubmit())
        XCTAssertNotNil(FocusReadPacer().shouldSubmit(), "a restarted session's pacer starts free")
    }

    func testOnlyTheChunksOwnReadVouches() {
        typealias T = FocusTimeline<String>
        // Chunk [0,1600) read; [1600,3200) skipped; [3200,4800) read and shows B.
        let log = [T.Observation(fromSample: 0, sample: 1600, capturedMs: 100, readStartMs: 101, readEndMs: 105, value: "A"),
                   T.Observation(fromSample: 3200, sample: 4800, capturedMs: 300, readStartMs: 301, readEndMs: 305, value: "B")]
        XCTAssertEqual(T.target(at: 800, in: log), .found("A"))
        XCTAssertEqual(T.target(at: 2000, in: log), .missing, "a skipped chunk is never given a later read")
        XCTAssertEqual(T.target(at: 4000, in: log), .found("B"))
    }
}

final class TypingContinuityTests: XCTestCase {
    func testSameFieldSwitchedFieldAndRefused() {
        var t = TypingContinuity<String>()
        XCTAssertEqual(t.separator(for: "A"), "", "first text")
        t.record(typing: true, succeeded: true, target: "A")
        XCTAssertEqual(t.separator(for: "A"), " ", "continuing in the same field")
        // "type hello" in A, click empty field B, dictate "Welcome."
        XCTAssertEqual(t.separator(for: "B"), "", "a fresh field starts clean")
        t.record(typing: true, succeeded: true, target: "B")
        t.record(typing: true, succeeded: false, target: "B") // refused or failed
        XCTAssertEqual(t.separator(for: "B"), "")
        t.record(typing: true, succeeded: true, target: "B")
        t.record(typing: false, succeeded: true, target: "B") // a command
        XCTAssertEqual(t.separator(for: "B"), "", "after a non-typing command")
        XCTAssertEqual(t.separator(for: nil), "")
    }

    // #47 review: success in A → a phrase refused for missing focus (no
    // target, nothing typed) → typing in A starts clean.
    func testRefusalWithoutATargetResets() {
        var t = TypingContinuity<String>()
        t.record(typing: true, succeeded: true, target: "A")
        t.record(typing: true, succeeded: false, target: nil)
        XCTAssertEqual(t.separator(for: "A"), "")
    }
}
