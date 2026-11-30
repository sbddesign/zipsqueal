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
        XCTAssertEqual(FocusMovePlan.allItemsTab.keys?.forward, 48)
        XCTAssertTrue(FocusMovePlan.allItemsTab.option)
        XCTAssertFalse(FocusMovePlan.tab.option)
        XCTAssertFalse(FocusMovePlan.vertical.option)
        XCTAssertEqual(FocusMovePlan.tab(onWebKitPage: true), .allItemsTab)
        XCTAssertEqual(FocusMovePlan.tab(onWebKitPage: false), .tab)
        // #32 review: Safari's "Press Tab to highlight each item" inverts
        // Option-Tab and can't be read, so Safari keeps plain Tab.
        XCTAssertFalse(FocusMovePlan.webKitUsesOptionTab(bundleID: "com.apple.Safari"))
        XCTAssertFalse(FocusMovePlan.webKitUsesOptionTab(bundleID: "com.apple.SafariTechnologyPreview"))
        XCTAssertFalse(FocusMovePlan.webKitUsesOptionTab(bundleID: nil))
        XCTAssertTrue(FocusMovePlan.webKitUsesOptionTab(bundleID: "xyz.block.buzz.desktop"))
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

/// A scripted app: elements are strings, each key press runs the next
/// scripted transition.
final class FakeFocusApp: FocusEnvironment {
    typealias E = String
    var pid: Int32 = 10
    var window: String? = "W"
    var focus: FocusRead<String> = .element("button1")
    var selected: [String: String] = [:]
    var roles: [String: String] = [:]          // element -> role
    var lists: [String: String] = [:]          // element -> its list (or itself)
    var onKey: [() -> Void] = []
    var sent: [(UInt16, Bool)] = []
    var options: [Bool] = []
    var web = false
    var webKit = false
    var webTabPlan: FocusMovePlan { webKit ? .allItemsTab : .tab }

    func frontPID() -> Int32? { pid }
    func focusedWindow() -> String? { window }
    func focused() -> FocusRead<String> { focus }
    func plan(for e: String) -> (plan: FocusMovePlan, list: String?) {
        let role = roles[e] ?? "AXButton"
        let list = lists[e]
        let ancestors = list.map { [FocusMovePlan.Node(role: roles[$0] ?? "AXList")] } ?? []
        let self_ = list == e ? [] : ancestors
        let p = FocusMovePlan.plan(focused: .init(role: role), ancestors: self_, horizontalLayout: false)
        return (p == .tab && web ? webTabPlan : p, list)
    }
    func selection(in list: String) -> String? { selected[list] }
    func send(key: UInt16, shift: Bool, option: Bool) {
        sent.append((key, shift))
        options.append(option)
        if !onKey.isEmpty { onKey.removeFirst()() }
    }
    func settle() {}
    func isOnWebPage(_ e: String) -> Bool { web }
}

final class FocusStepperTests: XCTestCase {
    func testWindowSwitchedDuringTranscriptionSendsNothing() {
        // Review of 6b02c68: key press in window A, the user is in B of the
        // same app by the time "next 3" runs.
        let app = FakeFocusApp()
        app.window = "B"
        app.onKey = [{ XCTFail("a key was sent to window B") }]
        let out = FocusStepper.run(app, pid: 10, window: "A", forward: true, count: 3)
        XCTAssertTrue(app.sent.isEmpty)
        XCTAssertEqual(out.report.stopReason, "another window is in front")
    }

    // Review of 2912023: the window handed to the stepper is the one read at
    // key press, not the snapshot's (which can fall back or be re-sampled).
    func testPressInAThenSnapshotOfBSendsNothing() {
        let app = FakeFocusApp()
        app.window = "B"                // what a later snapshot/refill would see
        let out = FocusStepper.run(app, pid: 10, window: "A", forward: true, count: 3) // press-time window
        XCTAssertTrue(app.sent.isEmpty)
        XCTAssertEqual(out.report.stopReason, "another window is in front")
    }

    func testUnreadablePressWindowWithAValidSnapshotSendsNothing() {
        let app = FakeFocusApp()
        app.window = "W"                // the snapshot found a window later
        let out = FocusStepper.run(app, pid: 10, window: nil, forward: true, count: 3) // unreadable at press
        XCTAssertTrue(app.sent.isEmpty)
        XCTAssertEqual(out.report.stopReason, "the window at key press is unknown")
    }

    func testUnknownWindowSendsNothing() {
        let app = FakeFocusApp()
        app.window = nil // unreadable now…
        XCTAssertTrue(FocusStepper.run(app, pid: 10, window: "W", forward: true, count: 1).report.stopReason == "another window is in front")
        XCTAssertTrue(app.sent.isEmpty)
        // …or unknown at key press: both nil must not count as "same window".
        let out = FocusStepper.run(app, pid: 10, window: nil, forward: true, count: 1)
        XCTAssertTrue(app.sent.isEmpty)
        XCTAssertEqual(out.report.stopReason, "the window at key press is unknown")
    }

    func testTabIntoATextAreaStopsBeforeTypingIntoIt() {
        // Review of a0bc3c7: button -> text area on step 1; step 2 must not send Tab.
        let app = FakeFocusApp()
        app.roles = ["textarea": "AXTextArea"]
        app.onKey = [{ app.focus = .element("textarea") }, { XCTFail("a second Tab was sent into the text area") }]
        let out = FocusStepper.run(app, pid: 10, window: "W", forward: true, count: 3)
        XCTAssertEqual(app.sent.count, 1)
        XCTAssertEqual(out.report.moved, 1)
        XCTAssertEqual(out.report.stopReason, "focus is in a text area")
        XCTAssertEqual(out.landedOn, "textarea")
    }

    func testWindowChangeOnTheFinalStepIsNotCredited() {
        let app = FakeFocusApp()
        app.onKey = [{ app.focus = .element("button2") }, { app.focus = .element("other"); app.window = "W2" }]
        let out = FocusStepper.run(app, pid: 10, window: "W", forward: true, count: 2)
        XCTAssertEqual(out.report.moved, 1, "the step that changed windows doesn't count")
        XCTAssertEqual(out.report.stopReason, "another window is in front")
        XCTAssertEqual(out.landedOn, "button2")
    }

    func testAppChangeAfterAKeyIsNotCredited() {
        let app = FakeFocusApp()
        app.onKey = [{ app.pid = 11; app.focus = .element("elsewhere") }]
        let out = FocusStepper.run(app, pid: 10, window: "W", forward: true, count: 1)
        XCTAssertEqual(out.report.moved, 0)
        XCTAssertEqual(out.report.stopReason, "another app is in front")
    }

    func testSelectionMovesWhileFocusStaysOnTheList() {
        // A focused table: AX focus never leaves it, the selected row moves.
        let app = FakeFocusApp()
        app.focus = .element("table")
        app.roles = ["table": "AXTable"]
        app.lists = ["table": "table"]
        app.selected = ["table": "row1"]
        app.onKey = [{ app.selected["table"] = "row2" }, { app.selected["table"] = "row3" }]
        let out = FocusStepper.run(app, pid: 10, window: "W", forward: true, count: 2)
        XCTAssertEqual(out.report.moved, 2)
        XCTAssertNil(out.report.stopReason)
        XCTAssertEqual(out.landedOn, "row3")
        XCTAssertEqual(out.firstPlan, .vertical, "a focused table uses the arrows, not Tab")
        XCTAssertTrue(app.sent.allSatisfy { $0.0 == 125 }, "Down arrow")
    }

    func testNothingMovesStopsEarly() {
        let app = FakeFocusApp()
        let out = FocusStepper.run(app, pid: 10, window: "W", forward: true, count: 5)
        XCTAssertEqual(out.report.summary, "moved 0 of 5 (focus didn't move)")
        XCTAssertEqual(app.sent.count, 1)
    }

    func testPreviousSendsShiftTab() {
        let app = FakeFocusApp()
        app.onKey = [{ app.focus = .element("button0") }]
        _ = FocusStepper.run(app, pid: 10, window: "W", forward: false, count: 1)
        XCTAssertEqual(app.sent.first?.0, 48)
        XCTAssertEqual(app.sent.first?.1, true)
    }

    // #29: GitHub's Pin button sits in something AX calls a horizontal list,
    // the page ignores the arrows. 7 "didn't move" in a row in the owner's log.
    func testWebArrowsThatMoveNothingFallBackToTab() {
        let app = FakeFocusApp()
        app.web = true
        app.focus = .element("pin")
        app.lists = ["pin": "toolbar"]
        app.roles = ["toolbar": "AXList"]
        app.onKey = [{ /* Down: ignored */ }, { app.focus = .element("watch") }]
        let out = FocusStepper.run(app, pid: 10, window: "W", forward: true, count: 1)
        XCTAssertEqual(app.sent.map(\.0), [125, 48], "arrow, then Tab in the same step")
        XCTAssertEqual(out.report.moved, 1)
        XCTAssertNil(out.report.stopReason)
        XCTAssertEqual(out.landedOn, "watch")
        XCTAssertTrue(out.fellBackToTab)
        XCTAssertEqual(out.firstPlan, .vertical, "the log still shows what was tried first")
    }

    func testWebFallbackPreviousSendsShiftTab() {
        let app = FakeFocusApp()
        app.web = true
        app.focus = .element("pin")
        app.lists = ["pin": "toolbar"]
        app.onKey = [{}, { app.focus = .element("star") }]
        _ = FocusStepper.run(app, pid: 10, window: "W", forward: false, count: 1)
        XCTAssertEqual(app.sent.map(\.0), [126, 48])
        XCTAssertEqual(app.sent.map(\.1), [false, true])
    }

    func testAfterAFallbackTheRunKeepsUsingTab() {
        // "next 3" from the Pin button: only the first step tries the arrows.
        let app = FakeFocusApp()
        app.web = true
        app.focus = .element("a")
        app.lists = ["a": "L", "b": "L", "c": "L", "d": "L"]
        app.onKey = [{}, { app.focus = .element("b") }, { app.focus = .element("c") }, { app.focus = .element("d") }]
        let out = FocusStepper.run(app, pid: 10, window: "W", forward: true, count: 3)
        XCTAssertEqual(app.sent.map(\.0), [125, 48, 48, 48])
        XCTAssertEqual(out.report.moved, 3)
        XCTAssertEqual(out.landedOn, "d")
    }

    func testWebArrowsThatWorkDontTab() {
        // An ARIA menu the page does drive with the arrows (the Watch menu).
        let app = FakeFocusApp()
        app.web = true
        app.focus = .element("item1")
        app.lists = ["item1": "menu", "item2": "menu"]
        app.roles = ["menu": "AXMenu"]
        app.onKey = [{ app.focus = .element("item2") }, { XCTFail("Tab sent after the arrow worked") }]
        let out = FocusStepper.run(app, pid: 10, window: "W", forward: true, count: 1)
        XCTAssertEqual(app.sent.map(\.0), [125])
        XCTAssertFalse(out.fellBackToTab)
        XCTAssertFalse(out.triedTab)
    }

    func testNativeListsNeverFallBack() {
        // Outside a web page the arrows are the app's own behaviour: a Tab
        // would leave the list, so a stuck arrow just stops.
        let app = FakeFocusApp()
        app.focus = .element("row")
        app.lists = ["row": "table"]
        app.roles = ["table": "AXTable"]
        let out = FocusStepper.run(app, pid: 10, window: "W", forward: true, count: 1)
        XCTAssertEqual(app.sent.map(\.0), [125])
        XCTAssertEqual(out.report.stopReason, "focus didn't move")
        XCTAssertFalse(out.triedTab)
    }

    func testWebFallbackThatAlsoFailsStops() {
        let app = FakeFocusApp()
        app.web = true
        app.focus = .element("pin")
        app.lists = ["pin": "toolbar"]
        let out = FocusStepper.run(app, pid: 10, window: "W", forward: true, count: 3)
        XCTAssertEqual(app.sent.map(\.0), [125, 48])
        XCTAssertEqual(out.report.summary, "moved 0 of 3 (focus didn't move)")
        XCTAssertTrue(out.triedTab)
        XCTAssertFalse(out.fellBackToTab)
    }

    func testWebFallbackIsNotSentToAnotherWindow() {
        // The arrow opened a window: no Tab follows it.
        let app = FakeFocusApp()
        app.web = true
        app.focus = .element("pin")
        app.lists = ["pin": "toolbar"]
        app.onKey = [{ app.window = "popup" }, { XCTFail("Tab sent to another window") }]
        let out = FocusStepper.run(app, pid: 10, window: "W", forward: true, count: 1)
        XCTAssertEqual(out.report.stopReason, "another window is in front")
        XCTAssertFalse(out.triedTab)
    }

    func testWebTabPlanIsUnchanged() {
        // Already Tab (a link in a page): no second key on "didn't move".
        let app = FakeFocusApp()
        app.web = true
        let out = FocusStepper.run(app, pid: 10, window: "W", forward: true, count: 1)
        XCTAssertEqual(app.sent.map(\.0), [48])
        XCTAssertFalse(out.triedTab)
    }

    // #29: Buzz is a WKWebView. With Full Keyboard Access off (the macOS
    // default) WebKit's Tab skips buttons and links, so "select <channel>",
    // "next" never reached the next sidebar item. Option-Tab visits them.
    func testWebKitPagesUseOptionTab() {
        let app = FakeFocusApp()
        app.web = true
        app.webKit = true
        app.focus = .element("channel1")
        app.onKey = [{ app.focus = .element("channel2") }, { app.focus = .element("channel1") }]
        let next = FocusStepper.run(app, pid: 10, window: "W", forward: true, count: 1)
        XCTAssertEqual(next.firstPlan, .allItemsTab)
        _ = FocusStepper.run(app, pid: 10, window: "W", forward: false, count: 1)
        XCTAssertEqual(app.sent.map(\.0), [48, 48])
        XCTAssertEqual(app.options, [true, true], "Option held both ways")
        XCTAssertEqual(app.sent.map(\.1), [false, true], "previous adds Shift")
    }

    func testFromThePageItselfOnWebKitUsesOptionTab() {
        // #32 review: after "unfocus" focus is on the AXWebArea; a button
        // comes before the first text field. "next" must reach the button.
        let app = FakeFocusApp()
        app.web = true // the fake's isOnWebPage covers the page element itself
        app.webKit = true
        app.focus = .element("page")
        app.roles = ["page": "AXWebArea", "field": "AXTextField"]
        app.onKey = [{ app.focus = .element(app.options.last == true ? "button" : "field") }]
        let out = FocusStepper.run(app, pid: 10, window: "W", forward: true, count: 1)
        XCTAssertEqual(out.landedOn, "button")
        XCTAssertEqual(app.options, [true])
    }

    func testWebKitArrowFallbackUsesOptionTab() {
        let app = FakeFocusApp()
        app.web = true
        app.webKit = true
        app.focus = .element("pin")
        app.lists = ["pin": "toolbar"]
        app.onKey = [{}, { app.focus = .element("watch") }]
        let out = FocusStepper.run(app, pid: 10, window: "W", forward: true, count: 1)
        XCTAssertEqual(app.sent.map(\.0), [125, 48])
        XCTAssertEqual(app.options, [false, true])
        XCTAssertTrue(out.fellBackToTab)
    }

    func testChromiumPagesUsePlainTab() {
        let app = FakeFocusApp()
        app.web = true
        app.onKey = [{ app.focus = .element("button2") }]
        _ = FocusStepper.run(app, pid: 10, window: "W", forward: true, count: 1)
        XCTAssertEqual(app.options, [false])
    }

    func testStartsInATextAreaRefusesWithoutSendingAnything() {
        let app = FakeFocusApp()
        app.focus = .element("terminal")
        app.roles = ["terminal": "AXTextArea"]
        let out = FocusStepper.run(app, pid: 10, window: "W", forward: true, count: 1)
        XCTAssertTrue(app.sent.isEmpty)
        XCTAssertEqual(out.firstPlan, .refuseText)
    }
}

final class FocusNavConfigTests: XCTestCase {
    func testUserClickVerbSelectKeepsWorking() throws {
        // Review of a0bc3c7: the previous release accepted this file.
        let c = try ConfigLoader.load(#"{"version":1,"verbs":{"click":["select"]}}"#).get()
        XCTAssertEqual(CommandGrammar(config: c).parse("select notifications"), .click(label: "notifications"))
        // Without that binding, select is the new verb.
        XCTAssertEqual(CommandGrammar().parse("select notifications"), .select(label: "notifications"))
        // A macro or alias "select" also keeps the file loading.
        XCTAssertNoThrow(try ConfigLoader.load(#"{"version":1,"commands":[{"say":["select"],"keys":"cmd+a"}]}"#).get())
    }

    func testFocusedListIsTheList() {
        XCTAssertEqual(FocusMovePlan.plan(focused: .init(role: "AXTable"), ancestors: [], horizontalLayout: nil), .vertical)
        XCTAssertEqual(FocusMovePlan.plan(focused: .init(role: "AXTabGroup"), ancestors: [], horizontalLayout: nil), .horizontal)
    }
}

final class FocusNavRedactionTests: XCTestCase {
    func testHistoryOffLogsNoSpokenWordsOrUILabels() {
        // Spoken target in an unsupported select, UI label in a move result.
        var a = ActionRecord(time: Date(), transcript: "select zebracorn", command: "select",
                             result: "unsupported: Brave didn't take focus or selection for Link “Quokkaville”; try \"click zebracorn\" or \"show numbers\"")
        a.target = "zebracorn"
        a.matched = "Quokkaville"
        var b = ActionRecord(time: Date(), transcript: "next 2", command: "move-focus",
                             result: "ok (moved 2 of 2: now Button “Quokkaville”)")
        b.matched = "Button “Quokkaville”"
        for r in [a, b] {
            let line = r.redactedForLog().jsonLine()
            XCTAssertFalse(line.contains("zebracorn"), line)
            XCTAssertFalse(line.contains("Quokkaville"), line)
        }
        XCTAssertTrue(a.redactedForLog().result.hasPrefix("unsupported"))
        XCTAssertTrue(b.redactedForLog().jsonLine().contains(#""result":"ok""#))
    }
}
