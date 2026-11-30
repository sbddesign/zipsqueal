import Foundation

/// What a readout line is about. `ReadoutPanel` decides how each looks
/// (#11); callers say which one they mean.
public enum ReadoutState: String, Sendable, CaseIterable {
    case info, listening, working, done, refused, error

    /// The small label above the text. The state is spelled out, not only
    /// coloured, so it reads without colour vision.
    public var caption: String {
        switch self {
        case .info: "ZIPSQUEAL"
        case .listening: "LISTENING"
        case .working: "WORKING"
        case .done: "DONE"
        case .refused: "NOTHING DONE"
        case .error: "PROBLEM"
        }
    }
}

extension Readout {
    /// Splits a readout into its first line (shown large) and the rest
    /// (shown small). A one-line readout has no detail.
    public static func split(_ text: String) -> (headline: String, detail: String?) {
        guard let nl = text.firstIndex(of: "\n") else { return (text, nil) }
        let rest = text[text.index(after: nl)...].trimmingCharacters(in: .whitespacesAndNewlines)
        return (String(text[..<nl]), rest.isEmpty ? nil : rest)
    }

    /// A headline is a transcript when `render` quoted it (#30: the readout
    /// tags it YOU). Returns the words without the quotes, or nil.
    public static func spoken(_ headline: String) -> String? {
        guard headline.count >= 2, headline.hasPrefix("“"), headline.hasSuffix("”") else { return nil }
        return String(headline.dropFirst().dropLast())
    }

    /// "ctrl+option+d" -> "⌃ ⌥ D", "option+space" -> "⌥ Space": the way
    /// macOS menus write shortcuts (#30, Settings). Display only; config.json
    /// keeps the words.
    public static func keyLabel(_ description: String) -> String {
        let glyphs = ["ctrl": "⌃", "control": "⌃", "option": "⌥", "opt": "⌥", "alt": "⌥",
                      "shift": "⇧", "cmd": "⌘", "command": "⌘"]
        return description.split(separator: "+").map { part -> String in
            let p = part.lowercased()
            if let g = glyphs[p] { return g }
            return p.count == 1 ? p.uppercased() : p.prefix(1).uppercased() + p.dropFirst()
        }.joined(separator: " ")
    }

    /// The About box version line, e.g. "Version 0.1.0 (a9fca4b)", from
    /// Info.plist: CFBundleShortVersionString (numeric release) and
    /// ZSQGitDescription (git describe), both written by bundle.sh. An
    /// unbundled `swift run` has neither.
    public static func versionLine(short: String?, git: String?) -> String {
        guard let s = short, !s.isEmpty else { return "Development build (not bundled)" }
        guard let g = git, !g.isEmpty else { return "Version \(s)" }
        return "Version \(s) (\(g))"
    }
}

extension Command {
    /// Whether carrying this out needs the Accessibility permission.
    /// `switch to` only activates an app (NSRunningApplication), and the
    /// non-actions need nothing. Everything else reads or drives the AX tree,
    /// or posts key events.
    public var needsAccessibility: Bool {
        switch self {
        case .switchTo, .hideNumbers, .about, .showHistory, .showSettings, .copyLast, .empty, .noMatch: false
        default: true
        }
    }
}

public enum Readout {
    /// Shown instead of anything when Accessibility is missing.
    public static let accessibilityMissing =
        "Accessibility not granted: zipsqueal can't see or press anything. Open the zipsqueal menu (the Z bubble in the menu bar) → Grant Accessibility…"

    /// The readout line for a finished utterance. Skipped audio and filtered
    /// transcripts never show their text: whisper invents phantom URLs and
    /// credits from noise, and those are not something the user said.
    /// `voiceThreshold` is shown beside the detector's score when a
    /// recording is rejected as no speech.
    public static func render(_ r: ActionRecord, voiceThreshold: Double? = nil) -> (text: String, state: ReadoutState) {
        if r.result.hasPrefix("skipped: cancelled") {
            return ("Cancelled: recording discarded", .refused)
        }
        // A recording the voice detector rejected: say so, with the score,
        // so quiet speech that was wrongly dropped is visible (#33).
        if r.result.hasPrefix("skipped: audio noSpeech") {
            // #36: nothing was done on purpose, so it reads as NOTHING DONE
            // (open square), with the numbers on the detail line.
            let parts = [r.voiceScore.map { String(format: "voice %.2f", $0) },
                         voiceThreshold.map { String(format: "threshold %.2g", $0) }].compactMap { $0 }
            return (parts.isEmpty ? "No speech heard" : "No speech heard\n" + parts.joined(separator: " · "), .refused)
        }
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

/// The menu's status line and the "ready" readout, derived from the app's
/// current state every time, so a late event (the model finishing loading,
/// a config save, a permission change) can never show stale text: e.g.
/// "Ready" while no hotkeys are registered, or an old hotkey error after a
/// save fixed them.
public struct AppStatus: Equatable, Sendable {
    public var modelLoaded = false
    public var modelError: String?
    public var axTrusted = false
    /// The registered pair; nil when none is.
    public var hotkeys: HotkeyBindings.Pair?
    /// Why registration failed, when `hotkeys` is nil.
    public var hotkeyError: String?
    /// The config file couldn't be used (cleared by a successful reload).
    public var configError: String?

    public init() {}

    public var statusLine: String {
        if let e = modelError { return "Model: \(e)" }
        guard let h = hotkeys else { return "No hotkeys registered: set working ones in the config file, or relaunch" }
        if !axTrusted { return "Accessibility not granted: click Grant Accessibility…" }
        if !modelLoaded { return "Loading model…" }
        return "Ready: \(h.command) commands, \(h.dictation) dictation"
    }

    /// The readout for "where things stand", most urgent first.
    public var readout: (text: String, state: ReadoutState) {
        if let e = modelError { return ("zipsqueal: \(e)", .error) }
        if hotkeys == nil {
            return ("No hotkeys registered" + (hotkeyError.map { ": \($0)" } ?? "") + ". Set working ones in the config file (it reloads on save), or relaunch.", .error)
        }
        if let e = configError { return (e, .error) }
        if !axTrusted { return (Readout.accessibilityMissing, .error) }
        if !modelLoaded { return ("Loading model…", .working) }
        let h = hotkeys!
        return ("zipsqueal ready: hold \(h.command) for commands, \(h.dictation) to dictate", .info)
    }
}
