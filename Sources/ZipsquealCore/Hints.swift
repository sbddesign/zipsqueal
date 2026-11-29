import Foundation

/// A rectangle in AX coordinates: origin at the top left of the primary
/// display, y growing downward (what AXPosition / AXSize report).
public struct AXRect: Equatable, Sendable {
    public var x, y, width, height: Double
    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var maxX: Double { x + width }
    public var maxY: Double { y + height }
    public var isEmpty: Bool { width < 1 || height < 1 }

    public func intersection(_ o: AXRect) -> AXRect? {
        let nx = max(x, o.x), ny = max(y, o.y)
        let w = min(maxX, o.maxX) - nx, h = min(maxY, o.maxY) - ny
        return w >= 1 && h >= 1 ? AXRect(x: nx, y: ny, width: w, height: h) : nil
    }

    /// Cocoa screen coordinates put the origin at the bottom left of the
    /// primary display, y growing upward. Returns (x, y) of the rect's
    /// bottom-left corner in Cocoa terms.
    public func cocoaOrigin(primaryScreenHeight: Double) -> (x: Double, y: Double) {
        (x, primaryScreenHeight - maxY)
    }
}

/// Numbering for the hint overlay ("show numbers" / "pick N").
public enum HintLayout {
    public struct Item: Equatable, Sendable {
        /// Index into the caller's element list.
        public let index: Int
        /// Visible part of the element.
        public let frame: AXRect
        public let number: Int
    }

    /// Most hints shown at once; past this the overlay is unreadable and
    /// a number is as hard to say as the label.
    public static let maxHints = 300

    /// Numbers the visible elements 1...N in reading order: rows top to
    /// bottom, left to right within a row. Elements are clipped to
    /// `window`; ones outside it or smaller than 1 pt are dropped. An
    /// element whose visible frame is the same as an earlier one's (a
    /// wrapper and its button) shares that element's slot and is dropped,
    /// keeping the later, innermost one, which is the one to press.
    public static func number(frames: [AXRect?], window: AXRect, rowTolerance: Double = 8) -> [Item] {
        var visible: [(index: Int, frame: AXRect)] = []
        var slotForFrame: [String: Int] = [:]
        for (i, f) in frames.enumerated() {
            guard let f, !f.isEmpty, let clip = f.intersection(window) else { continue }
            let key = "\(Int(clip.x.rounded())),\(Int(clip.y.rounded())),\(Int(clip.width.rounded())),\(Int(clip.height.rounded()))"
            if let slot = slotForFrame[key] {
                visible[slot] = (i, clip) // same box: keep the inner (later in tree order)
            } else {
                slotForFrame[key] = visible.count
                visible.append((i, clip))
            }
        }
        // Reading order on the element's top edge, rows bucketed by tolerance.
        let sorted = visible.sorted { a, b in
            let ra = (a.frame.y / rowTolerance).rounded(.down), rb = (b.frame.y / rowTolerance).rounded(.down)
            if ra != rb { return ra < rb }
            if a.frame.x != b.frame.x { return a.frame.x < b.frame.x }
            return a.index < b.index
        }
        return sorted.prefix(maxHints).enumerated().map { Item(index: $1.index, frame: $1.frame, number: $0 + 1) }
    }
}

/// Spoken numbers as whisper writes them: "12", "twelve", "twenty-three",
/// "one hundred and five", and the homophones it produces for short
/// commands ("pick to" = 2, "pick for" = 4).
public enum NumberWords {
    static let units: [String: Int] = [
        "zero": 0, "oh": 0, "one": 1, "won": 1, "two": 2, "to": 2, "too": 2, "three": 3, "four": 4, "for": 4, "fore": 4,
        "five": 5, "six": 6, "seven": 7, "eight": 8, "ate": 8, "nine": 9, "ten": 10, "eleven": 11, "twelve": 12,
        "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16, "seventeen": 17, "eighteen": 18, "nineteen": 19,
    ]
    static let tens: [String: Int] = [
        "twenty": 20, "thirty": 30, "forty": 40, "fourty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90,
    ]

    /// Parses normalized words (from `Normalize.words`) as one number in
    /// 0...999. Returns nil if any word isn't part of a number.
    public static func parse(_ words: [String]) -> Int? {
        let w = words.filter { $0 != "and" && $0 != "number" }
        guard !w.isEmpty else { return nil }
        if w.count == 1, let n = Int(w[0]) { return n >= 0 ? n : nil }
        // "1 2" from a split transcript is not twelve; only words below.
        var total = 0, current = 0, sawAny = false, lastWasUnit = false
        for word in w {
            if let u = units[word] {
                if lastWasUnit { return nil } // "two three" is not a number
                current += u
                lastWasUnit = true
            } else if let t = tens[word] {
                if current % 100 != 0 { return nil } // "five twenty"
                current += t
                lastWasUnit = false
            } else if word == "hundred" {
                guard current > 0, current < 10 else { return nil }
                current *= 100
                lastWasUnit = false
            } else {
                return nil
            }
            sawAny = true
        }
        total += current
        return sawAny && total <= 999 ? total : nil
    }
}
