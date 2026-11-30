import XCTest
@testable import ZipsquealCore

final class UnfocusTests: XCTestCase {
    func testFailedReadIsNotSuccess() {
        // Review of bd877e5: a failed AX read used to count as "moved".
        XCTAssertNil(focusLeft("field", FocusRead<String>.failed("cannotComplete")))
        XCTAssertEqual(focusLeft("field", .none), true)
        XCTAssertEqual(focusLeft("field", .element("button")), true)
        XCTAssertEqual(focusLeft("field", .element("field")), false)
    }

    func testSwitchingAppsDuringPendingUnfocusCancels() {
        // Pressed in Hermes (pid 10); the user is in Signal (pid 11) by the
        // time the next fallback would send Shift-Tab.
        XCTAssertEqual(unfocusPrecheck(pid: 10, livePID: 11, window: "W", liveWindow: "W2",
                                       field: "F", liveFocused: .element("G")), .appChanged)
        XCTAssertEqual(unfocusPrecheck(pid: 10, livePID: nil, window: "W", liveWindow: nil,
                                       field: "F", liveFocused: .none), .appChanged)
    }

    func testOtherWindowOrFieldCancels() {
        XCTAssertEqual(unfocusPrecheck(pid: 10, livePID: 10, window: "W", liveWindow: "W2",
                                       field: "F", liveFocused: .element("F")), .windowChanged)
        XCTAssertEqual(unfocusPrecheck(pid: 10, livePID: 10, window: "W", liveWindow: "W",
                                       field: "F", liveFocused: .element("G")), .fieldChanged)
        XCTAssertEqual(unfocusPrecheck(pid: 10, livePID: 10, window: "W", liveWindow: "W",
                                       field: "F", liveFocused: .failed("x")), .unreadable)
    }

    func testSameDestinationProceeds() {
        XCTAssertEqual(unfocusPrecheck(pid: 10, livePID: 10, window: "W", liveWindow: "W",
                                       field: "F", liveFocused: .element("F")), .proceed)
        // No window known at press: only app and field are checked.
        XCTAssertEqual(unfocusPrecheck(pid: 10, livePID: 10, window: nil as String?, liveWindow: "W",
                                       field: "F", liveFocused: .element("F")), .proceed)
    }

    func testAlreadyUnfocusedNeedsNothing() {
        // #29: the owner's second "unfocus" in Hermes started on the page.
        XCTAssertFalse(unfocusNeeded(role: "AXWebArea", subrole: nil))
        XCTAssertFalse(unfocusNeeded(role: "AXButton", subrole: nil))
        XCTAssertFalse(unfocusNeeded(role: "AXWindow", subrole: nil))
        XCTAssertTrue(unfocusNeeded(role: "AXTextArea", subrole: nil))
        XCTAssertTrue(unfocusNeeded(role: "AXTextField", subrole: nil))
        XCTAssertTrue(unfocusNeeded(role: "AXComboBox", subrole: nil))
        XCTAssertTrue(unfocusNeeded(role: "AXTextField", subrole: "AXSearchField"))
    }

    // #32 review: a failed read must not become "already unfocused".
    func testUnfocusStartKeepsFailedReadApartFromNoFocus() {
        let roles: (String) -> (role: String?, subrole: String?) = { ($0, nil) }
        XCTAssertEqual(unfocusStart(FocusRead<String>.failed("cannotComplete"), roles: roles), .unknown("cannotComplete"))
        XCTAssertEqual(unfocusStart(FocusRead<String>.none, roles: roles), .nothingFocused)
        XCTAssertEqual(unfocusStart(nil as FocusRead<String>?, roles: roles), .unknown("focus at key press wasn't recorded"))
        XCTAssertEqual(unfocusStart(FocusRead.element("AXWebArea"), roles: roles), .alreadyOff("AXWebArea"))
        XCTAssertEqual(unfocusStart(FocusRead.element("AXTextArea"), roles: roles), .leave("AXTextArea"))
    }

    // #32 review round 2.
    func testUnreadableRoleIsUnknown() {
        let unreadable: (String) -> (role: String?, subrole: String?) = { _ in (nil, nil) }
        XCTAssertEqual(unfocusStart(FocusRead.element("x"), roles: unreadable), .unknown("the focused element's role is unreadable"))
        // An unreadable role with a search-field subrole still isn't a guess either.
        let sub: (String) -> (role: String?, subrole: String?) = { _ in (nil, "AXSearchField") }
        XCTAssertEqual(unfocusStart(FocusRead.element("x"), roles: sub), .unknown("the focused element's role is unreadable"))
    }

    func testUnsupportedFocusAttributeIsUnknownAtKeyPress() {
        XCTAssertEqual(focusRead(.attributeUnsupported, nil as String?, pressTime: true), .failed("attributeUnsupported"))
        XCTAssertEqual(focusRead(.attributeUnsupported, nil as String?), .none, "live checks keep the old mapping")
        XCTAssertEqual(focusRead(.noValue, nil as String?, pressTime: true), .none)
        XCTAssertEqual(focusRead(.error("cannotComplete"), nil as String?, pressTime: true), .failed("cannotComplete"))
        XCTAssertEqual(focusRead(.element, "e", pressTime: true), .element("e"))
        XCTAssertEqual(focusRead(.element, nil as String?), .failed("not an element"))
        // End to end: unsupported at key press never becomes "already unfocused".
        XCTAssertEqual(unfocusStart(focusRead(.attributeUnsupported, nil as String?, pressTime: true), roles: { ($0, nil) }),
                       .unknown("attributeUnsupported"))
    }
}
