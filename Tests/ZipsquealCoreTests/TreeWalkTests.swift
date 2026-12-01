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
            t.frames[id] = AXRect(x: 0, y: -10_000 + Double(i) * 10, width: 500, height: 8)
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
        XCTAssertEqual(w.visits.count, 1_000)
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
        let w = t.walk(cap: 2)                  // room for exactly root + 1: no reordering past a frameless node
        XCTAssertEqual(w.visits.map(\.element), [0, 1])
    }

    // MARK: tie-break

    /// window(0) → channel form(1) → [text 2, send 3]; thread form(4) → [text 5, send 6]
    let parent: [Int?] = [nil, 0, 1, 1, 0, 4, 4]

    func testIdenticalControlsResolveToTheFocusedComposer() {
        XCTAssertEqual(TreeWalk.breakTie(labels: ["Send message", "Send message"], nodes: [3, 6], focused: 5, parent: parent), 6)
        XCTAssertEqual(TreeWalk.breakTie(labels: ["Send message", "Send message"], nodes: [3, 6], focused: 2, parent: parent), 3)
    }

    func testNoTieBreakWithoutFocusOrForDifferentWordsOrEvenDistance() {
        XCTAssertNil(TreeWalk.breakTie(labels: ["Send message", "Send message"], nodes: [3, 6], focused: nil, parent: parent))
        XCTAssertNil(TreeWalk.breakTie(labels: ["Bat", "Hat"], nodes: [3, 6], focused: 5, parent: parent))
        // Focus on the window itself: both are equally close.
        XCTAssertNil(TreeWalk.breakTie(labels: ["Send message", "Send message"], nodes: [3, 6], focused: 0, parent: parent))
    }
}
