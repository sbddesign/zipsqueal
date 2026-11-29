import Foundation

/// A parsed voice command. Targets are the raw spoken words; matching them
/// against what is on screen happens later, in `FuzzyMatcher`.
public enum Command: Equatable, Sendable {
    case switchTo(app: String)
    case window(title: String)
    case click(label: String)
    case nextField
    case previousField
    /// `type <text>`: text keeps the speaker's casing and punctuation.
    case type(text: String)
    /// Anything that is not a command, typed into the focused field.
    case dictation(text: String)
    /// Silence, whisper's non-speech markers, or nothing usable.
    case empty
}

public enum CommandParser {
    /// Verbs are matched on normalized words, longest first.
    private static let verbs: [(words: [String], make: (String) -> Command)] = [
        (["switch", "to"], { .switchTo(app: $0) }),
        (["go", "to"], { .switchTo(app: $0) }),
        (["focus"], { .switchTo(app: $0) }),
        (["window"], { .window(title: $0) }),
        (["click"], { .click(label: $0) }),
        (["press"], { .click(label: $0) }),
    ]

    private static let fixed: [[String]: Command] = [
        ["next", "field"]: .nextField,
        ["previous", "field"]: .previousField,
        ["prev", "field"]: .previousField,
        ["last", "field"]: .previousField,
    ]

    /// Parse a transcript. `dictationFallback` controls what happens to speech
    /// that matches no verb: dictate it, or drop it.
    public static func parse(_ transcript: String, dictationFallback: Bool = true) -> Command {
        let cleaned = Normalize.stripNonSpeech(transcript)
        let words = Normalize.words(cleaned)
        if words.isEmpty { return .empty }

        if let cmd = fixed[words] { return cmd }

        // `type <text>`: keep the original text after the verb.
        if words.first == "type" {
            let text = Normalize.dropLeadingWords(1, from: cleaned)
            return text.isEmpty ? .empty : .type(text: text)
        }

        for verb in verbs where words.starts(with: verb.words) {
            let rest = words.dropFirst(verb.words.count).joined(separator: " ")
            if rest.isEmpty { return .empty }
            return verb.make(rest)
        }

        return dictationFallback ? .dictation(text: cleaned) : .empty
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

    /// Text after the first `n` whitespace-separated words, with leading
    /// punctuation and spaces trimmed ("Type, hello there." -> "hello there.").
    public static func dropLeadingWords(_ n: Int, from s: String) -> String {
        let parts = s.split(separator: " ", maxSplits: n, omittingEmptySubsequences: true)
        guard parts.count > n else { return "" }
        return String(parts[n].drop(while: { " ,:;-".contains($0) }))
    }
}
