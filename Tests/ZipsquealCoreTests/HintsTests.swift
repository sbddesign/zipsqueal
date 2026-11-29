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
        XCTAssertEqual(n("number 7"), 7)
    }

    func testWhisperHomophones() {
        XCTAssertEqual(n("to"), 2)
        XCTAssertEqual(n("too"), 2)
        XCTAssertEqual(n("for"), 4)
        XCTAssertEqual(n("ate"), 8)
        XCTAssertEqual(n("won"), 1)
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
        XCTAssertEqual(CommandParser.parse("pick send"), .noMatch(text: "pick send"))
        XCTAssertEqual(CommandParser.parse("pick 0"), .noMatch(text: "pick 0"))
        XCTAssertEqual(CommandParser.parse("pick"), .noMatch(text: "pick"))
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
