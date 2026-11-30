import Foundation

/// How "next" / "previous" moves focus, decided from the focused element and
/// its ancestors only: no per-app rules (#26). Apps already move through
/// lists and menus with the arrow keys and through everything else with Tab;
/// this picks which of those the app would expect.
public enum FocusMovePlan: Equatable, Sendable {
    /// Tab / Shift-Tab.
    case tab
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
        for a in ancestors.prefix(maxDepth) {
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

    /// Key codes (forward, backward) and whether backward needs Shift.
    public var keys: (forward: UInt16, backward: UInt16, backwardShift: Bool)? {
        switch self {
        case .tab: (48, 48, true)        // Tab / Shift-Tab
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
