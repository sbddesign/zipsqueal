import XCTest
@testable import ZipsquealCore

final class FuzzyMatcherTests: XCTestCase {
    private func cands(_ labels: [String]) -> [Candidate<Int>] {
        labels.enumerated().map { Candidate(label: $1, order: $0, payload: $0) }
    }

    func testExactBeatsEverything() {
        let m = FuzzyMatcher.best("send", in: cands(["Send later", "Send", "Sender"]))
        XCTAssertEqual(m?.candidate.label, "Send")
        XCTAssertEqual(m?.score, 1)
    }

    func testAppNames() {
        let apps = cands(["Brave Browser", "Buzz", "Signal", "Hermes", "Obsidian", "cmux", "Terminal"])
        XCTAssertEqual(FuzzyMatcher.best("brave", in: apps)?.candidate.label, "Brave Browser")
        XCTAssertEqual(FuzzyMatcher.best("terminal", in: apps)?.candidate.label, "Terminal")
        // ASR splits and mishears names.
        XCTAssertEqual(FuzzyMatcher.best("c mux", in: apps)?.candidate.label, "cmux")
        // Heard by whisper base.en from `say "Switch to see mux"` on 2026-11-29.
        XCTAssertEqual(FuzzyMatcher.best("sea mux", in: apps)?.candidate.label, "cmux")
        XCTAssertEqual(FuzzyMatcher.best("see mux", in: apps)?.candidate.label, "cmux")
        XCTAssertEqual(FuzzyMatcher.best("obsidion", in: apps)?.candidate.label, "Obsidian")
        XCTAssertEqual(FuzzyMatcher.best("hermès", in: apps)?.candidate.label, "Hermes")
    }

    func testLetterNamesDoNotOverrideRealWords() {
        // Letter forms only add a score; a real-word prefix match still wins.
        let m = FuzzyMatcher.best("are you", in: cands(["Are you sure", "RU"]))
        XCTAssertEqual(m?.candidate.label, "Are you sure")
    }

    func testPrefixBeatsWordInsideLabel() {
        // Launch order must not decide this one.
        let a = FuzzyMatcher.best("chrome", in: cands(["Chrome Remote Desktop", "Google Chrome"]))
        XCTAssertEqual(a?.candidate.label, "Chrome Remote Desktop", "prefix (0.9) outranks a later word (0.85)")
        let b = FuzzyMatcher.best("send", in: cands(["Quick send", "Send later"]))
        XCTAssertEqual(b?.candidate.label, "Send later")
    }

    func testEqualScoresPreferCloserLength() {
        let m = FuzzyMatcher.best("send", in: cands(["Send message now", "Send it"]))
        XCTAssertEqual(m?.candidate.label, "Send it")
    }

    func testBelowThresholdIsNil() {
        XCTAssertNil(FuzzyMatcher.best("spreadsheet", in: cands(["Send", "Reply", "Archive"])))
        XCTAssertNil(FuzzyMatcher.best("send", in: cands([])))
        XCTAssertNil(FuzzyMatcher.best("send", in: cands(["", "   "])))
    }

    func testWordInsideLongLabel() {
        let m = FuzzyMatcher.best("reply", in: cands(["Forward message", "Reply to message", "Delete"]))
        XCTAssertEqual(m?.candidate.label, "Reply to message")
    }

    func testDuplicateLabelsAreAmbiguous() {
        // Two distinct "Remove" buttons: pressing either is a guess.
        let m = FuzzyMatcher.best("remove", in: cands(["Remove", "Cancel", "Remove"]))
        XCTAssertEqual(m?.isAmbiguous, true)
        XCTAssertEqual(m?.contenders.map(\.order), [2])
    }

    func testClearWinnerIsNotAmbiguous() {
        let m = FuzzyMatcher.best("send", in: cands(["Send", "Send later", "Resend"]))
        XCTAssertEqual(m?.candidate.label, "Send")
        XCTAssertEqual(m?.isAmbiguous, false)
    }

    func testNearTieReportsRunnerUp() {
        let m = FuzzyMatcher.best("new tab", in: cands(["New tab", "New tabs"]))
        XCTAssertEqual(m?.candidate.label, "New tab")
        XCTAssertEqual(m?.isAmbiguous, false, "an exact match is not within the margin of a fuzzy one")

        // "cat" is one edit from both: a coin flip the log should show.
        let near = FuzzyMatcher.best("cat", in: cands(["Bat", "Hat"]))
        XCTAssertEqual(near?.candidate.label, "Bat")
        XCTAssertEqual(near?.runnerUp?.label, "Hat")
        XCTAssertEqual(near?.isAmbiguous, true)
    }

    func testLevenshtein() {
        XCTAssertEqual(FuzzyMatcher.levenshtein(Array("kitten"), Array("sitting")), 3)
        XCTAssertEqual(FuzzyMatcher.levenshtein(Array(""), Array("abc")), 3)
        XCTAssertEqual(FuzzyMatcher.similarity("", ""), 1)
    }
}
