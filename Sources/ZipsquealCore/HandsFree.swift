import Foundation

/// Hands-free sessions (#31): one key press opens a mixed listening session.
/// The mic stays on, the voice detector cuts speech into phrases at pauses,
/// and each phrase either runs as a command (when the *whole* phrase is one)
/// or is typed as dictation. Everything here is pure and driven by events,
/// so the app only feeds it audio frames and transcripts.

/// Cuts a stream of voice detector frame probabilities into phrases.
/// Silero scores 512-sample frames (32 ms at 16 kHz).
public struct PhraseSegmenter: Equatable, Sendable {
    public struct Settings: Equatable, Sendable {
        /// Frame probability that counts as speech.
        public var threshold: Float = 0.5
        /// Silence that ends a phrase. The spike's 500 ms split chained
        /// commands but also a 0.6 s mid-sentence hesitation; 650 ms keeps the
        /// hesitation whole and still splits 0.8 s pauses (session-sim, #31).
        public var endSilenceMs = 650
        /// Speech shorter than this is a click or a breath, not a phrase.
        public var minSpeechMs = 150
        /// Audio kept before the first and after the last speech frame, so
        /// soft word edges reach whisper.
        public var padMs = 200
        /// A phrase this long is cut even without a pause.
        public var maxPhraseMs = 30_000
        public init() {}
    }

    public static let frameSamples = 512
    public static let frameMs = 32

    public enum Event: Equatable, Sendable {
        /// Speech began at this frame.
        case speechStart(frame: Int)
        /// A phrase ended: frames [start, end) hold it, padding included.
        case phrase(start: Int, end: Int)
        /// Speech that began was too short to be a phrase (a click, a breath).
        case discarded
    }

    public var settings: Settings
    /// Frames seen so far.
    public private(set) var frame = 0
    private var speechStart: Int?
    private var lastSpeech: Int?
    private var speechFrames = 0
    /// Frame of the last speech heard (or the session start): for the idle timeout.
    public private(set) var lastHeard = 0

    public init(settings: Settings = .init()) { self.settings = settings }

    private func frames(_ ms: Int) -> Int { max(1, (ms + Self.frameMs - 1) / Self.frameMs) }

    /// Feeds one frame; returns what happened, if anything.
    public mutating func feed(_ p: Float) -> Event? {
        defer { frame += 1 }
        let isSpeech = p >= settings.threshold
        if isSpeech {
            lastHeard = frame
            lastSpeech = frame
            speechFrames += 1
            if speechStart == nil {
                speechStart = frame
                return .speechStart(frame: frame)
            }
            if let s = speechStart, frame - s + 1 >= frames(settings.maxPhraseMs) {
                return close(start: s, lastSpeech: frame)
            }
            return nil
        }
        guard let s = speechStart, let last = lastSpeech else { return nil }
        if frame - last >= frames(settings.endSilenceMs) {
            return close(start: s, lastSpeech: last)
        }
        return nil
    }

    private mutating func close(start s: Int, lastSpeech last: Int) -> Event? {
        let enough = speechFrames >= frames(settings.minSpeechMs)
        speechStart = nil
        lastSpeech = nil
        speechFrames = 0
        guard enough else { return .discarded }
        let pad = frames(settings.padMs)
        return .phrase(start: max(0, s - pad), end: min(frame + 1, last + 1 + pad))
    }

    /// Milliseconds since speech was last heard.
    public var idleMs: Int { (frame - lastHeard) * Self.frameMs }
    /// Speech is in progress (a phrase has started and not ended).
    public var inSpeech: Bool { speechStart != nil }
}

/// What a session does with each transcribed phrase.
public struct HandsFreeSession: Equatable, Sendable {
    public struct Settings: Equatable, Sendable {
        /// No speech for this long ends the session; 0 = never (owner, #46:
        /// sessions stay on until ended by key, Esc or voice).
        public var idleTimeoutMs = 0
        /// A lone command right after a dictated phrase waits
        /// this long (from the end of its speech) for the sentence to go on.
        public var holdMs = 800
        public init() {}
    }

    /// How the last phrase was used.
    public enum Last: Equatable, Sendable {
        case nothing
        case command
        /// Typed; whether it ended a sentence (. ! ?).
        case dictation(endedSentence: Bool)
    }

    public enum Decision: Equatable, Sendable {
        /// Run this command now.
        case run(Command)
        /// Type this text now (with a leading space when it follows typed text).
        case type(String)
        /// A whole-phrase command, but it may be the next word of the
        /// sentence just typed: wait `holdMs`. Speech starting in that time
        /// merges it with the next phrase, which is then typed.
        case hold(Command)
        /// "stop listening".
        case end
        /// Nothing usable (noise whisper invented).
        case ignore
    }

    public var settings: Settings
    public private(set) var last: Last = .nothing

    public init(settings: Settings = .init()) { self.settings = settings }

    public static let stopPhrases: Set<[String]> = [["stop", "listening"], ["stop", "listening", "please"], ["stop", "dictation"]]

    /// Decides what to do with a phrase. `command` is the grammar's parse
    /// of the whole phrase; `dictation` its dictation parse.
    public mutating func decide(text: String, command: Command, dictation: Command) -> Decision {
        let words = Normalize.words(Normalize.stripNonSpeech(text))
        if Self.stopPhrases.contains(words) { return .end }
        if Self.isCommand(command) {
            // whisper ends nearly every phrase with a period, so punctuation
            // can't say whether the sentence was finished: after any typed
            // phrase, a lone command waits to see if speech goes on.
            if case .dictation = last { return .hold(command) }
            return run(command)
        }
        return typeDictation(dictation)
    }

    /// The held command was left alone for `holdMs`: run it.
    public mutating func releaseHold(_ command: Command) -> Decision {
        run(command)
    }

    /// A command runs. "type …" is typed text too (#46: the owner's
    /// "type, I am dictating…" then "I switched…" came out "mode.I
    /// switched"): it gets the separator after earlier typed text, and the
    /// text after it gets one in turn.
    private mutating func run(_ command: Command) -> Decision {
        guard case let .type(text) = command else {
            last = .command
            return .run(command)
        }
        let t = text.trimmingCharacters(in: .whitespaces)
        last = .dictation(endedSentence: t.last.map { ".!?".contains($0) } ?? false)
        return .run(.type(text: t)) // spacing: TypingContinuity, by destination
    }

    /// The held phrase and the one after it, transcribed together, are
    /// dictation (speech resumed: it was part of a sentence).
    public mutating func mergedDictation(_ dictation: Command) -> Decision {
        typeDictation(dictation)
    }

    private mutating func typeDictation(_ dictation: Command) -> Decision {
        guard case let .dictation(text) = dictation else { return .ignore }
        let t = text.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return .ignore }
        last = .dictation(endedSentence: t.last.map { ".!?".contains($0) } ?? false)
        return .type(t) // spacing: TypingContinuity, by destination
    }

    /// Commands that act; no-match, empty and dictation don't.
    static func isCommand(_ c: Command) -> Bool {
        switch c {
        case .noMatch, .empty, .dictation: false
        default: true
        }
    }
}


/// Segmenter plus the session's timing rules, decided per frame so the same
/// audio gives the same events however the mic delivers it (#41 review):
/// the hold deadline, merging when speech resumes before it, and the idle
/// timeout. The app feeds frames and reports each phrase's decision.
public struct HandsFreeEngine: Equatable, Sendable {
    public enum Event: Equatable, Sendable {
        /// Speech began at `frame`.
        case speechStart(frame: Int)
        /// A phrase to transcribe: frames [start, end). `merged` when it
        /// continues a held command (transcribe from the held start, as
        /// dictation).
        case phrase(start: Int, end: Int, merged: Bool)
        /// The held command was left alone: run it.
        case releaseHold
        /// No speech for the idle timeout: end the session.
        case idle
    }

    public private(set) var segmenter: PhraseSegmenter
    public let session: HandsFreeSession.Settings
    /// The held phrase's first frame, and the frame by which speech must resume.
    public private(set) var held: (start: Int, deadline: Int)?
    public private(set) var merging = false
    private var idleSent = false

    public static func == (a: Self, b: Self) -> Bool {
        a.segmenter == b.segmenter && a.held?.start == b.held?.start && a.held?.deadline == b.held?.deadline && a.merging == b.merging
    }

    public init(segmenter: PhraseSegmenter.Settings = .init(), session: HandsFreeSession.Settings = .init()) {
        self.segmenter = PhraseSegmenter(settings: segmenter)
        self.session = session
    }

    public var frame: Int { segmenter.frame }

    /// The last phrase was held (call right after its `.phrase` event):
    /// speech must resume within `holdMs` of the phrase's speech ending.
    /// The phrase event fires `endSilenceMs` after that, at the current frame.
    public mutating func hold(start: Int) {
        let extra = max(0, session.holdMs - segmenter.settings.endSilenceMs) / PhraseSegmenter.frameMs
        held = (start, frame - 1 + extra) // `frame` has moved past the phrase's frame
    }

    public mutating func feed(_ p: Float) -> [Event] {
        var out: [Event] = []
        // The deadline is checked before this frame's speech: a frame at or
        // past it releases the hold, never merges.
        if let h = held, !merging, frame >= h.deadline {
            held = nil
            out.append(.releaseHold)
        }
        switch segmenter.feed(p) {
        case let .speechStart(f)?:
            idleSent = false
            if held != nil { merging = true }
            out.append(.speechStart(frame: f))
        case let .phrase(start, end)?:
            let merged = merging
            let from = merged ? (held?.start ?? start) : start
            held = nil
            merging = false
            out.append(.phrase(start: from, end: end, merged: merged))
        case .discarded?:
            // A burst too short to be speech doesn't continue the sentence:
            // the hold resumes, and releases at once if its time has passed.
            merging = false
            if let h = held, frame >= h.deadline {
                held = nil
                out.append(.releaseHold)
            }
        case nil:
            break
        }
        if session.idleTimeoutMs > 0, !idleSent, held == nil, !segmenter.inSpeech, segmenter.idleMs >= session.idleTimeoutMs {
            idleSent = true
            out.append(.idle)
        }
        return out
    }
}

/// Where focus was when each stretch of session audio arrived (#41 review).
/// The pump records, per chunk, how many samples had arrived and when; a
/// separate reader then reads focus and records when its read started. A
/// read that started late may already see a field the person switched to
/// after speaking, so it can't vouch for that audio.
public struct FocusTimeline<E: Equatable> {
    public struct Observation: Equatable {
        /// The chunk this read vouches for: samples [fromSample, sample).
        public var fromSample: Int
        /// Samples received when the chunk was captured.
        public var sample: Int
        /// Monotonic ms when the chunk was captured, and when the focus read
        /// began and finished (after every AX call it made: a read can start
        /// at once, stall inside AX, and return a field switched to meanwhile).
        public var capturedMs: Double
        public var readStartMs: Double
        public var readEndMs: Double
        public var value: E
        public init(fromSample: Int, sample: Int, capturedMs: Double, readStartMs: Double, readEndMs: Double, value: E) {
            self.fromSample = fromSample
            self.sample = sample
            self.capturedMs = capturedMs
            self.readStartMs = readStartMs
            self.readEndMs = readEndMs
            self.value = value
        }
    }

    /// Longest a read may take to *finish* after its chunk was captured and
    /// still count (#41 review: the deadline applies to completion).
    public static var maxDelayMs: Double { 150 }

    public enum Target: Equatable {
        case found(E)
        /// The read for this audio started or finished too late: focus may have moved.
        case late
        /// No read covers this audio (yet, or it failed).
        case missing
    }

    /// The target for speech starting at `sample`: the read taken for the
    /// chunk that delivered it, if that read was prompt.
    public static func target(at sample: Int, in log: [Observation]) -> Target {
        // Only the read for the chunk that holds `sample` vouches for it: a
        // chunk whose read was skipped (#47: reader busy) has none.
        guard let o = log.first(where: { $0.sample > sample }), o.fromSample <= sample else { return .missing }
        return max(o.readStartMs, o.readEndMs) - o.capturedMs <= maxDelayMs ? .found(o.value) : .late
    }
}

/// Paces the session's focus reads (#47 review): at most one read is
/// outstanding, a read already too late when its turn comes is dropped
/// before any AX call, and the audio of a chunk without a read has no
/// target (so its phrase is refused, never guessed).
public final class FocusReadPacer: @unchecked Sendable {
    private let lock = NSLock()
    /// The reservation in flight, if any; each has its own id so a late
    /// release of an old one can't free a newer one (#47 review).
    private var current: Int?
    private var nextID = 0
    public private(set) var skipped = 0
    public private(set) var dropped = 0
    public init() {}

    /// On each pump: a reservation for this chunk's read, or nil (one is out).
    public func shouldSubmit() -> Int? {
        lock.withLock {
            if current != nil { skipped += 1; return nil }
            nextID += 1
            current = nextID
            return nextID
        }
    }

    /// When the queued read gets its turn: false = too late, don't read.
    /// Doesn't release: `finish` is the only release path.
    public func begin(_ id: Int, capturedMs: Double, nowMs: Double) -> Bool {
        lock.withLock {
            guard nowMs - capturedMs <= FocusTimeline<Int>.maxDelayMs else { dropped += 1; return false }
            return current == id
        }
    }

    /// Releases reservation `id`; a no-op for any other (already released) id.
    public func finish(_ id: Int) { lock.withLock { if current == id { current = nil } } }
}

/// The space between pieces of typed text (#46, #47 review): only when the
/// last *successful* insertion went into this same element, so text in a
/// fresh field, or after a refused insertion, starts clean.
public struct TypingContinuity<E: Equatable>: Sendable where E: Sendable {
    private var lastTarget: E?
    public init() {}
    public func separator(for target: E?) -> String {
        guard let target, let lastTarget, target == lastTarget else { return "" }
        return " "
    }
    /// After every phrase's action, whatever happened (#47 review): only a
    /// typing action that succeeded into a known element keeps continuity;
    /// a refusal (missing focus, no permission), a failure or any other
    /// command starts the next text clean.
    public mutating func record(typing: Bool, succeeded: Bool, target: E?) {
        lastTarget = typing && succeeded ? target : nil
    }
}

/// Whether a phrase result reaches the readout (#41 review): a stopped
/// session's late result must not cover a new session's listening line.
public enum SessionResultDisplay: Equatable, Sendable {
    /// Its session is still open: show it, with the listening line.
    case withListening
    /// No session is open: show it as a plain result.
    case plain
    /// Another session is open now: log it, don't show it.
    case suppress

    public static func decide(ownSessionOpen: Bool, anotherSessionOpen: Bool) -> Self {
        ownSessionOpen ? .withListening : anotherSessionOpen ? .suppress : .plain
    }
}
