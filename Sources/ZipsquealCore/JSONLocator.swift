import Foundation

/// Maps JSON paths ("commands[1].keys") to line:column in the source text,
/// so `zipsqueal config check` can point at the exact spot an agent or a
/// person has to fix. A small scanner over the text: it only records where
/// values start and assumes the text already parsed as JSON.
public struct JSONLocator {
    public struct Position: Equatable, Sendable, CustomStringConvertible {
        public let line: Int
        public let column: Int
        public var description: String { "\(line):\(column)" }
    }

    private var positions: [String: Int] = [:]
    private let lineStarts: [Int]

    public init(_ text: String) {
        let chars = Array(text.utf8)
        var starts = [0]
        for (i, c) in chars.enumerated() where c == UInt8(ascii: "\n") { starts.append(i + 1) }
        lineStarts = starts
        var scanner = Scanner(chars: chars)
        scanner.value(path: "")
        positions = scanner.positions
    }

    /// Position of the value at `path`, or of its nearest existing parent.
    public func position(of path: String) -> Position? {
        var p = path
        while true {
            if let off = positions[p] { return position(ofOffset: off) }
            guard !p.isEmpty else { return nil }
            if let i = p.lastIndex(where: { $0 == "." || $0 == "[" }) {
                p = String(p[..<i])
            } else {
                p = ""
            }
        }
    }

    /// Line:column of a UTF-8 byte offset (1-based).
    public func position(ofOffset off: Int) -> Position {
        var lo = 0, hi = lineStarts.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if lineStarts[mid] <= off { lo = mid } else { hi = mid - 1 }
        }
        return Position(line: lo + 1, column: off - lineStarts[lo] + 1)
    }

    private struct Scanner {
        let chars: [UInt8]
        var i = 0
        var positions: [String: Int] = [:]

        init(chars: [UInt8]) { self.chars = chars }

        mutating func skipWS() {
            while i < chars.count, [0x20, 0x09, 0x0A, 0x0D].contains(chars[i]) { i += 1 }
        }

        mutating func value(path: String) {
            skipWS()
            guard i < chars.count else { return }
            positions[path] = i
            switch chars[i] {
            case UInt8(ascii: "{"):
                i += 1
                while true {
                    skipWS()
                    guard i < chars.count else { return }
                    if chars[i] == UInt8(ascii: "}") { i += 1; return }
                    if chars[i] == UInt8(ascii: ",") { i += 1; continue }
                    guard chars[i] == UInt8(ascii: "\"") else { i += 1; continue }
                    let key = string()
                    skipWS()
                    if i < chars.count, chars[i] == UInt8(ascii: ":") { i += 1 }
                    value(path: path.isEmpty ? key : "\(path).\(key)")
                }
            case UInt8(ascii: "["):
                i += 1
                var n = 0
                while true {
                    skipWS()
                    guard i < chars.count else { return }
                    if chars[i] == UInt8(ascii: "]") { i += 1; return }
                    if chars[i] == UInt8(ascii: ",") { i += 1; continue }
                    value(path: "\(path)[\(n)]")
                    n += 1
                }
            case UInt8(ascii: "\""):
                _ = string()
            default:
                while i < chars.count, ![UInt8(ascii: ","), UInt8(ascii: "}"), UInt8(ascii: "]"),
                                        0x20, 0x09, 0x0A, 0x0D].contains(chars[i]) { i += 1 }
            }
        }

        /// Reads a JSON string starting at the opening quote.
        mutating func string() -> String {
            i += 1
            var bytes: [UInt8] = []
            while i < chars.count, chars[i] != UInt8(ascii: "\"") {
                if chars[i] == UInt8(ascii: "\\"), i + 1 < chars.count {
                    bytes.append(chars[i + 1])
                    i += 2
                    continue
                }
                bytes.append(chars[i])
                i += 1
            }
            i += 1
            return String(decoding: bytes, as: UTF8.self)
        }
    }
}
