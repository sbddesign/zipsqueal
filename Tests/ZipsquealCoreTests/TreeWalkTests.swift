import XCTest
@testable import ZipsquealCore

final class TreeWalkTests: XCTestCase {
    /// A fake tree: id -> (frame, children).
    struct Tree {
        var frames: [Int: AXRect] = [:]
        var kids: [Int: [Int]] = [:]
        func walk(cap: Int, window: AXRect? = AXRect(x: 0, y: 0, width: 1000, height: 800)) -> (visits: [TreeWalk.Visit<Int>], truncated: Bool) {
            TreeWalk.walk(root: 0, children: { kids[$0] ?? [] }, frame: { frames[$0] }, window: window, maxNodes: cap, maxDepth: 60)
        }
    }

    /// Buzz's shape: a left pane whose long history is mostly scrolled off,
    /// then a right pane whose visible tail and composer come last.
    func buzzLike(history: Int) -> Tree {
        var t = Tree()
        t.kids[0] = [1, 2]                      // window: left pane, right pane
        t.frames[1] = AXRect(x: 0, y: 0, width: 500, height: 800)
        t.frames[2] = AXRect(x: 500, y: 0, width: 500, height: 800)
        var left: [Int] = []
        for i in 0..<history {                  // scrolled-off replies above the window, each with 3 children
            let id = 100 + i * 10
            left.append(id)
            t.frames[id] = AXRect(x: 0, y: -10_000 + Double(i) * 4, width: 500, height: 3)
            t.kids[id] = [id + 1, id + 2, id + 3]
        }
        left.append(5)                           // the left composer's Send, on screen
        t.frames[5] = AXRect(x: 450, y: 760, width: 32, height: 32)
        t.kids[1] = left
        t.kids[2] = [6]                          // right composer's Send, on screen
        t.frames[6] = AXRect(x: 950, y: 760, width: 32, height: 32)
        return t
    }

    func testOnScreenElementsSurviveAnExhaustedBudget() {
        let t = buzzLike(history: 2_000)        // 8,000 offscreen nodes, budget 1,000
        let w = t.walk(cap: 1_000)
        let ids = Set(w.visits.map(\.element))
        XCTAssertTrue(w.truncated)
        XCTAssertTrue(ids.contains(5), "left composer Send")
        XCTAssertTrue(ids.contains(6), "right pane Send: a plain depth-first walk never reaches it")
        XCTAssertLessThanOrEqual(w.visits.count, 1_000)
        // On-screen first: both Sends come before any scrolled-off reply.
        let order = w.visits.map(\.element)
        let firstReply = order.firstIndex { $0 >= 100 }!
        XCTAssertLessThan(order.firstIndex(of: 5)!, firstReply)
        XCTAssertLessThan(order.firstIndex(of: 6)!, firstReply)
    }

    func testDeferredSubtreesStillWalkedWithBudgetLeftAndParentsComeFirst() {
        let t = buzzLike(history: 5)
        let w = t.walk(cap: 4_000)
        XCTAssertFalse(w.truncated)
        XCTAssertEqual(w.visits.count, 1 + 2 + 5 * 4 + 2)
        for (i, v) in w.visits.enumerated() { if let p = v.parent { XCTAssertLessThan(p, i) } }
        // A set-aside reply keeps its real parent (the left pane) and depth.
        let reply = w.visits.first { $0.element == 100 }!
        XCTAssertEqual(w.visits[reply.parent!].element, 1)
        XCTAssertEqual(reply.depth, 2)
    }

    func testFramelessContainersAreNeverSetAside() {
        var t = Tree()
        t.kids[0] = [1]; t.kids[1] = [2]       // 1 has no frame; 2 is visible
        t.frames[2] = AXRect(x: 10, y: 10, width: 10, height: 10)
        let w = t.walk(cap: 5)                  // a frameless container is walked, not set aside
        XCTAssertEqual(w.visits.map(\.element), [0, 1, 2])
    }

    func testFirstOfSixtyFourVisibleChildSurvivesASmallBudget() {
        // Adversarial #48 round 2: 64 siblings, only the first on screen,
        // a 12-unit budget and another pane after them.
        var t = Tree()
        t.kids[0] = [1, 2]
        t.frames[1] = AXRect(x: 0, y: 0, width: 500, height: 800)
        t.frames[2] = AXRect(x: 500, y: 0, width: 500, height: 800)
        t.kids[1] = Array(100..<164)
        t.frames[100] = AXRect(x: 0, y: 10, width: 500, height: 30)
        for i in 101..<164 { t.frames[i] = AXRect(x: 0, y: -1_000 - Double(i), width: 500, height: 30) }
        t.kids[2] = [3]
        t.frames[3] = AXRect(x: 900, y: 700, width: 32, height: 32)
        let ids = Set(t.walk(cap: 12).visits.map(\.element))
        XCTAssertTrue(ids.contains(100), "the visible first child")
        XCTAssertTrue(ids.contains(3), "the other pane still gets its share")
    }

    func testFrameReadsAndVisitsShareOneBudget() {
        var t = Tree()
        t.kids[0] = [1, 2]
        t.frames[1] = AXRect(x: 0, y: 0, width: 500, height: 800)
        t.kids[1] = Array(10..<50_010)          // 50,000 offscreen messages
        for i in 10..<50_010 { t.frames[i] = AXRect(x: 0, y: -Double(i) * 40, width: 500, height: 30) }
        t.frames[2] = AXRect(x: 500, y: 0, width: 500, height: 800)
        t.kids[2] = [3]                          // the composer pane after the history pane
        t.frames[3] = AXRect(x: 900, y: 700, width: 32, height: 32)
        var probes = 0
        let w = TreeWalk.walk(root: 0, children: { t.kids[$0] ?? [] }, frame: { probes += 1; return t.frames[$0] },
                              window: AXRect(x: 0, y: 0, width: 1000, height: 800), maxNodes: 4_000, maxDepth: 60)
        XCTAssertLessThanOrEqual(probes + w.visits.count, 4_000)
        XCTAssertTrue(w.visits.contains { $0.element == 3 }, "composer reached")
    }

    // MARK: tie-break

    /// window(0) → channel pane(1) → [search 7, channel form(8) → [text 2, send 3]];
    ///              thread form(4) → [text 5, send 6]
    let parent: [Int?] = [nil, 0, 8, 8, 0, 4, 4, 1, 1]
    let forms = [false, false, false, false, true, false, false, false, true]
    func tie(_ focused: Int?, _ labels: [String] = ["Send message", "Send message"], forms: [Bool]? = nil) -> Int? {
        TreeWalk.breakTie(labels: labels, nodes: [3, 6], focused: focused, parent: parent, isForm: forms ?? self.forms)
    }

    func testIdenticalControlsResolveToTheFocusedComposer() {
        XCTAssertEqual(tie(5), 6)
        XCTAssertEqual(tie(2), 3)
    }

    func testNoTieBreakWithoutAFormHoldingFocusAndOneCandidate() {
        XCTAssertNil(tie(nil))
        XCTAssertNil(tie(5, ["Bat", "Hat"]))
        XCTAssertNil(tie(0), "focus on the window")
        XCTAssertNil(tie(7), "focus in search: shares only the pane, not a form")
        // Adversarial #48 round 2: the composer's form and text box are
        // missing from the snapshot (truncated); search is the pane's only
        // input. Still no evidence, still ambiguous.
        XCTAssertNil(tie(7, forms: [Bool](repeating: false, count: 9)))
        XCTAssertNil(tie(5, forms: [Bool](repeating: false, count: 9)), "no forms at all")
    }

}
