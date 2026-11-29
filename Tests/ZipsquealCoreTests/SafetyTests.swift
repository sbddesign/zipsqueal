import XCTest
@testable import ZipsquealCore

final class FocusDecisionTests: XCTestCase {
    func testSameAppSameElement() {
        XCTAssertEqual(focusDecision(pressApp: 10, nowApp: 10, pressElement: "field A", nowElement: "field A"), .ok)
    }

    func testAppChanged() {
        XCTAssertEqual(focusDecision(pressApp: 10, nowApp: 11, pressElement: "field A", nowElement: "field A"), .appChanged)
        XCTAssertEqual(focusDecision(pressApp: 10, nowApp: nil, pressElement: "field A", nowElement: nil as String?), .appChanged)
    }

    func testElementChangedInSameApp() {
        // A click into another conversation's box between press and release.
        XCTAssertEqual(focusDecision(pressApp: 10, nowApp: 10, pressElement: "field A", nowElement: "field B"), .elementChanged)
        XCTAssertEqual(focusDecision(pressApp: 10, nowApp: 10, pressElement: "field A", nowElement: nil), .elementChanged)
    }

    func testNoFocusedElementAtPress() {
        XCTAssertEqual(focusDecision(pressApp: 10, nowApp: 10, pressElement: nil as String?, nowElement: "x"), .appLevelOnly)
        XCTAssertEqual(focusDecision(pressApp: nil, nowApp: 10, pressElement: "x", nowElement: "x"), .noAppAtPress)
    }
}

final class ClickTargetTests: XCTestCase {
    func testWrapperWithSameLabelIsDropped() {
        // 0 window, 1 group "Send" (pressable) > 2 button "Send" (pressable)
        let idx = clickTargetIndices(labels: [nil, "Send", "Send"], pressable: [false, true, true], parent: [nil, 0, 1])
        XCTAssertEqual(idx, [2])
    }

    func testDistinctSameLabelControlsBothStay() {
        // Two separate "Remove" buttons under the window: both stay, so the
        // matcher sees the tie and refuses.
        let idx = clickTargetIndices(labels: [nil, "Remove", "Remove"], pressable: [false, true, true], parent: [nil, 0, 0])
        XCTAssertEqual(idx, [1, 2])
        let cands = idx.map { Candidate(label: "Remove", order: $0, payload: $0) }
        XCTAssertEqual(FuzzyMatcher.best("remove", in: cands)?.isAmbiguous, true)
    }

    func testDifferentLabelAncestorStays() {
        // A pressable row "Alice" containing a "Remove" button: two controls.
        let idx = clickTargetIndices(labels: [nil, "Alice", "Remove"], pressable: [false, true, true], parent: [nil, 0, 1])
        XCTAssertEqual(idx, [1, 2])
    }

    func testNonPressableOrUnlabeledIgnored() {
        let idx = clickTargetIndices(labels: [nil, "Title", nil], pressable: [false, false, true], parent: [nil, 0, 0])
        XCTAssertEqual(idx, [])
    }
}
