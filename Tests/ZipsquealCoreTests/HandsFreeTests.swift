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
        XCTAssertEqual(decide(&s, "Please select the issues tab for me."), .type(" Please select the issues tab for me."), "joined with a space")
    }

    func testLoneCommandAfterDictationHolds() {
        // "we should ship it next ⏸ week" (the spike's hesitation): "next" after
        // typed text waits; speech resuming merges it into dictation.
        var s = HandsFreeSession()
        XCTAssertEqual(decide(&s, "We should ship it"), .type("We should ship it"))
        XCTAssertEqual(decide(&s, "Next."), .hold(.moveFocus(forward: true, count: 1)))
        XCTAssertEqual(s.mergedDictation(CommandParser.dictation("next week, after the review.")), .type(" next week, after the review."))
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

    func testTypeTheWordEscape() {
        var s = HandsFreeSession()
        XCTAssertEqual(decide(&s, "Type the word next."), .run(.type(text: "next.")))
        XCTAssertEqual(decide(&s, "Type hello world"), .run(.type(text: "hello world")))
    }
}
