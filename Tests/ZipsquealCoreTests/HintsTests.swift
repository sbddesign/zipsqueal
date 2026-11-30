import XCTest
@testable import ZipsquealCore

final class NumberWordsTests: XCTestCase {
    private func n(_ s: String) -> Int? { NumberWords.parse(Normalize.words(s)) }

    func testDigitsAndWords() {
        XCTAssertEqual(n("12"), 12)
        XCTAssertEqual(n("twelve"), 12)
        XCTAssertEqual(n("Twenty-three."), 23)
        XCTAssertEqual(n("forty"), 40)
        XCTAssertEqual(n("one hundred and five"), 105)
        XCTAssertEqual(n("two hundred twelve"), 212)
        XCTAssertNil(n("number 7"), "\"number\" is the parser's verb, not part of a number")
    }

    func testWhisperHomophones() {
        XCTAssertEqual(n("to"), 2)
        XCTAssertEqual(n("too"), 2)
        XCTAssertEqual(n("for"), 4)
        XCTAssertEqual(n("ate"), 8)
        XCTAssertEqual(n("won"), 1)
    }

    func testMalformedSpokenNumbersAreRejected() {
        // Review of dc97dfe: these selected real controls.
        XCTAssertNil(NumberWords.parseSpoken("twenty and thirteen"))
        XCTAssertNil(NumberWords.parseSpoken("-2"))
        XCTAssertNil(NumberWords.parseSpoken("+2"))
        XCTAssertNil(NumberWords.parseSpoken("2.5"))
        XCTAssertNil(NumberWords.parseSpoken("1,200"))
        XCTAssertNil(NumberWords.parseSpoken("2 3"))
        XCTAssertNil(NumberWords.parseSpoken("one hundred and"))
        XCTAssertNil(NumberWords.parseSpoken("and five"))
        XCTAssertNil(NumberWords.parseSpoken("1000"))
        XCTAssertNil(NumberWords.parseSpoken("#2"))
        XCTAssertEqual(CommandParser.parse("pick twenty and thirteen"), .noMatch(text: "pick twenty and thirteen"))
        XCTAssertEqual(CommandParser.parse("pick -2"), .noMatch(text: "pick -2"))
    }

    func testSupportedSpokenForms() {
        XCTAssertEqual(NumberWords.parseSpoken("twenty-three"), 23)
        XCTAssertEqual(NumberWords.parseSpoken("Twenty three."), 23)
        XCTAssertEqual(NumberWords.parseSpoken("one hundred and five"), 105)
        XCTAssertEqual(NumberWords.parseSpoken("12."), 12)
        XCTAssertEqual(NumberWords.parseSpoken("number 7"), 7)
        XCTAssertEqual(NumberWords.parseSpoken("to"), 2)
    }

    func testNotNumbers() {
        XCTAssertNil(n(""))
        XCTAssertNil(n("send"))
        XCTAssertNil(n("two three"))
        XCTAssertNil(n("twenty thirty"))
        XCTAssertNil(n("five twenty"))
        XCTAssertNil(n("hundred"))
        XCTAssertNil(n("1 2"))
        XCTAssertNil(n("one thousand"))
    }
}

final class HintParseTests: XCTestCase {
    func testCommands() {
        XCTAssertEqual(CommandParser.parse("Show numbers."), .showNumbers)
        XCTAssertEqual(CommandParser.parse("numbers"), .showNumbers)
        XCTAssertEqual(CommandParser.parse("Hide numbers"), .hideNumbers)
        XCTAssertEqual(CommandParser.parse("Pick 12."), .pick(12))
        XCTAssertEqual(CommandParser.parse("pick twelve"), .pick(12))
        XCTAssertEqual(CommandParser.parse("Pick twenty-three"), .pick(23))
        XCTAssertEqual(CommandParser.parse("pick to"), .pick(2))
        XCTAssertEqual(CommandParser.parse("number 7"), .pick(7))
    }

    func testPickWithoutAUsableNumberDoesNothing() {
        XCTAssertEqual(CommandParser.parse("pick 0"), .noMatch(text: "pick 0"))
        XCTAssertEqual(CommandParser.parse("pick"), .noMatch(text: "pick"))
        XCTAssertEqual(CommandParser.parse("pick 1000"), .noMatch(text: "pick 1000"))
        XCTAssertEqual(CommandParser.parse("pick +3"), .noMatch(text: "pick +3"))
        XCTAssertEqual(CommandParser.parse("pick issue 29"), .noMatch(text: "pick issue 29"), "digits mean a number, never a label")
    }

    func testPickWithALabelClicks() {
        // #29: the owner said "pick Infinite Video." for a sidebar channel.
        XCTAssertEqual(CommandParser.parse("pick Infinite Video."), .click(label: "infinite video"))
        XCTAssertEqual(CommandParser.parse("pick send"), .click(label: "send"))
        XCTAssertEqual(CommandParser.parse("Pick Wi-Fi"), .click(label: "wi fi"))
        // The other pick verb, "number", stays numbers-only.
        XCTAssertEqual(CommandParser.parse("number of tabs"), .noMatch(text: "number of tabs"))
    }
}

final class HintLayoutTests: XCTestCase {
    let window = AXRect(x: 0, y: 0, width: 1000, height: 800)
    func r(_ x: Double, _ y: Double, _ w: Double = 50, _ h: Double = 20) -> AXRect { AXRect(x: x, y: y, width: w, height: h) }

    func testReadingOrder() {
        // Tree order is not screen order: a sidebar listed after the toolbar.
        let frames: [AXRect?] = [r(500, 10), r(10, 10), r(10, 100), r(500, 100), r(10, 13)]
        let items = HintLayout.number(frames: frames, window: window)
        // Rows: y 10 and 13 share a row (tolerance 8); left to right.
        XCTAssertEqual(items.map(\.index), [1, 4, 0, 2, 3])
        XCTAssertEqual(items.map(\.number), [1, 2, 3, 4, 5])
    }

    func testDropsOffscreenEmptyAndMissingFrames() {
        let frames: [AXRect?] = [nil, r(10, 10, 0, 20), r(2000, 10), r(-200, 10), r(10, 10)]
        let items = HintLayout.number(frames: frames, window: window)
        XCTAssertEqual(items.map(\.index), [4])
    }

    func testClipsToWindow() {
        let items = HintLayout.number(frames: [r(980, 790, 100, 100)], window: window)
        XCTAssertEqual(items.first?.frame, AXRect(x: 980, y: 790, width: 20, height: 10))
    }

    func testSameBoxKeepsInnermost() {
        // A pressable group and its button with identical frames get one number.
        let items = HintLayout.number(frames: [r(10, 10), r(10, 10), r(100, 10)], window: window)
        XCTAssertEqual(items.map(\.index), [1, 2])
    }

    func testCap() {
        let frames: [AXRect?] = (0..<400).map { r(Double($0 % 20) * 50, Double($0 / 20) * 40) }
        XCTAssertEqual(HintLayout.number(frames: frames, window: AXRect(x: 0, y: 0, width: 2000, height: 2000)).count,
                       HintLayout.maxHints)
    }

    func testCocoaOrigin() {
        // AX top-left (100, 50) size 40x20 on a 900-tall primary screen:
        // Cocoa bottom-left y = 900 - 70.
        let o = AXRect(x: 100, y: 50, width: 40, height: 20).cocoaOrigin(primaryScreenHeight: 900)
        XCTAssertEqual(o.x, 100)
        XCTAssertEqual(o.y, 830)
    }
}

final class PickCheckTests: XCTestCase {
    let f = AXRect(x: 100, y: 200, width: 60, height: 24)

    func check(current: Bool = true, live pid: Int32? = 7, window: String? = "A", frame: AXRect?? = .none) -> PickCheck {
        pickCheck(stillCurrent: current, hintPID: 7, livePID: pid, hintWindow: "A", liveWindow: window,
                  hintFrame: f, liveFrame: frame ?? f)
    }

    func testAllGood() { XCTAssertEqual(check(), .ok) }

    func testSecondWindowOfSameAppIsRefused() {
        // Review case: numbers drawn on window A, window B of the same app
        // (same pid) brought forward, then "pick 2".
        XCTAssertEqual(check(window: "B"), .windowChanged)
        XCTAssertEqual(check(window: nil), .windowChanged)
    }

    func testOtherApp() { XCTAssertEqual(check(live: 9), .appChanged) }

    func testMovedOrGoneTarget() {
        XCTAssertEqual(check(frame: AXRect(x: 100, y: 260, width: 60, height: 24)), .targetMoved)
        XCTAssertEqual(check(frame: .some(nil)), .targetMoved)
        XCTAssertEqual(check(frame: AXRect(x: 101, y: 201, width: 60, height: 24)), .ok, "sub-tolerance jitter")
    }

    func testDismissedWinsOverEverything() {
        XCTAssertEqual(check(current: false, live: 9, window: "B"), .dismissed)
    }

    func testEscDuringPendingTranscriptionDismisses() {
        // The work queue is busy transcribing "pick 2" for a set drawn at
        // generation g. Esc arrives on another thread meanwhile. When the
        // pick finally runs, it must see the set as dismissed.
        let gen = HintGeneration()
        let g = gen.next()
        let work = DispatchQueue(label: "test.work")
        let transcribing = DispatchSemaphore(value: 0)
        let done = expectation(description: "pick ran")
        var outcome: PickCheck?
        work.async {
            transcribing.wait() // "transcription" in progress
            outcome = pickCheck(stillCurrent: gen.isCurrent(g), hintPID: 7, livePID: 7,
                                hintWindow: "A", liveWindow: "A", hintFrame: self.f, liveFrame: self.f)
            done.fulfill()
        }
        DispatchQueue.global().async {
            gen.invalidate() // the Esc handler, not queued behind work
            transcribing.signal()
        }
        wait(for: [done], timeout: 2)
        XCTAssertEqual(outcome, .dismissed)
    }

    func testNewSetSupersedesOld() {
        let gen = HintGeneration()
        let a = gen.next(), b = gen.next()
        XCTAssertFalse(gen.isCurrent(a))
        XCTAssertTrue(gen.isCurrent(b))
    }
}
