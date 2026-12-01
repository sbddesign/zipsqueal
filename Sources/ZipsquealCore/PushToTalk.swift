import Foundation

/// Push-to-talk state for the two keys, in hold or toggle mode. Pure: the
/// app feeds it key events, a clock and failures, and does what each
/// `Effect` says (start or stop the mic, process or discard the audio,
/// register the bare Esc key while a toggle recording runs).
public struct PushToTalk: Equatable, Sendable {
    public enum Key: Equatable, Sendable { case command, dictation }

    public enum State: Equatable, Sendable {
        case idle
        /// Recording while `key` is held.
        case holding(Key)
        /// Recording since `since` (seconds), until `key` is pressed again,
        /// cancelled, or `maxSeconds` pass.
        case toggled(Key, since: Double, maxSeconds: Double)
        /// A hands-free session (#31) opened by `key` at `since`, capped at `maxSeconds`.
        case session(Key, since: Double, maxSeconds: Double)
    }

    public enum Effect: Equatable, Sendable {
        case none
        /// Start recording for `key`.
        case start(Key)
        /// Stop and process what was recorded. `timedOut` when the toggle cap ended it.
        case finish(Key, timedOut: Bool)
        /// Stop and throw the recording away (Esc / "cancel" in toggle mode).
        case discard(Key)
        /// Open a hands-free session for `key`.
        case startSession(Key)
        /// Close it: the key again, Esc, or the keys going away. Phrases
        /// already handled stay done; a phrase still being spoken is dropped.
        case endSession(Key, timedOut: Bool)
    }

    public private(set) var state: State = .idle
    /// Modes for the next recording. A change while recording applies after it.
    public var modes: [Key: HotkeyMode]
    /// Keys physically down, so key repeat and a still-held key never count
    /// as a second press.
    private var down: Set<Key> = []

    public init(command: HotkeyMode = .hold, dictation: HotkeyMode = .hold) {
        modes = [.command: command, .dictation: dictation]
    }

    public var isRecording: Bool { state != .idle }
    public var recordingKey: Key? {
        switch state {
        case .idle: nil
        case let .holding(k), let .toggled(k, _, _), let .session(k, _, _): k
        }
    }

    /// The bare Esc key is grabbed only while a toggle recording runs, so it
    /// can cancel it; in every other state Esc belongs to the apps.
    public var wantsEscape: Bool {
        switch state {
        case .toggled, .session: true
        default: false
        }
    }
    /// The toggle length cap applies (sessions end on silence instead).
    public var wantsTick: Bool { isRecording && !isHolding }
    private var isHolding: Bool { if case .holding = state { true } else { false } }
    public var inSession: Bool { if case .session = state { true } else { false } }

    public mutating func keyDown(_ k: Key, now: Double) -> Effect {
        guard !down.contains(k) else { return .none } // key repeat
        down.insert(k)
        switch state {
        case .idle:
            switch modes[k] ?? .hold {
            case .hold: state = .holding(k)
            case let .toggle(max): state = .toggled(k, since: now, maxSeconds: max)
            case let .session(max, _):
                state = .session(k, since: now, maxSeconds: max)
                return .startSession(k)
            }
            return .start(k)
        case let .session(rk, _, _) where rk == k:
            state = .idle
            return .endSession(k, timedOut: false)
        case let .toggled(rk, _, _) where rk == k:
            state = .idle
            return .finish(k, timedOut: false)
        default:
            return .none // the other key while recording: ignored
        }
    }

    public mutating func keyUp(_ k: Key) -> Effect {
        down.remove(k)
        if case let .holding(rk) = state, rk == k {
            state = .idle
            return .finish(k, timedOut: false)
        }
        return .none
    }

    /// Call periodically (and before acting on audio) to enforce the cap.
    public mutating func tick(now: Double) -> Effect {
        if case let .toggled(k, since, max) = state, now - since >= max {
            state = .idle
            return .finish(k, timedOut: true)
        }
        if case let .session(k, since, max) = state, max > 0, now - since >= max { // 0 = no limit
            state = .idle
            return .endSession(k, timedOut: true)
        }
        return .none
    }

    /// Esc key or "cancel" while a toggle recording runs.
    public mutating func cancel() -> Effect {
        switch state {
        case let .toggled(k, _, _):
            state = .idle
            return .discard(k)
        case let .session(k, _, _):
            state = .idle
            return .endSession(k, timedOut: false)
        default:
            return .none
        }
    }

    /// Stop whatever is recording, hold or toggle, and keep nothing. Used
    /// when the keys are about to be unregistered (Settings opening): a
    /// held key's release would never arrive to stop a hold recording.
    public mutating func abort() -> Effect {
        guard let k = recordingKey else { return .none }
        let wasSession = inSession
        state = .idle
        return wasSession ? .endSession(k, timedOut: false) : .discard(k)
    }

    /// The hotkeys were re-registered (config reload, Settings): a release
    /// for a key held across that will never arrive, so forget which keys
    /// are down. Otherwise the next press would look like key repeat.
    public mutating func keysReregistered() {
        down.removeAll()
    }

    /// The session ended by itself (20 s of silence, "stop listening").
    public mutating func sessionEnded() {
        if inSession { state = .idle }
    }

    /// The mic failed to start, or recording broke: back to idle, nothing to process.
    public mutating func failed() {
        state = .idle
    }
}

/// A repeating timer that also fires while a menu or a drag is being
/// tracked. `Timer.scheduledTimer` runs only in the default run-loop mode,
/// so opening the menu bar menu would pause the toggle time cap and the mic
/// could run past it (review of 7ff8e2c).
@discardableResult
public func commonModesTimer(interval: TimeInterval, on runLoop: RunLoop = .main, _ fire: @escaping () -> Void) -> Timer {
    let t = Timer(timeInterval: interval, repeats: true) { _ in fire() }
    runLoop.add(t, forMode: .common)
    return t
}
