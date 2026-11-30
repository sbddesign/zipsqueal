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
    /// "about zipsqueal": open the About panel (#19: the only way in when
    /// the menu bar item is hidden, e.g. behind the notch).
    case about
    /// "show history": open the History window (#23).
    case showHistory
    /// "zipsqueal settings": opens zipsqueal's Settings window.
    case showSettings
    /// "copy last": put the most recent transcript on the clipboard.
    case copyLast
    /// "select <label>": focus (and where possible select) an element without pressing it.
    case select(label: String)
    /// "next" / "previous [n]": Tab / Shift-Tab, or the arrow keys inside a list.
    case moveFocus(forward: Bool, count: Int)
    /// "activate": AXPress the focused element.
    case activate
    /// "pick 12": press (or focus) the element with that hint number.
    case pick(Int)
    /// A user macro from the config file, by index into `Config.commands`.
    case macro(Int)
    /// Speech that is not a command. Nothing happens; the readout says so.
    case noMatch(text: String)
    /// Silence, whisper's non-speech markers or known hallucinations.
    case empty
}

/// Commands first: in command mode a transcript is a command or nothing.
/// Text is only ever typed by `type …` or while the dictation key is held.
/// The vocabulary comes from a `Config` (the user's file merged with the
/// built-in defaults).
public struct CommandGrammar: Sendable {
    public let config: Config
    /// Normalized words of whisper's initial prompt. A transcript that is
    /// just a run of these is the prompt echoed back from near-silence.
    public var promptWords: [String]

    public init(config: Config = .defaults, prompt: String? = nil) {
        self.config = config
        promptWords = prompt.map(Normalize.words) ?? []
    }

    /// A lone app name has to match this well to count as "switch to".
    /// Stricter than the matcher's default because nothing else marks it as
    /// a command.
    public static let bareAppThreshold = 0.8

    /// Shortest prompt echo treated as noise. Two-word commands ("next
    /// field") also appear in the prompt and must still work.
    public static let minEchoWords = 3

    /// Parse a command-mode transcript. `appNames` are the running apps;
    /// `frontApp` scopes macros that list `apps`.
    public func parse(_ transcript: String, appNames: [String] = [], frontApp: String? = nil) -> Command {
        let cleaned = Normalize.stripNonSpeech(transcript)
        if Hallucination.isLikely(cleaned) { return .empty }
        let words = Normalize.words(cleaned)
        if words.isEmpty { return .empty }
        if isPromptEcho(words) { return .empty }

        // 1. Exact phrases win over everything that matches by prefix, so a
        //    verb "focus" can't eat "unfocus", nor "number" eat "numbers".
        for ph in Config.Phrase.allCases where config.phrases[ph]?.contains(words) == true {
            return ph.command
        }
        // 2. User macros, exact.
        for (i, m) in config.commands.enumerated() where m.say.contains(words) {
            if let scope = m.apps {
                guard let front = frontApp, scope.contains(where: { $0.caseInsensitiveCompare(front) == .orderedSame }) else { continue }
            }
            return .macro(i)
        }
        // 3. "next 3" / "previous two" / "tab 4": a move phrase plus a count.
        if let move = moveWithCount(words, cleaned) { return move }
        // 4. Verbs, longest first.
        let verbs = Config.Verb.allCases
            .flatMap { v in (config.verbs[v] ?? []).map { (verb: v, words: $0) } }
            .sorted { $0.words.count > $1.words.count }
        for v in verbs where words.starts(with: v.words) {
            switch v.verb {
            case .type:
                // Keep the original text after the verb.
                var text = Self.dropLeadingWords(v.words.count, from: cleaned)
                // "type the word next": the optional escape for typing a lone
                // command word (#31). Only when a word follows.
                let rest = Normalize.words(text)
                if rest.count > 2, rest.starts(with: ["the", "word"]) { text = Self.dropLeadingWords(2, from: text) }
                return text.isEmpty ? .empty : .type(text: text)
            case .pick:
                // Validate the raw text, not the normalized words: normalizing
                // turns "-2" into "2" and "2.5" into "2 5". Only spaces,
                // commas or colons may follow the verb: a "-" there is a sign.
                let rest = Self.dropLeadingWords(v.words.count, from: cleaned, allowedSeparators: " ,:")
                if let n = NumberWords.parseSpoken(rest), n > 0 { return .pick(n) }
                // "pick Infinite Video" (#29): a label, not a number, works
                // like "click". Anything number-like that didn't parse
                // ("pick 0", "pick -2", "pick twenty and thirteen") stays a
                // no-match rather than pressing a button named "0". Only
                // the verb "pick": "number of tabs" is not a click.
                let label = Array(words.dropFirst(v.words.count))
                guard v.words == ["pick"], let first = label.first,
                      !Self.looksNumeric(rest, firstWord: first) else { return .noMatch(text: cleaned) }
                return .click(label: label.joined(separator: " "))
            case .switch:
                let rest = Array(words.dropFirst(v.words.count))
                if rest.isEmpty { return .empty }
                return .switchTo(app: alias(rest) ?? rest.joined(separator: " "))
            case .window:
                let rest = words.dropFirst(v.words.count).joined(separator: " ")
                return rest.isEmpty ? .empty : .window(title: rest)
            case .click:
                let rest = words.dropFirst(v.words.count).joined(separator: " ")
                return rest.isEmpty ? .empty : .click(label: rest)
            case .select:
                let rest = words.dropFirst(v.words.count).joined(separator: " ")
                if rest.isEmpty { continue } // a lone "select" may be an app name
                return .select(label: rest)
            }
        }
        // 4. A lone app name or alias.
        if config.bareAppNames {
            if let name = alias(words), appNames.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
                return .switchTo(app: name)
            }
            let spoken = words.joined(separator: " ")
            let apps = appNames.enumerated().map { Candidate(label: $1, order: $0, payload: $0) }
            if let m = FuzzyMatcher.best(spoken, in: apps, threshold: Self.bareAppThreshold), !m.isAmbiguous {
                return .switchTo(app: spoken)
            }
        }
        return .noMatch(text: cleaned)
    }

    /// Text after "pick" that was meant as a number: any digit, a leading
    /// sign, or a first word that is a number word ("twenty and thirteen").
    static func looksNumeric(_ rest: String, firstWord: String) -> Bool {
        rest.contains(where: \.isNumber) || rest.hasPrefix("-") || rest.hasPrefix("+")
            || NumberWords.parseSpoken(firstWord) != nil
    }

    /// Most steps one "next N" takes.
    public static let maxMoveCount = 20

    func moveWithCount(_ words: [String], _ cleaned: String) -> Command? {
        for (ph, forward) in [(Config.Phrase.nextItem, true), (.previousItem, false)] {
            for p in config.phrases[ph] ?? [] where words.count > p.count && words.starts(with: p) {
                var rest = Self.dropLeadingWords(p.count, from: cleaned, allowedSeparators: " ,:")
                // "next 3 times", "previous two items"
                rest = rest.replacingOccurrences(of: #"(?i)\s+(times|items|steps)[.!?]?$"#, with: "", options: .regularExpression)
                guard let n = NumberWords.parseSpoken(rest), n > 0 else { continue }
                guard n <= Self.maxMoveCount else { return .noMatch(text: cleaned) }
                return .moveFocus(forward: forward, count: n)
            }
        }
        return nil
    }

    /// The app an alias names, if `words` is exactly one of its aliases.
    func alias(_ words: [String]) -> String? {
        config.apps.first { $0.aliases.contains(words) }?.name
    }

    func isPromptEcho(_ words: [String]) -> Bool {
        guard words.count >= Self.minEchoWords, words.count <= promptWords.count else { return false }
        for i in 0...(promptWords.count - words.count) where Array(promptWords[i..<(i + words.count)]) == words {
            return true
        }
        return false
    }

    /// Text after the first `n` words of `s` and the separators after them,
    /// keeping the speaker's casing and punctuation. With
    /// `allowedSeparators` only those characters may separate the verb from
    /// the rest; anything else stays in the result (so "pick -2" keeps "-2").
    static func dropLeadingWords(_ n: Int, from s: String, allowedSeparators: String = " ,.:;!?-") -> String {
        var rest = Substring(s)
        for _ in 0..<n {
            rest = rest.drop(while: { !$0.isLetter && !$0.isNumber })
            rest = rest.drop(while: { $0.isLetter || $0.isNumber || $0 == "'" || $0 == "\u{2019}" })
        }
        return String(rest.drop(while: { allowedSeparators.contains($0) || $0 == " " }))
            .trimmingCharacters(in: .whitespaces)
    }
}

/// The built-in grammar, for callers without a config.
public enum CommandParser {
    public static let bareAppThreshold = CommandGrammar.bareAppThreshold

    public static func parse(_ transcript: String, appNames: [String] = []) -> Command {
        CommandGrammar().parse(transcript, appNames: appNames)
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
        /// Loud enough, but the voice detector found no speech in it (#33):
        /// typing, a breath, a fan. whisper turns these into "you".
        case noSpeech
    }

    /// The voice detector's verdict on a recording: its highest per-frame
    /// speech probability (Silero, 0–1).
    public struct VoiceScore: Equatable, Sendable {
        public var maxProb: Float
        public init(maxProb: Float) { self.maxProb = maxProb }
    }

    /// What `screen` decided, and the text when whisper ran.
    public struct Screened: Equatable, Sendable {
        public var verdict: Verdict
        /// Nil when the detector didn't run (volume rejected it first, no
        /// detector, threshold 0) or failed.
        public var voice: VoiceScore?
        /// Nil unless the audio was accepted: rejected audio never reaches
        /// whisper, so noise can't become an invented transcript (#35 review).
        public var text: String?
    }

    /// The push-to-talk pipeline (#33): the volume check, then the voice
    /// detector only on audio that passed it, then whisper only on audio
    /// both accepted. `score` and `transcribe` run at most once each.
    public static func screen(_ samples: [Float], sampleRate: Double, threshold: Double,
                              score: (() -> VoiceScore?)?, transcribe: () -> String) -> Screened {
        let energy = check(samples, sampleRate: sampleRate)
        guard energy == .speech else { return Screened(verdict: energy, voice: nil, text: nil) }
        let voice = threshold > 0 ? score?() : nil
        let verdict = check(samples, sampleRate: sampleRate, voice: voice, threshold: threshold)
        guard verdict == .speech else { return Screened(verdict: verdict, voice: voice, text: nil) }
        return Screened(verdict: .speech, voice: voice, text: transcribe())
    }

    /// The energy checks, then the voice detector. `voice` nil means no
    /// detector (model missing, or `voiceThreshold` 0): energy decides alone.
    public static func check(_ samples: [Float], sampleRate: Double, voice: VoiceScore?, threshold: Double) -> Verdict {
        let energy = check(samples, sampleRate: sampleRate)
        guard energy == .speech, let voice, threshold > 0 else { return energy }
        return Double(voice.maxProb) >= threshold ? .speech : .noSpeech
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
