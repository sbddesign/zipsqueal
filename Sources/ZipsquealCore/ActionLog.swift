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
        case .copyLast: "copy-last"
        case .pick: "pick"
        case .macro: "macro"
        case .empty: "empty"
        }
    }

    public var target: String? {
        switch self {
        case let .switchTo(s), let .window(s), let .click(s), let .type(s), let .dictation(s), let .noMatch(s): s
        case let .pick(n): String(n)
        case let .macro(i): "#\(i)"
        case .nextField, .previousField, .escape, .unfocus, .showNumbers, .hideNumbers, .about, .showHistory, .copyLast, .empty: nil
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
