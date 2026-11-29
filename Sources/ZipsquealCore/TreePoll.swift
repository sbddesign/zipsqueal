import Foundation

/// Below this many elements a Chromium/Electron window is treated as the
/// bare window shell (title bar, traffic lights), not its web content.
/// Owner run 1: fresh Signal and Obsidian were 12-13; real screens were
/// 267-817.
public let electronShellThreshold = 40

/// Watches an accessibility tree fill in after the Chromium/Electron flag
/// is set. Electron builds the tree asynchronously, so a walk right after
/// the set can still see the 12-element window shell (owner run 1, #4).
public struct TreePoll: Sendable {
    public struct Sample: Equatable, Sendable {
        /// Milliseconds from the start of polling to when this sample's
        /// walk *finished*, on a monotonic clock. Walks take time (a big
        /// window is ~200 ms), so this is what the timeline must show.
        public let ms: Int
        public let count: Int
        public init(ms: Int, count: Int) {
            self.ms = ms
            self.count = count
        }
    }

    public enum Outcome: String, Sendable {
        /// Reached `shellThreshold` and then held steady for `stableSamples`.
        case filledAndSettled = "filled, then settled"
        /// Reached `shellThreshold` but was still changing at the timeout.
        case filledStillChanging = "filled, still changing at timeout"
        /// Never reached `shellThreshold`: still the bare window shell.
        case stillShell = "still a bare shell at timeout"
    }

    public struct Result<Payload> {
        public let baseline: Int
        public let samples: [Sample]
        public let outcome: Outcome
        /// The last sample's payload (the walked snapshot), so callers
        /// report the tree the timeline ended on instead of walking again.
        public let last: Payload
    }

    public var intervalMs: Int
    public var timeoutMs: Int
    /// Consecutive unchanged samples, once filled, that count as settled.
    public var stableSamples: Int
    public var shellThreshold: Int

    public init(intervalMs: Int = 250, timeoutMs: Int = 3000, stableSamples: Int = 3,
                shellThreshold: Int = electronShellThreshold) {
        self.intervalMs = max(1, intervalMs)
        self.timeoutMs = max(0, timeoutMs)
        self.stableSamples = max(1, stableSamples)
        self.shellThreshold = max(0, shellThreshold)
    }

    /// Samples right away and then on a fixed schedule (every `intervalMs`
    /// from the start, not `intervalMs` after each walk), until `timeoutMs`.
    ///
    /// Stops early only when the tree is past the shell threshold and has
    /// held steady, so a shell that grows by one element (12 → 13) keeps
    /// being watched for late web content. `baseline` is the pre-flag count;
    /// it is reported, but whether the tree filled is judged against the
    /// threshold, because an already-filled tree (12 before, 607 at the
    /// first sample) is a success, not "never grew".
    ///
    /// - Parameters:
    ///   - sample: walks the tree; returns its element count and a payload.
    ///   - nowMs: a monotonic clock in milliseconds.
    ///   - sleepMs: sleeps (tests pass a fake that advances `nowMs`).
    public func run<Payload>(
        baseline: Int,
        sample: () -> (count: Int, payload: Payload),
        nowMs: () -> Int,
        sleepMs: (Int) -> Void
    ) -> Result<Payload> {
        let start = nowMs()
        var latest = sample()
        var samples = [Sample(ms: nowMs() - start, count: latest.count)]
        var unchanged = 0
        while true {
            let last = samples[samples.count - 1]
            if last.count >= shellThreshold, unchanged >= stableSamples {
                return Result(baseline: baseline, samples: samples, outcome: .filledAndSettled, last: latest.payload)
            }
            // Next tick on the fixed schedule that is still in the future.
            // A walk that overran one or more ticks skips them rather than
            // firing back-to-back samples.
            let elapsed = nowMs() - start
            let due = (elapsed / intervalMs + 1) * intervalMs
            if due > timeoutMs { break }
            sleepMs(due - elapsed)
            latest = sample()
            let c = latest.count
            unchanged = c == last.count ? unchanged + 1 : 0
            samples.append(Sample(ms: nowMs() - start, count: c))
        }
        let filled = samples[samples.count - 1].count >= shellThreshold
        return Result(baseline: baseline, samples: samples,
                      outcome: filled ? .filledStillChanging : .stillShell, last: latest.payload)
    }

    /// "before 12 → 0 ms 13 · 512 ms 412 …", repeated counts collapsed,
    /// last sample always shown.
    public static func timeline(baseline: Int, _ samples: [Sample]) -> String {
        var parts: [String] = []
        var lastCount: Int?
        for (i, s) in samples.enumerated() where s.count != lastCount || i == samples.count - 1 {
            parts.append("\(s.ms) ms \(s.count)")
            lastCount = s.count
        }
        return "before \(baseline) → " + parts.joined(separator: " · ")
    }
}

/// Milliseconds on the monotonic clock, for `TreePoll.run`.
public func monotonicMs() -> Int { Int(DispatchTime.now().uptimeNanoseconds / 1_000_000) }
