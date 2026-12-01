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

    /// window(0) → channel pane(1) → [search 7, channel form(8) → [text 2, send 3]];
    ///              thread form(4) → [text 5, send 6]
    let parent: [Int?] = [nil, 0, 8, 8, 0, 4, 4, 1, 1]
    let inputs = [false, false, true, false, false, true, false, true, false]
    func tie(_ focused: Int?, _ labels: [String] = ["Send message", "Send message"]) -> Int? {
        TreeWalk.breakTie(labels: labels, nodes: [3, 6], focused: focused, parent: parent, isTextInput: inputs)
    }

    func testIdenticalControlsResolveToTheFocusedComposer() {
        XCTAssertEqual(tie(5), 6)
        XCTAssertEqual(tie(2), 3)
    }

    func testNoTieBreakOutsideAComposer() {
        XCTAssertNil(tie(nil))
        XCTAssertNil(tie(5, ["Bat", "Hat"]))
        XCTAssertNil(tie(0), "focus on the window")
        // Focus in the channel's search box: it shares the channel pane with
        // the channel Send, but that pane holds two text boxes.
        XCTAssertNil(tie(7))
    }

    // MARK: probe budget on wide lists

    func testWideHistoryIsSearchedNotScanned() {
        var t = Tree()
        let n = 50_000
        t.kids[0] = [1, 2]                      // history list, then composer
        t.frames[1] = AXRect(x: 0, y: 0, width: 1000, height: 700)
        var hist: [Int] = []
        for i in 0..<n {                         // only the last 20 are on screen
            let id = 10 + i
            hist.append(id)
            t.frames[id] = AXRect(x: 0, y: 700 - Double(n - i) * 35, width: 1000, height: 30)
        }
        t.kids[1] = hist
        t.frames[2] = AXRect(x: 0, y: 720, width: 1000, height: 60)
        t.kids[2] = [3]
        t.frames[3] = AXRect(x: 950, y: 740, width: 32, height: 32)
        var probes = 0
        let w = TreeWalk.walk(root: 0, children: { t.kids[$0] ?? [] }, frame: { probes += 1; return t.frames[$0] },
                              window: AXRect(x: 0, y: 0, width: 1000, height: 800), maxNodes: 4_000, maxDepth: 60)
        let ids = Set(w.visits.map(\.element))
        XCTAssertTrue(ids.contains(3), "composer Send reached")
        XCTAssertTrue(ids.contains(10 + n - 1), "newest reply reached")
        XCTAssertLessThan(probes, 100, "binary search, not 50,000 frame reads")
    }

    func testFrameReadsNeverExceedTheNodeBudget() {
        var t = Tree()                           // unordered wide list: no search, so a bounded scan
        t.kids[0] = Array(1...20_000)
        for i in 1...20_000 { t.frames[i] = AXRect(x: 0, y: i % 2 == 0 ? -500 : 100, width: 10, height: 10) }
        var probes = 0
        _ = TreeWalk.walk(root: 0, children: { t.kids[$0] ?? [] }, frame: { probes += 1; return t.frames[$0] },
                          window: AXRect(x: 0, y: 0, width: 1000, height: 800), maxNodes: 4_000, maxDepth: 60)
        XCTAssertLessThanOrEqual(probes, 4_000)
    }
}
