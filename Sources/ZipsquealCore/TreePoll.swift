import Foundation

/// Watches an accessibility tree fill in after the Chromium/Electron flag
/// is set. Electron builds the tree asynchronously, so a walk right after
/// the set can still see the 12-element window shell (owner run 1, #4).
public struct TreePoll: Sendable {
    public struct Sample: Equatable, Sendable {
        public let ms: Int
        public let count: Int
        public init(ms: Int, count: Int) {
            self.ms = ms
            self.count = count
        }
    }

    public enum Outcome: String, Sendable {
        /// Grew past the first count, then held steady for `stableSamples`.
        case grewAndSettled = "grew, then settled"
        /// Still changing when time ran out.
        case stillChanging = "still changing at timeout"
        /// Never grew past the first count.
        case neverGrew = "never grew"
    }

    public var intervalMs: Int
    public var timeoutMs: Int
    /// Consecutive unchanged samples, after growth, that count as settled.
    public var stableSamples: Int

    public init(intervalMs: Int = 250, timeoutMs: Int = 3000, stableSamples: Int = 3) {
        self.intervalMs = max(1, intervalMs)
        self.timeoutMs = max(0, timeoutMs)
        self.stableSamples = max(1, stableSamples)
    }

    /// Samples `count` at 0 ms and then every `intervalMs`. Stops early only
    /// once the tree has grown and settled. A tree that hasn't grown keeps
    /// being sampled until the timeout, because growth can start late.
    /// `sleep` is injected so tests run without waiting.
    public func run(count: () -> Int, sleep: (Int) -> Void) -> (samples: [Sample], outcome: Outcome) {
        var samples = [Sample(ms: 0, count: count())]
        let first = samples[0].count
        var unchanged = 0
        var t = 0
        while t + intervalMs <= timeoutMs {
            sleep(intervalMs)
            t += intervalMs
            let c = count()
            unchanged = c == samples.last!.count ? unchanged + 1 : 0
            samples.append(Sample(ms: t, count: c))
            if c > first, unchanged >= stableSamples { return (samples, .grewAndSettled) }
        }
        let grew = samples.contains { $0.count > first }
        return (samples, grew ? .stillChanging : .neverGrew)
    }

    /// "0 ms 13 · 250 ms 13 · 500 ms 412 …", repeated counts collapsed.
    public static func timeline(_ samples: [Sample]) -> String {
        var parts: [String] = []
        var lastCount: Int?
        for (i, s) in samples.enumerated() {
            let isLast = i == samples.count - 1
            if s.count != lastCount || isLast {
                parts.append("\(s.ms) ms \(s.count)")
                lastCount = s.count
            }
        }
        return parts.joined(separator: " · ")
    }
}

/// Below this many elements a Chromium/Electron window is treated as the
/// bare window shell (title bar, traffic lights), not its web content.
/// Owner run 1: fresh Signal and Obsidian were 12-13; real screens were
/// 267-817.
public let electronShellThreshold = 40
