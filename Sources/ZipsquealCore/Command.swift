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

/// Text whisper invents from silence or a few hundred ms of noise: subtitle
/// credits and ad copy from its training data. A second line of defence
/// behind the app's minimum-audio gate. Seen in owner run 1 (2026-11-29)
/// unless marked otherwise.
public enum Hallucination {
    /// Whole transcripts (normalized words) that are never real input.
    static let exact: Set<[String]> = [
        ["and", "the", "other", "side"],          // run 1
        ["you"], ["thank", "you"],                // common whisper output on silence
        ["thanks", "for", "watching"], ["thank", "you", "for", "watching"],
    ]

    /// Fragments that mark a transcript as invented wherever they appear.
    static let fragments: [String] = [
        "zeoranger",                // "Subs by www.zeoranger.co.uk", run 1
        "beadaholique",             // "Go to www.beadaholique.com to purchase beading supplies", run 1
        "subs by", "subtitles by", "captions by", "please subscribe", "like and subscribe",
    ]

    /// Commands never contain web addresses, so in command mode one is
    /// taken as invented. Dictation may legitimately contain one.
    static let webFragments: [String] = ["www.", ".co.uk", ".com"]

    public static func isLikely(_ transcript: String, inCommandMode: Bool = true) -> Bool {
        let lower = transcript.lowercased()
        if fragments.contains(where: lower.contains) { return true }
        if inCommandMode, webFragments.contains(where: lower.contains) { return true }
        return exact.contains(Normalize.words(transcript))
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
