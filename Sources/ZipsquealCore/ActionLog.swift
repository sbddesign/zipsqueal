import Foundation

/// One line of the JSONL action log. Every utterance gets a record, including
/// ones that matched nothing, so the coverage report can count misses.
public struct ActionRecord: Codable, Equatable, Sendable {
    public var time: Date
    public var frontApp: String?
    public var frontBundleID: String?
    public var transcript: String
    public var command: String
    public var target: String?
    /// What was matched (label of the element, app or window), with its score.
    public var matched: String?
    public var score: Double?
    public var runnerUp: String?
    /// "ok", "no-match", "failed: …", "skipped: …".
    public var result: String
    /// How the action was carried out ("AXPress", "AXFrontmost", "CGEvent unicode", …).
    public var method: String?
    public var timings: Timings
    /// Loudest 100 ms RMS of the recording, logged to tune `AudioGate.minPeakRMS`.
    public var audioPeakRMS: Float?
    /// The voice detector's highest speech probability for the recording
    /// (0–1), logged to tune `voiceThreshold`. Nil when the detector is off.
    public var voiceScore: Float?
    /// Length of the transcript, set when the text itself is redacted.
    public var transcriptChars: Int?

    public struct Timings: Codable, Equatable, Sendable {
        /// Key press to first audio buffer from the mic.
        public var pressToFirstAudioMs: Double?
        /// Length of the recorded audio.
        public var audioMs: Double?
        /// AX snapshot of the front window, taken while the key is held.
        public var snapshotMs: Double?
        public var snapshotElements: Int?
        /// Time spent re-setting the Electron flag and waiting for the tree
        /// to fill, when the first walk found a bare window shell.
        public var refillMs: Double?
        /// Voice detector over the recording (#33).
        public var voiceMs: Double?
        /// Key release to transcript ready.
        public var releaseToTranscriptMs: Double?
        /// Key release to action finished: the number the spike reports.
        public var releaseToActionMs: Double?

        public init() {}
    }

    public init(time: Date, transcript: String, command: String, result: String) {
        self.time = time
        self.transcript = transcript
        self.command = command
        self.result = result
        self.timings = Timings()
    }

    public static let redactedTranscript = "(redacted: history off)"

    /// The record as logged when history is off (`historyLimit` 0): no
    /// speech or anything derived from it. The transcript becomes a marker
    /// plus its length; `target` (the spoken words after the verb),
    /// `matched` / `runnerUp` (what they matched, or for "copy last" the
    /// copied text) are dropped, and the result keeps its kind but not the
    /// detail in parentheses (no-match hints and ambiguous lists quote
    /// on-screen labels close to what was said). Command, app, method,
    /// score and timings stay, so the log still answers "what failed and
    /// how fast was it".
    public func redactedForLog() -> ActionRecord {
        var r = self
        r.transcriptChars = transcript.count
        r.transcript = Self.redactedTranscript
        r.target = nil
        r.matched = nil
        r.runnerUp = nil
        r.result = Self.statusOnly(r.result)
        return r
    }

    /// The result up to the first quoted or parenthesized part. Spoken
    /// words and on-screen labels only ever appear inside quotes ("try
    /// \"click <words>\"", Button “Reply”) or parentheses ("ok (now …)"),
    /// so with History off those are cut (#26 review); plain status text
    /// like "ambiguous: 2 matches" or "failed: cannotComplete" stays.
    static func statusOnly(_ result: String) -> String {
        let end = result.firstIndex { $0 == "(" || $0 == "\"" || $0 == "“" || $0 == "”" } ?? result.endIndex
        let s = result[..<end].trimmingCharacters(in: .whitespaces)
        return s.isEmpty ? "redacted" : s
    }

    public func jsonLine() -> String {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = (try? enc.encode(self)) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }
}

extension Command {
    /// Short name for the log.
    public var logName: String {
        switch self {
        case .switchTo: "switch-to"
        case .window: "window"
        case .click: "click"
        case .nextField: "next-field"
        case .previousField: "previous-field"
        case .type: "type"
        case .dictation: "dictation"
        case .escape: "escape"
        case .unfocus: "unfocus"
        case .noMatch: "no-match"
        case .showNumbers: "show-numbers"
        case .hideNumbers: "hide-numbers"
        case .about: "about"
        case .showHistory: "show-history"
        case .showSettings: "show-settings"
        case .copyLast: "copy-last"
        case .pick: "pick"
        case .macro: "macro"
        case .select: "select"
        case .moveFocus: "move-focus"
        case .activate: "activate"
        case .empty: "empty"
        }
    }

    public var target: String? {
        switch self {
        case let .switchTo(s), let .window(s), let .click(s), let .type(s), let .dictation(s), let .noMatch(s): s
        case let .pick(n): String(n)
        case let .macro(i): "#\(i)"
        case let .select(s): s
        case let .moveFocus(f, n): "\(f ? "next" : "previous") \(n)"
        case .activate: nil
        case .nextField, .previousField, .escape, .unfocus, .showNumbers, .hideNumbers, .about, .showHistory, .showSettings, .copyLast, .empty: nil
        }
    }
}

/// Moves through a list of text inputs. `current` is the index of the focused
/// input, if it is one of them. Wraps at both ends.
public func stepFieldIndex(count: Int, current: Int?, forward: Bool) -> Int? {
    guard count > 0 else { return nil }
    guard let current else { return forward ? 0 : count - 1 }
    return forward ? (current + 1) % count : (current - 1 + count) % count
}

/// whisper `initial_prompt` that biases recognition toward the command verbs
/// and the names currently on screen (app names like "Obsidian" or "cmux"
/// are otherwise often misheard). Capped so it stays well under whisper's
/// 224-token prompt window.
public func vocabularyPrompt(appNames: [String], extra: [String] = [], maxChars: Int = 240) -> String {
    // Kept short: with near-silent audio whisper tends to echo its prompt,
    // and a long prompt gives it more to echo (CommandGrammar filters echoes).
    var prompt = "Go to, click, next field, escape, show numbers, pick 12, type."
    for name in extra + appNames where !name.isEmpty {
        let next = prompt + " " + name + ","
        if next.count > maxChars { break }
        prompt = next
    }
    return prompt
}
