import Foundation

/// A parsed voice command. Targets are the raw spoken words; matching them
/// against what is on screen happens later, in `FuzzyMatcher`.
public enum Command: Equatable, Sendable {
    case switchTo(app: String)
    case window(title: String)
    case click(label: String)
    case nextField
    case previousField
    /// Sends the Esc key ("escape", "cancel").
    case escape
    /// Blurs the focused field through AX ("unfocus", "defocus").
    case unfocus
    /// `type <text>`: text keeps the speaker's casing and punctuation.
    case type(text: String)
    /// Speech while the dictation key was held: typed as is.
    case dictation(text: String)
    /// "show numbers": draw the numbered hint overlay on the front window.
    case showNumbers
    /// "hide numbers".
    case hideNumbers
    /// "pick 12": press (or focus) the element with that hint number.
    case pick(Int)
    /// Speech that is not a command. Nothing happens; the readout says so.
    case noMatch(text: String)
    /// Silence, whisper's non-speech markers or known hallucinations.
    case empty
}

/// Commands first: in command mode a transcript is a command or nothing.
/// Text is only ever typed by `type …` or while the dictation key is held.
public enum CommandParser {
    /// Verbs are matched on normalized words, longest first.
    private static let verbs: [(words: [String], make: (String) -> Command)] = [
        (["switch", "to"], { .switchTo(app: $0) }),
        (["go", "to"], { .switchTo(app: $0) }),
        (["open"], { .switchTo(app: $0) }),
        (["focus"], { .switchTo(app: $0) }),
        (["window"], { .window(title: $0) }),
        (["click", "on"], { .click(label: $0) }),
        (["click"], { .click(label: $0) }),
        (["press"], { .click(label: $0) }),
    ]

    private static let fixed: [[String]: Command] = [
        ["next", "field"]: .nextField,
        ["previous", "field"]: .previousField,
        ["prev", "field"]: .previousField,
        ["last", "field"]: .previousField,
        ["escape"]: .escape,
        ["press", "escape"]: .escape,
        ["cancel"]: .escape,
        ["unfocus"]: .unfocus,
        ["defocus"]: .unfocus,
        ["blur"]: .unfocus,
        ["show", "numbers"]: .showNumbers,
        ["numbers"]: .showNumbers,
        ["show", "hints"]: .showNumbers,
        ["hints"]: .showNumbers,
        ["hide", "numbers"]: .hideNumbers,
        ["hide", "hints"]: .hideNumbers,
        ["close", "numbers"]: .hideNumbers,
        ["no", "numbers"]: .hideNumbers,
    ]

    /// A lone app name has to match this well to count as "switch to".
    /// Stricter than the matcher's default because nothing else marks it as
    /// a command.
    public static let bareAppThreshold = 0.8

    /// Parse a command-mode transcript. `appNames` are the running apps: a
    /// transcript that is just one of them ("Signal.") means switch to it.
    public static func parse(_ transcript: String, appNames: [String] = []) -> Command {
        let cleaned = Normalize.stripNonSpeech(transcript)
        if Hallucination.isLikely(cleaned) { return .empty }
        let words = Normalize.words(cleaned)
        if words.isEmpty { return .empty }

        if let cmd = fixed[words] { return cmd }

        // `type <text>`: keep the original text after the verb.
        if words.first == "type" {
            let text = Normalize.dropLeadingVerb(from: cleaned)
            return text.isEmpty ? .empty : .type(text: text)
        }

        // "pick 12" / "pick twelve" / "number 7".
        if let first = words.first, ["pick", "number"].contains(first) {
            // Validate the raw text, not the normalized words: normalizing
            // turns "-2" into "2" and "2.5" into "2 5".
            // Only spaces, commas or colons may follow the verb: a "-" there
            // is a sign.
            let rest = cleaned.replacingOccurrences(of: #"^\s*(?i:pick|number)[\s,:]*"#, with: "", options: .regularExpression)
            guard let n = NumberWords.parseSpoken(rest), n > 0 else {
                return .noMatch(text: cleaned)
            }
            return .pick(n)
        }

        for verb in verbs where words.starts(with: verb.words) {
            let rest = words.dropFirst(verb.words.count).joined(separator: " ")
            if rest.isEmpty { return .empty }
            return verb.make(rest)
        }

        let spoken = words.joined(separator: " ")
        let apps = appNames.enumerated().map { Candidate(label: $1, order: $0, payload: $0) }
        if let m = FuzzyMatcher.best(spoken, in: apps, threshold: bareAppThreshold), !m.isAmbiguous {
            return .switchTo(app: spoken)
        }
        return .noMatch(text: cleaned)
    }

    /// Parse a transcript recorded with the dictation key held.
    public static func dictation(_ transcript: String) -> Command {
        let cleaned = Normalize.stripNonSpeech(transcript)
        if Hallucination.isLikely(cleaned, inCommandMode: false) || Normalize.words(cleaned).isEmpty { return .empty }
        return .dictation(text: cleaned)
    }
}

/// Text whisper invents from silence or a few hundred ms of noise:
/// subtitle credits and ad copy from its training data. This is the second
/// line of defence. The first is audio evidence: `AudioGate` drops
/// recordings that are too short or too quiet to hold speech. Strings are
/// from owner run 1 (2026-11-29) unless marked otherwise.
///
/// Kept narrow on purpose: a filter that matches ordinary words or web
/// addresses would eat real commands ("click example.com") and real
/// dictation ("thank you").
public enum Hallucination {
    /// Distinctive names from observed artifacts, filtered in both modes.
    static let fragments: [String] = [
        "zeoranger",                // "Subs by www.zeoranger.co.uk"
        "beadaholique",             // "Go to www.beadaholique.com to purchase beading supplies"
    ]

    /// A whole subtitle-credit line: "Subs by www.zeoranger.co.uk",
    /// "Subtitles by the Amara.org community". The credit must open the
    /// utterance and name a site or Amara, so ordinary speech that merely
    /// contains "captions by" ("please enable captions by default") is kept.
    static let creditLine = #"^\s*(subs|subtitles|captions|subtitled|captioned)\s+by\s+(\S*\.\S+|the\s+amara)"#

    /// Whole transcripts that are never a command. Command mode only:
    /// there they would be no-match anyway, so this just keeps the readout
    /// quiet. With the dictation key held, "thank you" is real speech.
    static let commandModeExact: Set<[String]> = [
        ["and", "the", "other", "side"],            // run 1, 5 times
        ["you"], ["thank", "you"], ["thanks", "for", "watching"], ["thank", "you", "for", "watching"], // general
    ]

    public static func isLikely(_ transcript: String, inCommandMode: Bool = true) -> Bool {
        let lower = transcript.lowercased()
        if fragments.contains(where: lower.contains) { return true }
        if lower.range(of: creditLine, options: .regularExpression) != nil { return true }
        return inCommandMode && commandModeExact.contains(Normalize.words(transcript))
    }
}

/// Audio evidence that a recording holds speech, checked before whisper's
/// text is trusted: whisper pads short clips with silence and then tends
/// to invent text (run 1: every invented phrase came from audio under
/// 300 ms, four from 0 ms).
public enum AudioGate {
    public static let minSeconds = 0.3
    /// RMS of the loudest 100 ms window. Room noise on a laptop mic sits
    /// well below this; quiet speech sits above. A first guess, to tune
    /// from the owner's logs (the app logs the measured value).
    public static let minPeakRMS: Float = 0.004

    public enum Verdict: Equatable, Sendable {
        case speech
        case tooShort
        case tooQuiet
    }

    public static func check(_ samples: [Float], sampleRate: Double) -> Verdict {
        if Double(samples.count) / sampleRate < minSeconds { return .tooShort }
        return peakRMS(samples, sampleRate: sampleRate) < minPeakRMS ? .tooQuiet : .speech
    }

    /// RMS of the loudest 100 ms window (hop 50 ms).
    public static func peakRMS(_ samples: [Float], sampleRate: Double) -> Float {
        let win = max(1, Int(sampleRate * 0.1)), hop = max(1, win / 2)
        guard !samples.isEmpty else { return 0 }
        var best: Float = 0
        var start = 0
        repeat {
            let end = min(samples.count, start + win)
            var sum: Float = 0
            for i in start..<end { sum += samples[i] * samples[i] }
            best = max(best, (sum / Float(end - start)).squareRoot())
            start += hop
        } while start + win <= samples.count
        return best
    }
}

public enum Normalize {
    /// whisper emits markers like `[BLANK_AUDIO]`, `(silence)` or `[Music]`.
    public static func stripNonSpeech(_ s: String) -> String {
        var out = s
        for pattern in [#"\[[^\]]*\]"#, #"\([^)]*\)"#, #"\*[^*]*\*"#] {
            out = out.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
        }
        return out.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Lowercased words with punctuation removed: "Switch to Brave." -> ["switch","to","brave"].
    public static func words(_ s: String) -> [String] {
        let folded = s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        var buf = ""
        for scalar in folded.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) {
                buf.unicodeScalars.append(scalar)
            } else if scalar == "'" || scalar == "\u{2019}" {
                continue // "don't" -> "dont"
            } else {
                buf.append(" ")
            }
        }
        return buf.split(separator: " ").map(String.init)
    }

    /// Text after the first word and any punctuation glued to it:
    /// "Type, hello there." / "type,hello" / "Type: ls" -> the rest, as spoken.
    public static func dropLeadingVerb(from s: String) -> String {
        guard let r = s.range(of: #"^\s*[A-Za-z]+[\s,.:;!?-]*"#, options: .regularExpression) else { return "" }
        return String(s[r.upperBound...]).trimmingCharacters(in: .whitespaces)
    }
}
