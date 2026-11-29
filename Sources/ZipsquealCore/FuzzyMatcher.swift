import Foundation

/// Something on screen a spoken phrase can be matched against: an app name,
/// a window title, or an AX element label. `order` is its position in the
/// source list (tree order for AX elements) and breaks ties.
public struct Candidate<Payload>: Sendable where Payload: Sendable {
    public let label: String
    public let order: Int
    public let payload: Payload

    public init(label: String, order: Int, payload: Payload) {
        self.label = label
        self.order = order
        self.payload = payload
    }
}

public struct Match<Payload>: Sendable where Payload: Sendable {
    public let candidate: Candidate<Payload>
    public let score: Double
    /// Other candidates scoring within `FuzzyMatcher.ambiguityMargin` of the
    /// top one, best first. Same-label candidates count: two distinct
    /// "Remove" buttons are as ambiguous as "Bat" vs "Hat". Callers that
    /// act on the match must not act when this is non-empty.
    public let contenders: [Candidate<Payload>]

    public var runnerUp: Candidate<Payload>? { contenders.first }
    public var isAmbiguous: Bool { !contenders.isEmpty }
}

public enum FuzzyMatcher {
    public static let defaultThreshold = 0.6
    public static let ambiguityMargin = 0.05

    /// Score in 0...1 of how well `spoken` names `label`.
    public static func score(spoken: String, label: String) -> Double {
        let q = Normalize.words(spoken)
        let c = Normalize.words(label)
        guard !q.isEmpty, !c.isEmpty else { return 0 }
        let qs = q.joined(separator: " ")
        let cs = c.joined(separator: " ")
        if qs == cs { return 1 }

        // ASR often splits or joins words ("c mux" / "cmux", "note book").
        let qj = q.joined(), cj = c.joined()
        if qj == cj { return 0.97 }

        var best = 0.0
        // Names spoken letter by letter come back as words: "cmux" is heard
        // as "see mux" or "sea mux". Compare the letter form too, scored
        // below any real-word prefix or phrase match ("are you" must still
        // pick "Are you sure" over "RU").
        let letters = q.map { letterNames[$0] ?? $0 }
        if letters != q {
            let lj = letters.joined()
            if lj == cj { best = max(best, 0.8) }
            best = max(best, 0.8 * similarity(lj, cj))
        }
        if c.starts(with: q) { best = max(best, 0.9) }
        if containsRun(c, q) { best = max(best, 0.85) }

        best = max(best, similarity(qj, cj))

        // Spoken phrase against each same-length run of words in a long label:
        // "reply" vs "Reply to message".
        if c.count > q.count {
            for i in 0...(c.count - q.count) {
                let window = c[i..<(i + q.count)].joined()
                best = max(best, 0.85 * similarity(qj, window))
            }
        }
        return best
    }

    /// Best candidate scoring at least `threshold`. Ranking ties go to the
    /// label closest in length to what was said, then to the lowest `order`,
    /// but a tie (or near-tie) is also reported in `contenders`.
    public static func best<P>(
        _ spoken: String,
        in candidates: [Candidate<P>],
        threshold: Double = defaultThreshold
    ) -> Match<P>? {
        let ranked = rank(spoken, in: candidates).filter { $0.1 >= threshold }
        guard let top = ranked.first else { return nil }
        let contenders = ranked.dropFirst().prefix { top.1 - $0.1 <= ambiguityMargin }.map(\.0)
        return Match(candidate: top.0, score: top.1, contenders: contenders)
    }

    public static func rank<P>(_ spoken: String, in candidates: [Candidate<P>]) -> [(Candidate<P>, Double)] {
        candidates
            .map { ($0, score(spoken: spoken, label: $0.label)) }
            .sorted { a, b in
                if a.1 != b.1 { return a.1 > b.1 }
                let da = abs(a.0.label.count - spoken.count), db = abs(b.0.label.count - spoken.count)
                return da != db ? da < db : a.0.order < b.0.order
            }
    }

    /// Spoken English letter names, as ASR writes them.
    static let letterNames: [String: String] = [
        "a": "a", "ay": "a", "bee": "b", "be": "b", "see": "c", "sea": "c", "cee": "c",
        "dee": "d", "ee": "e", "ef": "f", "eff": "f", "gee": "g", "aitch": "h", "eye": "i",
        "jay": "j", "kay": "k", "el": "l", "em": "m", "en": "n", "oh": "o", "pee": "p",
        "pea": "p", "queue": "q", "cue": "q", "are": "r", "ar": "r", "es": "s", "ess": "s",
        "tee": "t", "tea": "t", "you": "u", "vee": "v", "ex": "x", "why": "y", "zee": "z", "zed": "z",
    ]

    static func containsRun(_ hay: [String], _ needle: [String]) -> Bool {
        guard needle.count <= hay.count else { return false }
        for i in 0...(hay.count - needle.count) where Array(hay[i..<(i + needle.count)]) == needle {
            return true
        }
        return false
    }

    /// 1 - normalized Levenshtein distance.
    static func similarity(_ a: String, _ b: String) -> Double {
        let a = Array(a), b = Array(b)
        let longest = max(a.count, b.count)
        guard longest > 0 else { return 1 }
        return 1 - Double(levenshtein(a, b)) / Double(longest)
    }

    static func levenshtein(_ a: [Character], _ b: [Character]) -> Int {
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var prev = Array(0...b.count)
        var cur = [Int](repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            cur[0] = i
            for j in 1...b.count {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + cost)
            }
            swap(&prev, &cur)
        }
        return prev[b.count]
    }
}
