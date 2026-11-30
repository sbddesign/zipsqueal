import Foundation

/// What a readout line is about. `ReadoutPanel` decides how each looks
/// (#11); callers say which one they mean.
public enum ReadoutState: String, Sendable {
    case info, listening, working, done, refused, error
}

extension Command {
    /// Whether carrying this out needs the Accessibility permission.
    /// `switch to` only activates an app (NSRunningApplication), and the
    /// non-actions need nothing. Everything else reads or drives the AX tree,
    /// or posts key events.
    public var needsAccessibility: Bool {
        switch self {
        case .switchTo, .hideNumbers, .empty, .noMatch: false
        default: true
        }
    }
}

public enum Readout {
    /// Shown instead of anything when Accessibility is missing.
    public static let accessibilityMissing =
        "Accessibility not granted: zipsqueal can't see or press anything. Open the zsq menu → Grant Accessibility…"

    /// The readout line for a finished utterance. Skipped audio and filtered
    /// transcripts never show their text: whisper invents phantom URLs and
    /// credits from noise, and those are not something the user said.
    public static func render(_ r: ActionRecord) -> (text: String, state: ReadoutState) {
        if r.result.hasPrefix("skipped") || r.command == "empty" {
            return ("(ignored noise)", .info)
        }
        var s = "“\(r.transcript)”\n\(r.command)"
        if let m = r.matched { s += " → \(m)" }
        s += ": \(r.result)"
        if let t = r.timings.releaseToActionMs { s += "  (\(Int(t)) ms)" }
        return (s, state(for: r.result))
    }

    static func state(for result: String) -> ReadoutState {
        if result == "ok" || result.hasPrefix("ok") { return .done }
        if result.hasPrefix("failed") { return .error }
        if result.hasPrefix("needs Accessibility") { return .error }
        // no-match, cancelled, ambiguous, unsupported: nothing done on purpose.
        return .refused
    }
}
