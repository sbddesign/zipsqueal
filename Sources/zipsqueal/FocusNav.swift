import AppKit
import ApplicationServices
import ZipsquealCore

/// "select <label>", "next" / "previous [n]" and "activate" (#26). General
/// only: everything is decided from roles, frames and the app's own
/// keyboard behaviour, never from which app this is.
extension Actions {
    /// Roles "select" may target besides anything pressable: list and table
    /// items that are selectable rather than pressable.
    static let selectableRoles: Set<String> = ["AXRow", "AXCell", "AXOutlineRow", "AXMenuItem", "AXRadioButton", "AXTab"]

    static func select(_ spoken: String, _ s: AXSnapshot, _ r: inout ActionRecord) {
        let nodes = s.nodes.indices.filter { i in
            let n = s.nodes[i]
            return n.label != nil && (n.pressable || n.isTextInput || selectableRoles.contains(n.role))
        }
        let cands = nodes.enumerated().map { Candidate(label: s.nodes[$1].label ?? "", order: $0, payload: $1) }
        guard let m = FuzzyMatcher.best(spoken, in: cands) else {
            r.result = "no-match (\(nodes.count) selectable elements)"
            return
        }
        r.matched = m.candidate.label
        r.score = (m.score * 1000).rounded() / 1000
        r.runnerUp = m.runnerUp?.label
        var chosen = m.candidate.payload
        if m.isAmbiguous {
            let tied = [m.candidate] + m.contenders
            if let best = TreeWalk.breakTie(labels: tied.map(\.label), nodes: tied.map(\.payload),
                                            focused: s.focusedIndex, parent: s.nodes.map(\.parent),
                                            isTextInput: s.nodes.map(\.isTextInput)) {
                chosen = best
            } else {
                let labels = tied.prefix(5).map { "\"\($0.label)\"" }.joined(separator: ", ")
                r.result = "ambiguous: \(1 + m.contenders.count) matches (\(labels)); nothing done"
                return
            }
        }
        guard let app = s.app, focusedApp()?.processIdentifier == app.processIdentifier else {
            r.result = "cancelled: front app changed since key press; nothing selected"
            return
        }
        let i = chosen
        let node = s.nodes[i]
        let axApp = AXElement.app(app.processIdentifier)

        // Selection, where the container supports it: a row in a table or
        // outline, or an element with its own AXSelected. This can open
        // things (a conversation, say), so the readout says "selected".
        var selected = false
        var tried: [String] = []
        if node.role == "AXRow" || node.role == "AXOutlineRow",
           let table = ancestor(of: i, in: s, roles: ["AXTable", "AXOutline", "AXList"]) {
            let e = table.set(kAXSelectedRowsAttribute, [node.element.ref] as CFArray)
            tried.append("AXSelectedRows: \(e.name)")
            selected = e == .success
        }
        if !selected, settable(node.element, kAXSelectedAttribute) {
            let e = node.element.set(kAXSelectedAttribute, kCFBooleanTrue)
            tried.append("AXSelected: \(e.name)")
            selected = e == .success
        }
        let f = node.element.set(kAXFocusedAttribute, kCFBooleanTrue)
        tried.append("AXFocused: \(f.name)")
        Thread.sleep(forTimeInterval: 0.08)
        let focusedNow = (axApp.focusRead() == .element(node.element))
        r.method = tried.joined(separator: "; ")
        if selected {
            r.result = "ok (selected \(describe(node)))"
        } else if focusedNow {
            r.result = "ok (focused \(describe(node)))"
        } else {
            r.result = "unsupported: \(app.localizedName ?? "app") didn't take focus or selection for \(describe(node)); try \"click \(spoken)\" or \"show numbers\""
        }
    }

    /// The running app, for `FocusStepper`. Keys go to `pid` only.
    struct AXFocusEnv: FocusEnvironment {
        let pid: pid_t
        let app: AXElement
        /// The app draws its pages with WebKit (Safari, WKWebView apps).
        var webKit = false

        func frontPID() -> Int32? { Actions.focusedApp()?.processIdentifier }
        func focusedWindow() -> AXElement? { app.element(kAXFocusedWindowAttribute) }
        func focused() -> FocusRead<AXElement> { app.focusRead() }
        func plan(for e: AXElement) -> (plan: FocusMovePlan, list: AXElement?) {
            let (p, list) = Actions.planFor(e)
            if p == .tab, webKit, Actions.isOnWebPage(e) { return (.allItemsTab, list) }
            return (p, list)
        }
        var webTabPlan: FocusMovePlan { .tab(onWebKitPage: webKit) }
        func selection(in list: AXElement) -> AXElement? {
            // Tables and outlines report selected rows; other lists may
            // report selected children.
            list.elements(kAXSelectedRowsAttribute).first ?? list.elements(kAXSelectedChildrenAttribute).first
        }
        func send(key: UInt16, shift: Bool, option: Bool) {
            var r = ActionRecord(time: Date(), transcript: "", command: "", result: "")
            Actions.postKeyTo(pid, key, shift: shift, option: option, &r)
        }
        func settle() { Thread.sleep(forTimeInterval: 0.09) }
        func isOnWebPage(_ e: AXElement) -> Bool { Actions.isOnWebPage(e) }
    }

    static func moveFocus(forward: Bool, count: Int, _ s: AXSnapshot, _ r: inout ActionRecord) {
        guard let app = s.app else {
            r.result = "cancelled: no front app at key press"
            return
        }
        guard focusedApp()?.processIdentifier == app.processIdentifier else {
            r.result = "cancelled: front app changed since key press; no keys sent"
            return
        }
        let env = AXFocusEnv(pid: app.processIdentifier, app: AXElement.app(app.processIdentifier),
                             webKit: AXFlags.isWebKitFamily(app) && FocusMovePlan.webKitUsesOptionTab(bundleID: app.bundleIdentifier))
        // The window captured at key press: a switch to another window of
        // the same app during transcription must not receive the keys.
        let out = FocusStepper.run(env, pid: app.processIdentifier, window: s.windowAtPress, forward: forward, count: count)
        r.method = out.firstPlan.map { "\($0)" + (out.fellBackToTab ? " → \(env.webTabPlan)" : out.triedTab ? " → \(env.webTabPlan) (no move)" : "") }
        r.matched = out.landedOn.map(describe)
        switch (out.firstPlan, out.report.moved) {
        case (.refuseText?, 0):
            r.result = "refused: focus is in a text area; say \"unfocus\" first, or \"next field\""
        case (nil, _) where out.report.stopReason == "nothing has focus":
            r.result = "no-match: nothing has focus in \(app.localizedName ?? "the app"); say \"select <label>\" first"
        case (nil, _):
            r.result = "cancelled: \(out.report.stopReason ?? "focus changed"); no keys sent"
        case (let plan?, 0):
            let tabName = env.webTabPlan == .allItemsTab ? "Option-Tab" : "Tab"
            let keys = plan == .tab ? "Tab" : plan == .allItemsTab ? "Option-Tab" : out.triedTab ? "the arrow keys and \(tabName)" : "the arrow keys"
            r.result = "unsupported: \(out.report.summary); \(app.localizedName ?? "the app") ignored \(keys) here"
        default:
            r.result = "ok (\(out.report.summary): now \(out.landedOn.map(describe) ?? "?"))"
        }
    }

    static func activate(_ s: AXSnapshot, _ r: inout ActionRecord) {
        guard let app = s.app, focusedApp()?.processIdentifier == app.processIdentifier else {
            r.result = "cancelled: front app changed since key press; nothing pressed"
            return
        }
        guard case let .element(e) = AXElement.app(app.processIdentifier).focusRead() else {
            r.result = "no-match: nothing has focus; say \"select <label>\" first"
            return
        }
        r.matched = describe(e)
        if textInputRoles.contains(e.role) {
            r.result = "refused: the focus is in a text field; nothing to press"
            return
        }
        guard e.actions.contains(kAXPressAction) else {
            r.result = "unsupported: \(describe(e)) can't be pressed through accessibility; try \"show numbers\""
            return
        }
        let err = e.perform(kAXPressAction)
        r.method = "AXPress"
        r.result = err == .success ? "ok (pressed \(describe(e)))" : "failed: \(err.name)"
    }

    // MARK: helpers

    /// Whether `e` is a web page or sits inside one: itself or an AXWebArea
    /// ancestor at any depth (GitHub buttons can be 20+ levels down),
    /// stopping at the window. The page itself counts: "unfocus" in Hermes
    /// leaves focus on the AXWebArea, and "next" from there is on the page.
    static func isOnWebPage(_ e: AXElement) -> Bool {
        if e.role == "AXWebArea" { return true }
        var cur = e.element(kAXParentAttribute)
        var depth = 0
        while let c = cur, depth < 64 {
            if c.role == "AXWebArea" { return true }
            if c.role == "AXWindow" || c.role == "AXApplication" { return false }
            cur = c.element(kAXParentAttribute)
            depth += 1
        }
        return false
    }

    /// Walks up from the focused element and asks `FocusMovePlan` what to do.
    static func planFor(_ focused: AXElement) -> (FocusMovePlan, AXElement?) {
        var chain: [(FocusMovePlan.Node, AXElement)] = []
        var cur = focused.element(kAXParentAttribute)
        while let c = cur, chain.count < 8 {
            chain.append((FocusMovePlan.Node(role: c.role, subrole: c.subrole), c))
            if c.role == "AXWindow" { break }
            cur = c.element(kAXParentAttribute)
        }
        // Orientation from the list's first two children, if there is a list.
        let container = FocusMovePlan.listRoles.contains(focused.role)
            ? focused : chain.first { FocusMovePlan.listRoles.contains($0.0.role) }?.1
        var horizontal: Bool?
        if let container {
            let kids = container.children.prefix(2).compactMap { (k: AXElement) in k.frame }
            horizontal = FocusMovePlan.isHorizontal(kids.map { (x: $0.x, y: $0.y) })
        }
        let plan = FocusMovePlan.plan(focused: .init(role: focused.role, subrole: focused.subrole),
                                      ancestors: chain.map(\.0), horizontalLayout: horizontal)
        return (plan, container)
    }

    static func ancestor(of i: Int, in s: AXSnapshot, roles: Set<String>) -> AXElement? {
        var p = s.nodes[i].parent
        var depth = 0
        while let pi = p, depth < 4 {
            if roles.contains(s.nodes[pi].role) { return s.nodes[pi].element }
            p = s.nodes[pi].parent
            depth += 1
        }
        return nil
    }

    static func settable(_ e: AXElement, _ attr: String) -> Bool {
        var ok: DarwinBoolean = false
        return AXUIElementIsAttributeSettable(e.ref, attr as CFString, &ok) == .success && ok.boolValue
    }

    static func describe(_ n: AXNode) -> String {
        "\(n.role.replacingOccurrences(of: "AX", with: "")) “\(n.label ?? "unlabeled")”"
    }

    static func describe(_ e: AXElement) -> String {
        "\(e.role.replacingOccurrences(of: "AX", with: "")) “\(e.label ?? "unlabeled")”"
    }
}
