import Foundation

/// How "next" / "previous" moves focus, decided from the focused element and
/// its ancestors only: no per-app rules (#26). Apps already move through
/// lists and menus with the arrow keys and through everything else with Tab;
/// this picks which of those the app would expect.
public enum FocusMovePlan: Equatable, Sendable {
    /// Tab / Shift-Tab.
    case tab
    /// Option-Tab / Option-Shift-Tab: Tab through every item on a WebKit
    /// page (Safari, WKWebView apps such as Buzz). With Full Keyboard Access
    /// off, the macOS default, WebKit's plain Tab visits only text fields
    /// and pop-ups and skips buttons and links; Option-Tab visits all of
    /// them (WebKit EventHandlerMac `tabsToAllFormControls`, #29).
    case allItemsTab
    /// Down / Up.
    case vertical
    /// Right / Left.
    case horizontal
    /// The focus is in multi-line text (or a terminal): Tab would insert a
    /// tab or trigger completion. Refused.
    case refuseText

    public struct Node: Equatable, Sendable {
        public let role: String
        public let subrole: String?
        public init(role: String, subrole: String? = nil) {
            self.role = role
            self.subrole = subrole
        }
    }

    /// Roles whose items the arrow keys walk.
    public static let listRoles: Set<String> = ["AXList", "AXTable", "AXOutline", "AXMenu", "AXMenuBar", "AXRadioGroup", "AXTabGroup"]
    static let horizontalByDefault: Set<String> = ["AXMenuBar", "AXRadioGroup", "AXTabGroup"]
    /// How far up to look for a list. A focused cell sits in a row in a
    /// table; deeper than this the focus is not "in" the list.
    static let maxDepth = 4

    /// - Parameters:
    ///   - focused: the focused element.
    ///   - ancestors: its parents, nearest first.
    ///   - horizontalLayout: for the list found, whether its items run left
    ///     to right (from their frames); nil if unknown.
    public static func plan(focused: Node, ancestors: [Node], horizontalLayout: Bool?) -> FocusMovePlan {
        // Multi-line text, including terminal views (AXTextArea): refuse.
        // A single-line AXTextField Tabs out as normal.
        if focused.role == "AXTextArea" { return .refuseText }
        if focused.role == "AXTextField" || focused.role == "AXComboBox" || focused.role == "AXSearchField" { return .tab }

        let insideWeb = ancestors.contains { $0.role == "AXWebArea" }
        // The focused element may be the list itself (a focused table whose
        // selected row moves while AX focus stays put): count it first.
        for a in [focused] + Array(ancestors.prefix(maxDepth)) {
            if a.role == "AXWebArea" { break } // never look past the page root
            guard listRoles.contains(a.role) else { continue }
            // On web pages a plain <ul> is an AXList with subrole
            // AXContentList, and the page moves through it with Tab, not the
            // arrows. ARIA listboxes, menus and tab lists use the arrows.
            if insideWeb, a.role == "AXList", a.subrole == "AXContentList" { return .tab }
            let horizontal = horizontalLayout ?? horizontalByDefault.contains(a.role)
            return horizontal ? .horizontal : .vertical
        }
        return .tab
    }

    /// The Tab plan for a page: `allItemsTab` on WebKit pages, else `tab`.
    public static func tab(onWebKitPage: Bool) -> FocusMovePlan {
        onWebKitPage ? .allItemsTab : .tab
    }

    /// WebKit browsers with a user setting that inverts Option-Tab: Safari's
    /// "Press Tab to highlight each item" (WebKit `tabsToLinks`). With it on,
    /// plain Tab visits every item and Option-Tab skips buttons and links;
    /// with it off, the reverse. zipsqueal can't read Safari's setting
    /// without a privacy prompt, so these keep plain Tab, as before #29.
    /// WKWebView apps (Buzz) get WebKit's default, `tabFocusesLinks` off.
    public static let webKitBrowsersWithTabSetting: Set<String> = [
        "com.apple.Safari", "com.apple.SafariTechnologyPreview", "com.kagi.kagimacOS",
    ]

    /// Whether a WebKit app's pages get Option-Tab: everything but the
    /// browsers whose Tab setting is the user's.
    public static func webKitUsesOptionTab(bundleID: String?) -> Bool {
        guard let bundleID else { return false }
        return !webKitBrowsersWithTabSetting.contains(bundleID)
    }

    /// Whether the keys go with Option held.
    public var option: Bool { self == .allItemsTab }

    /// Key codes (forward, backward) and whether backward needs Shift.
    public var keys: (forward: UInt16, backward: UInt16, backwardShift: Bool)? {
        switch self {
        case .tab, .allItemsTab: (48, 48, true) // Tab / Shift-Tab
        case .vertical: (125, 126, false) // Down / Up
        case .horizontal: (124, 123, false) // Right / Left
        case .refuseText: nil
        }
    }

    /// Whether items laid out with these frames (x, y of their origins, in
    /// order) run horizontally: they move further sideways than down.
    public static func isHorizontal(_ origins: [(x: Double, y: Double)]) -> Bool? {
        guard origins.count >= 2 else { return nil }
        let dx = abs(origins[1].x - origins[0].x), dy = abs(origins[1].y - origins[0].y)
        if dx == 0 && dy == 0 { return nil }
        return dx > dy
    }
}

/// Outcome of a multi-step move, for the readout.
public struct FocusMoveReport: Equatable, Sendable {
    public var requested: Int
    public var moved: Int
    public var stopReason: String?

    public init(requested: Int, moved: Int, stopReason: String? = nil) {
        self.requested = requested
        self.moved = moved
        self.stopReason = stopReason
    }

    public var summary: String {
        var s = requested == 1 ? (moved == 1 ? "moved" : "didn't move") : "moved \(moved) of \(requested)"
        if let r = stopReason { s += " (\(r))" }
        return s
    }
}

/// What `FocusStepper` needs from the running app; the app implements it
/// with AX and key events, tests with a fake. `E` is an element identity.
public protocol FocusEnvironment {
    associatedtype E: Equatable
    func frontPID() -> Int32?
    func focusedWindow() -> E?
    func focused() -> FocusRead<E>
    /// The plan for this element, and the list it is in (or is), if any.
    func plan(for element: E) -> (plan: FocusMovePlan, list: E?)
    /// The list's selected item (row or child), if it reports one.
    func selection(in list: E) -> E?
    func send(key: UInt16, shift: Bool, option: Bool)
    /// Lets the app react to the key.
    func settle()
    /// Whether the element is inside a web page (an AXWebArea ancestor at
    /// any depth). There, arrow keys that move nothing fall back to Tab.
    func isOnWebPage(_ element: E) -> Bool
    /// The Tab plan on this app's web pages (`allItemsTab` for WebKit).
    var webTabPlan: FocusMovePlan { get }
}

public extension FocusEnvironment {
    func isOnWebPage(_ element: E) -> Bool { false }
    var webTabPlan: FocusMovePlan { .tab }
}

/// "next N" / "previous N", one step at a time, re-deciding everything
/// each step (#26 review): the plan is recomputed for the element focus is
/// on now, so a Tab that lands in a text area stops the run instead of
/// sending a second Tab into it; the app and window are re-checked after
/// every key before the step is credited; and a step counts when either
/// AX focus moved or the list's selected item changed (a focused table
/// moves its selection while focus stays on the table).
///
/// On web pages the plan is a guess from ARIA roles, and pages often
/// declare a list or toolbar they don't drive with the arrows (#29: GitHub's
/// Pin button, Hermes' sidebar). So when an arrow key there moves neither
/// focus nor the selection, the same step sends Tab / Shift-Tab instead, and
/// the rest of the run uses Tab for arrow plans.
public enum FocusStepper {
    public struct Outcome<E: Equatable> {
        public var report: FocusMoveReport
        /// Focused element, or the list's selected item when that is what moved.
        public var landedOn: E?
        /// The plan of the first step (for the log).
        public var firstPlan: FocusMovePlan?
        /// An arrow plan was replaced by Tab because the arrows moved nothing.
        public var fellBackToTab = false
        /// Tab was tried after the arrows moved nothing (whether or not it worked).
        public var triedTab = false
    }

    /// `window` is the focused window captured at key press, not now: the
    /// user may have switched windows while speech was transcribed. Nil
    /// (unknown at press) sends nothing, since nothing can be verified.
    public static func run<Env: FocusEnvironment>(_ env: Env, pid: Int32, window pressWindow: Env.E?, forward: Bool, count: Int) -> Outcome<Env.E> {
        var out = Outcome<Env.E>(report: FocusMoveReport(requested: count, moved: 0), landedOn: nil, firstPlan: nil)
        guard let window = pressWindow else {
            out.report.stopReason = "the window at key press is unknown"
            return out
        }
        guard case let .element(start) = env.focused() else {
            out.report.stopReason = "nothing has focus"
            return out
        }
        var current = start
        out.landedOn = start
        var preferTab = false // the arrows already failed on this page
        for _ in 0..<count {
            guard env.frontPID() == pid else { out.report.stopReason = "another app is in front"; break }
            guard let w = env.focusedWindow(), w == window else { out.report.stopReason = "another window is in front"; break }
            guard env.focused() == .element(current) else { out.report.stopReason = "focus changed elsewhere"; break }

            var (plan, list) = env.plan(for: current)
            if out.firstPlan == nil { out.firstPlan = plan }
            let isArrows = plan == .vertical || plan == .horizontal
            let onWeb = isArrows && env.isOnWebPage(current)
            if preferTab && onWeb { plan = env.webTabPlan }
            guard plan.keys != nil else { out.report.stopReason = "focus is in a text area"; break }

            /// Sends one key of `plan` and judges it: nil = moved (credited),
            /// otherwise why it stopped. "focus didn't move" is retryable.
            func press(_ plan: FocusMovePlan) -> String? {
                let keys = plan.keys!
                let selectedBefore = list.flatMap(env.selection(in:))
                env.send(key: forward ? keys.forward : keys.backward, shift: !forward && keys.backwardShift, option: plan.option)
                env.settle()
                // The key may have switched app or window (a Tab out of a
                // sheet, a list item that opens a window): don't credit that.
                guard env.frontPID() == pid else { return "another app is in front" }
                guard let w = env.focusedWindow(), w == window else { return "another window is in front" }
                switch env.focused() {
                case let .element(e) where e != current:
                    current = e
                    out.landedOn = e
                    return nil
                case .element:
                    if let list, let after = env.selection(in: list), after != selectedBefore {
                        out.landedOn = after // selection moved, focus stayed on the list
                        return nil
                    }
                    return "focus didn't move"
                case .none:
                    return "focus left the app's elements"
                case let .failed(why):
                    return "focus unreadable (\(why))"
                }
            }

            var stop = press(plan)
            let tabbing = plan == .tab || plan == .allItemsTab
            if stop == "focus didn't move", onWeb, !tabbing {
                // The page ignored the arrows: Tab, in the same step.
                list = nil
                out.triedTab = true
                stop = press(env.webTabPlan)
                if stop == nil {
                    out.fellBackToTab = true
                    preferTab = true
                }
            } else if stop == nil, tabbing, preferTab {
                out.fellBackToTab = true
            }
            if let stop {
                out.report.stopReason = stop
                break
            }
            out.report.moved += 1
        }
        return out
    }
}
