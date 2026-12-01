import Foundation

/// The AX tree walk's order and budget (#48 follow-up to the Buzz thread
/// pane). A plain depth-first walk spends its node budget in tree order, so
/// a long scrolled-off history early in the tree (Buzz's thread pane: 183
/// replies, the visible newest ones and the composer last) used up all 4,000
/// nodes before anything on screen in a later pane. This walk visits
/// on-screen subtrees first: an element whose frame lies entirely outside
/// the window is set aside with its whole subtree and walked, in the order
/// it was met, only after everything on screen, with whatever budget is left.
public enum TreeWalk {
    public struct Visit<Element> {
        public let element: Element
        public let depth: Int
        /// Index of the parent in the result; nil for the root.
        public let parent: Int?
    }

    /// - frame: the element's frame in the window's coordinates, nil when it
    ///   has none (those are never set aside: containers without a frame
    ///   still hold visible children).
    /// - Returns: the visits (parents always before their children) and
    ///   whether a limit cut the walk short.
    public static func walk<Element>(
        root: Element,
        children: (Element) -> [Element],
        frame: (Element) -> AXRect?,
        window: AXRect?,
        maxNodes: Int,
        maxDepth: Int
    ) -> (visits: [Visit<Element>], truncated: Bool) {
        var visits: [Visit<Element>] = []
        var deferred: [(Element, Int, Int?)] = []
        var truncated = false

        func offscreen(_ e: Element) -> Bool {
            guard let window, let f = frame(e), !f.isEmpty else { return false }
            return f.intersection(window) == nil
        }

        func visit(_ e: Element, _ depth: Int, _ parent: Int?, deferring: Bool) {
            if visits.count >= maxNodes || depth > maxDepth { truncated = true; return }
            let me = visits.count
            visits.append(Visit(element: e, depth: depth, parent: parent))
            for kid in children(e) {
                if visits.count >= maxNodes { truncated = true; return }
                if deferring, offscreen(kid) {
                    deferred.append((kid, depth + 1, me))
                } else {
                    visit(kid, depth + 1, me, deferring: deferring)
                }
            }
        }

        visit(root, 0, nil, deferring: true)
        // Set-aside subtrees, in the order they were met. Nothing in them is
        // on screen, so they aren't split further.
        for (e, depth, parent) in deferred {
            if visits.count >= maxNodes { truncated = true; break }
            visit(e, depth, parent, deferring: false)
        }
        return (visits, truncated)
    }

    /// For an ambiguous click or select: of `candidates` (node indices),
    /// the one that shares the deepest ancestor with `focused`, or nil when
    /// focus is unknown or two candidates tie for it. In Buzz, two "Send
    /// message" buttons (channel and thread composer) tie on their label;
    /// the one in the composer you are typing in shares the form with the
    /// focused text box, so it wins.
    public static func nearestToFocus(_ candidates: [Int], focused: Int?, parent: [Int?]) -> Int? {
        guard let focused, candidates.count > 1 else { return nil }
        func ancestors(_ i: Int) -> [Int] {
            var out: [Int] = [], cur: Int? = i
            while let c = cur { out.append(c); cur = parent[c] }
            return out.reversed() // root first
        }
        let f = ancestors(focused)
        let shared = candidates.map { c -> Int in
            let a = ancestors(c)
            var n = 0
            while n < a.count, n < f.count, a[n] == f[n] { n += 1 }
            return n
        }
        guard let best = shared.max(), shared.filter({ $0 == best }).count == 1 else { return nil }
        return candidates[shared.firstIndex(of: best)!]
    }

    /// The tie-break for an ambiguous match, by node index. Only identical
    /// controls are broken: every tied label must read the same (two "Send
    /// message" buttons), never two different words that sound alike.
    public static func breakTie(labels: [String], nodes: [Int], focused: Int?, parent: [Int?]) -> Int? {
        let words = Set(labels.map { Normalize.words($0) })
        guard words.count == 1 else { return nil }
        return nearestToFocus(nodes, focused: focused, parent: parent)
    }
}
