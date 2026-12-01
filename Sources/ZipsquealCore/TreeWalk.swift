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
    /// A budget of `maxNodes` units pays for every visit and every frame
    /// read. Each node probes its children's frames, sets aside the ones
    /// wholly outside the window, and shares what's left of its budget
    /// among the on-screen ones in turn (each gets an equal part of what
    /// remains; what a child doesn't use passes to the next). So no pane
    /// can spend another pane's share. Whatever a node couldn't reach (set
    /// aside, or past its share) is walked afterwards, in the order met,
    /// with the budget still left.
    public static func walk<Element>(
        root: Element,
        children: (Element) -> [Element],
        frame: (Element) -> AXRect?,
        window: AXRect?,
        maxNodes: Int,
        maxDepth: Int
    ) -> (visits: [Visit<Element>], truncated: Bool) {
        var visits: [Visit<Element>] = []
        var later: [(Element, Int, Int)] = []   // (element, depth, parent index)
        var truncated = false

        func offscreen(_ f: AXRect?) -> Bool {
            guard let window, let f, !f.isEmpty else { return false }
            return f.intersection(window) == nil
        }

        /// Visits `e` and its on-screen descendants within `budget`; returns
        /// the units spent.
        func fair(_ e: Element, _ depth: Int, _ parent: Int?, budget: Int) -> Int {
            guard budget > 0, depth <= maxDepth else { truncated = true; return 0 }
            let me = visits.count
            visits.append(Visit(element: e, depth: depth, parent: parent))
            var spent = 1
            let kids = children(e)
            // Probe from both ends towards the middle: a list scrolled to its
            // end (a chat) shows its last children, one at its start its
            // first, and neither is assumed. Stop while there is still one
            // unit per on-screen child found, so each can at least be visited.
            var visible = [Bool](repeating: false, count: kids.count)
            var found = 0
            var lo = 0, hi = kids.count - 1, fromStart = true
            while lo <= hi, budget - spent > found + 1 {
                let k = fromStart ? lo : hi
                if fromStart { lo += 1 } else { hi -= 1 }
                fromStart.toggle()
                spent += 1
                if window == nil || !offscreen(frame(kids[k])) { visible[k] = true; found += 1 }
            }
            let shown = kids.indices.filter { visible[$0] }
            var walked = [Bool](repeating: false, count: kids.count)
            for (n, k) in shown.enumerated() {
                let left = budget - spent
                guard left > 0 else { break }
                let share = (left + shown.count - n - 1) / (shown.count - n)
                spent += fair(kids[k], depth + 1, me, budget: share)
                walked[k] = true
            }
            // Everything not walked here (off screen, unprobed, or past the
            // budget) comes later, in tree order.
            for k in kids.indices where !walked[k] { later.append((kids[k], depth + 1, me)) }
            return spent
        }

        let used = fair(root, 0, nil, budget: maxNodes)
        var left = maxNodes - used
        // Then the rest, in the order met: plain depth-first, no frame reads.
        func plain(_ e: Element, _ depth: Int, _ parent: Int) {
            guard left > 0, depth <= maxDepth else { truncated = true; return }
            let me = visits.count
            visits.append(Visit(element: e, depth: depth, parent: parent))
            left -= 1
            for kid in children(e) { plain(kid, depth + 1, me); if left <= 0 { truncated = true; return } }
        }
        for (e, depth, parent) in later {
            if left <= 0 { truncated = true; break }
            plain(e, depth, parent)
        }
        return (visits, truncated)
    }

    /// For an ambiguous click or select: of `candidates` (node indices),
    /// the one that shares a form with the focused element, or nil. Only
    /// positive evidence counts: an ancestor that is a form (`AXForm`, or a
    /// web form, which WebKit exposes as AXGroup / AXLandmarkForm) holding
    /// the focused element and exactly one candidate. Buzz's composers are
    /// forms ("Send a message to …", "Reply to thread"), so focus in one
    /// picks its own Send; focus anywhere else leaves the tie in place.
    public static func breakTie(labels: [String], nodes: [Int], focused: Int?, parent: [Int?], isForm: [Bool]) -> Int? {
        guard Set(labels.map { Normalize.words($0) }).count == 1, let focused, nodes.count > 1 else { return nil }
        func ancestors(_ i: Int) -> Set<Int> {
            var out = Set<Int>(), cur = parent[i]
            while let c = cur { out.insert(c); cur = parent[c] }
            return out
        }
        let forms = ancestors(focused).filter { isForm[$0] }
        guard !forms.isEmpty else { return nil }
        let sharing = nodes.filter { !ancestors($0).isDisjoint(with: forms) }
        return sharing.count == 1 ? sharing[0] : nil
    }
}
