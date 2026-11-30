import XCTest
@testable import ZipsquealCore

final class FocusMoveParseTests: XCTestCase {
    let g = CommandGrammar()

    func testSelectVerb() {
        XCTAssertEqual(g.parse("Select notifications."), .select(label: "notifications"))
        XCTAssertEqual(g.parse("select the reply button"), .select(label: "the reply button"))
        // A lone "select" is not a command (could be an app name).
        XCTAssertEqual(g.parse("Select"), .noMatch(text: "Select"))
        XCTAssertEqual(g.parse("Select", appNames: ["Select"]), .switchTo(app: "select"))
    }

    func testNextAndPrevious() {
        for t in ["Next.", "next item", "Tab"] { XCTAssertEqual(g.parse(t), .moveFocus(forward: true, count: 1), t) }
        for t in ["Previous.", "previous item", "shift tab", "Shift-tab."] { XCTAssertEqual(g.parse(t), .moveFocus(forward: false, count: 1), t) }
        XCTAssertEqual(g.parse("next 3"), .moveFocus(forward: true, count: 3))
        XCTAssertEqual(g.parse("Previous two."), .moveFocus(forward: false, count: 2))
        XCTAssertEqual(g.parse("tab 4 times"), .moveFocus(forward: true, count: 4))
        XCTAssertEqual(g.parse("next item 5"), .moveFocus(forward: true, count: 5))
        XCTAssertEqual(g.parse("next 21"), .noMatch(text: "next 21"), "capped at 20")
        XCTAssertEqual(g.parse("next -2"), .noMatch(text: "next -2"))
    }

    func testExistingPhrasesStillWin() {
        XCTAssertEqual(g.parse("next field"), .nextField)
        XCTAssertEqual(g.parse("Previous field."), .previousField)
        XCTAssertEqual(g.parse("press that"), .activate)
        XCTAssertEqual(g.parse("Activate."), .activate)
        XCTAssertEqual(g.parse("press send"), .click(label: "send"), "the click verb still works")
    }

    func testNewPhrasesYieldToUserBindings() throws {
        // #24 rule: "next" and "activate" are new built-ins and give way.
        let c = try ConfigLoader.load(#"{"version":1,"commands":[{"say":["next"],"keys":"cmd+right"},{"say":["activate"],"keys":"return"}]}"#).get()
        let u = CommandGrammar(config: c)
        XCTAssertEqual(u.parse("next"), .macro(0))
        XCTAssertEqual(u.parse("activate"), .macro(1))
        XCTAssertEqual(u.parse("next item"), .moveFocus(forward: true, count: 1))
        XCTAssertEqual(u.parse("press that"), .activate)
        // An app alias "next" keeps switching.
        let a = try ConfigLoader.load(#"{"version":1,"apps":[{"name":"NeXTSTEP Emulator","aliases":["next"]}]}"#).get()
        XCTAssertEqual(CommandGrammar(config: a).parse("Next.", appNames: ["NeXTSTEP Emulator"]), .switchTo(app: "NeXTSTEP Emulator"))
    }
}

final class FocusMovePlanTests: XCTestCase {
    typealias N = FocusMovePlan.Node

    func testTextAreasAndTerminalsAreRefused() {
        XCTAssertEqual(FocusMovePlan.plan(focused: N(role: "AXTextArea"), ancestors: [N(role: "AXWebArea")], horizontalLayout: nil), .refuseText)
        // cmux and Terminal expose their content as an AXTextArea.
        XCTAssertEqual(FocusMovePlan.plan(focused: N(role: "AXTextArea"), ancestors: [N(role: "AXScrollArea"), N(role: "AXWindow")], horizontalLayout: nil), .refuseText)
    }

    func testSingleLineFieldsTabOut() {
        XCTAssertEqual(FocusMovePlan.plan(focused: N(role: "AXTextField"), ancestors: [N(role: "AXList")], horizontalLayout: nil), .tab)
    }

    func testListsUseArrows() {
        XCTAssertEqual(FocusMovePlan.plan(focused: N(role: "AXRow"), ancestors: [N(role: "AXTable")], horizontalLayout: nil), .vertical)
        XCTAssertEqual(FocusMovePlan.plan(focused: N(role: "AXCell"), ancestors: [N(role: "AXRow"), N(role: "AXOutline")], horizontalLayout: nil), .vertical)
        XCTAssertEqual(FocusMovePlan.plan(focused: N(role: "AXRadioButton"), ancestors: [N(role: "AXTabGroup")], horizontalLayout: nil), .horizontal)
        XCTAssertEqual(FocusMovePlan.plan(focused: N(role: "AXRadioButton"), ancestors: [N(role: "AXTabGroup")], horizontalLayout: false), .vertical,
                       "a vertical tab list goes by its frames")
        XCTAssertEqual(FocusMovePlan.plan(focused: N(role: "AXMenuItem"), ancestors: [N(role: "AXMenu")], horizontalLayout: nil), .vertical)
    }

    func testWebPages() {
        // A link in a plain <ul> nav list: Tab, like the page expects.
        XCTAssertEqual(FocusMovePlan.plan(focused: N(role: "AXLink"),
                                          ancestors: [N(role: "AXGroup"), N(role: "AXList", subrole: "AXContentList"), N(role: "AXWebArea")],
                                          horizontalLayout: nil), .tab)
        // An ARIA listbox (no content-list subrole): arrows.
        XCTAssertEqual(FocusMovePlan.plan(focused: N(role: "AXStaticText"),
                                          ancestors: [N(role: "AXGroup"), N(role: "AXList"), N(role: "AXWebArea")],
                                          horizontalLayout: nil), .vertical)
        // Lists outside the page (the browser's own UI) are not looked at past the page root.
        XCTAssertEqual(FocusMovePlan.plan(focused: N(role: "AXButton"),
                                          ancestors: [N(role: "AXWebArea"), N(role: "AXList")],
                                          horizontalLayout: nil), .tab)
    }

    func testFarAncestorsDontCount() {
        let deep = [N(role: "AXGroup"), N(role: "AXGroup"), N(role: "AXGroup"), N(role: "AXGroup"), N(role: "AXList")]
        XCTAssertEqual(FocusMovePlan.plan(focused: N(role: "AXButton"), ancestors: deep, horizontalLayout: nil), .tab)
    }

    func testOrientationFromFrames() {
        XCTAssertEqual(FocusMovePlan.isHorizontal([(0, 0), (80, 0)]), true)
        XCTAssertEqual(FocusMovePlan.isHorizontal([(0, 0), (0, 30)]), false)
        XCTAssertNil(FocusMovePlan.isHorizontal([(0, 0)]))
    }

    func testKeys() {
        XCTAssertEqual(FocusMovePlan.tab.keys?.forward, 48)
        XCTAssertEqual(FocusMovePlan.tab.keys?.backwardShift, true)
        XCTAssertEqual(FocusMovePlan.vertical.keys?.backward, 126)
        XCTAssertNil(FocusMovePlan.refuseText.keys)
    }

    func testReport() {
        XCTAssertEqual(FocusMoveReport(requested: 5, moved: 2, stopReason: "focus didn't move").summary, "moved 2 of 5 (focus didn't move)")
        XCTAssertEqual(FocusMoveReport(requested: 1, moved: 1).summary, "moved")
    }
}
