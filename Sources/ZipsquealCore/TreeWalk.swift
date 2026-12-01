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
    /// Children lists longer than this are searched, not scanned: a chat
    /// history is ordered top to bottom, so a binary search on y finds the
    /// visible run in O(log n) frame reads.
    public static let scanLimit = 32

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
        // Frame reads are AX round trips too: bounded like visits.
        var probesLeft = maxNodes

        func probe(_ e: Element) -> AXRect? {
            guard probesLeft > 0 else { return nil }
            probesLeft -= 1
            return frame(e)
        }
        func offscreen(_ f: AXRect?) -> Bool {
            guard let window, let f, !f.isEmpty else { return false }
            return f.intersection(window) == nil
        }

        /// Which children to set aside. Short lists are scanned; long ones
        /// are binary-searched for the run that overlaps the window
        /// vertically. A missing frame, or a list that isn't ordered top to
        /// bottom, falls back to a scan (still bounded by `probesLeft`).
        func setAside(_ kids: [Element]) -> [Bool] {
            guard let window else { return kids.map { _ in false } }
            if kids.count > scanLimit {
                var cache: [Int: AXRect] = [:]
                var ok = true
                func f(_ i: Int) -> AXRect? {
                    if let c = cache[i] { return c }
                    guard let r = probe(kids[i]), !r.isEmpty else { ok = false; return nil }
                    cache[i] = r
                    return r
                }
                func lowerBound(_ pred: (AXRect) -> Bool) -> Int {
                    var lo = 0, hi = kids.count
                    while lo < hi, ok {
                        let mid = (lo + hi) / 2
                        guard let r = f(mid) else { break }
                        if pred(r) { hi = mid } else { lo = mid + 1 }
                    }
                    return lo
                }
                let first = lowerBound { $0.maxY > window.y }
                let end = lowerBound { $0.y >= window.maxY }
                // Every frame read must agree with the split; if one doesn't,
                // the list isn't ordered top to bottom: scan instead.
                let consistent = cache.allSatisfy { i, r in
                    i < first ? r.maxY <= window.y : i >= end ? r.y >= window.maxY : true
                }
                if ok, first <= end, consistent {
                    return kids.indices.map { $0 < first || $0 >= end }
                }
            }
            return kids.map { offscreen(probe($0)) }
        }

        func visit(_ e: Element, _ depth: Int, _ parent: Int?, deferring: Bool) {
            if visits.count >= maxNodes || depth > maxDepth { truncated = true; return }
            let me = visits.count
            visits.append(Visit(element: e, depth: depth, parent: parent))
            let kids = children(e)
            let aside = deferring ? setAside(kids) : kids.map { _ in false }
            for (k, kid) in kids.enumerated() {
                if visits.count >= maxNodes { truncated = true; return }
                if aside[k] {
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
    /// the one in the same composer as the focused text box, or nil. In Buzz
    /// two "Send message" buttons (channel and thread composer) tie on their
    /// label. The winner is the candidate whose lowest common ancestor with
    /// focus is deepest, and only when that ancestor is a composer-sized
    /// group: it holds no text box but the focused one and none of the other
    /// candidates. Focus in a search box beside a composer shares only the
    /// whole pane (which holds two text boxes), so it stays ambiguous.
    public static func nearestToFocus(_ candidates: [Int], focused: Int?, parent: [Int?], isTextInput: [Bool]) -> Int? {
        guard let focused, candidates.count > 1, isTextInput[focused] else { return nil }
        func ancestors(_ i: Int) -> [Int] {
            var out: [Int] = [], cur: Int? = i
            while let c = cur { out.append(c); cur = parent[c] }
            return out.reversed() // root first
        }
        let f = ancestors(focused)
        let lca = candidates.map { c -> Int in
            let a = ancestors(c)
            var n = 0
            while n < a.count, n < f.count, a[n] == f[n] { n += 1 }
            return f[n - 1]
        }
        let depth = lca.map { f.firstIndex(of: $0)! }
        guard let best = depth.max(), depth.filter({ $0 == best }).count == 1 else { return nil }
        let k = depth.firstIndex(of: best)!
        let group = lca[k]
        func inside(_ i: Int) -> Bool { ancestors(i).contains(group) }
        let inputs = isTextInput.indices.filter { isTextInput[$0] && inside($0) }
        guard inputs == [focused], candidates.filter(inside) == [candidates[k]] else { return nil }
        return candidates[k]
    }

    /// The tie-break for an ambiguous match, by node index. Only identical
    /// controls are broken: every tied label must read the same (two "Send
    /// message" buttons), never two different words that sound alike.
    public static func breakTie(labels: [String], nodes: [Int], focused: Int?, parent: [Int?], isTextInput: [Bool]) -> Int? {
        let words = Set(labels.map { Normalize.words($0) })
        guard words.count == 1 else { return nil }
        return nearestToFocus(nodes, focused: focused, parent: parent, isTextInput: isTextInput)
    }
}
