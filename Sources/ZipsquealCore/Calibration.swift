import Foundation

/// The 10-minute voice detector calibration run (#33): a guided script of
/// phases, one record per second of audio, and a per-phase summary that
/// says how `voiceThreshold` would have treated each. Local only: audio is
/// scored and dropped, never stored.
public enum Calibration {
    public struct Phase: Equatable, Sendable {
        public let name: String
        public let instruction: String
        /// Whether the person speaks in this phase (seconds there should pass).
        public let speech: Bool
        public let seconds: Int
    }

    /// Two minutes each by default: two speaking phases, three that must not
    /// pass (typing, silence, the room's usual sound).
    public static func script(minutes: Double = 10) -> [Phase] {
        let base: [(String, String, Bool)] = [
            ("commands", "Say commands the way you do with the key held: \"next\", \"select issues\", \"click send\"... pause a second between them.", true),
            ("typing", "Type on the keyboard without speaking (a paragraph, anything).", false),
            ("dictation", "Dictate as you would to a message box: full sentences, natural pauses.", true),
            ("silence", "Stay quiet. Breathing and moving in your chair are fine.", false),
            ("room", "Your usual background: music or a video playing, a fan, people nearby. Don't speak.", false),
        ]
        let each = max(5, Int((minutes * 60 / Double(base.count)).rounded()))
        return base.map { Phase(name: $0.0, instruction: $0.1, speech: $0.2, seconds: each) }
    }

    /// One second of audio.
    public struct Second: Codable, Equatable, Sendable {
        public var t: Int
        public var phase: String
        /// Highest per-frame speech probability in this second (0-1).
        public var voice: Float
        /// Loudest 100 ms RMS in this second (the existing volume check's measure).
        public var peakRMS: Float
        /// What push-to-talk would do with this second: the production gate
        /// (volume check, then the voice detector at the threshold).
        public var passes: Bool
        public init(t: Int, phase: String, voice: Float, peakRMS: Float, passes: Bool) {
            self.t = t
            self.phase = phase
            self.voice = voice
            self.peakRMS = peakRMS
            self.passes = passes
        }

        /// Scores one second through `AudioGate`, the gate push-to-talk uses.
        public static func scored(t: Int, phase: String, samples: [Float], sampleRate: Double, voice: Float, threshold: Double) -> Second {
            let rms = AudioGate.peakRMS(samples, sampleRate: sampleRate)
            let gate = AudioGate.check(samples, sampleRate: sampleRate, voice: .init(maxProb: voice), threshold: threshold)
            return Second(t: t, phase: phase, voice: voice, peakRMS: (rms * 10000).rounded() / 10000, passes: gate == .speech)
        }
    }

    public struct PhaseSummary: Equatable, Sendable {
        public var name: String
        public var speech: Bool
        public var seconds: Int
        public var voiceP50: Float
        public var voiceP90: Float
        public var voiceMax: Float
        public var rmsP50: Float
        /// Seconds the production gate would pass (volume and voice).
        public var passing: Int
        /// Seconds the voice detector alone scored at or above the threshold,
        /// ignoring the volume check.
        public var voiceOnlyPassing: Int
        /// Seconds the detector is confident hold speech (voice >= 0.5), and
        /// how many of those the gate would pass.
        public var spoken: Int
        public var spokenPassing: Int
        /// Seconds that pass the volume check (peak RMS >= AudioGate.minPeakRMS).
        public var loudEnough: Int
    }

    public static func percentile(_ xs: [Float], _ p: Double) -> Float {
        guard !xs.isEmpty else { return 0 }
        let s = xs.sorted()
        let i = min(s.count - 1, max(0, Int((Double(s.count - 1) * p).rounded())))
        return s[i]
    }

    public static func summarize(_ seconds: [Second], phases: [Phase], threshold: Double) -> [PhaseSummary] {
        phases.compactMap { ph in
            let rows = seconds.filter { $0.phase == ph.name }
            guard !rows.isEmpty else { return nil }
            let v = rows.map(\.voice), r = rows.map(\.peakRMS)
            return PhaseSummary(
                name: ph.name, speech: ph.speech, seconds: rows.count,
                voiceP50: percentile(v, 0.5), voiceP90: percentile(v, 0.9), voiceMax: v.max() ?? 0,
                rmsP50: percentile(r, 0.5),
                passing: rows.filter(\.passes).count,
                voiceOnlyPassing: v.filter { Double($0) >= threshold }.count,
                spoken: rows.filter { $0.voice >= 0.5 }.count,
                spokenPassing: rows.filter { $0.voice >= 0.5 && $0.passes }.count,
                loudEnough: r.filter { $0 >= AudioGate.minPeakRMS }.count)
        }
    }

    /// Plain-language verdict for the end of the run.
    public static func verdict(_ s: [PhaseSummary], threshold: Double) -> [String] {
        var out: [String] = []
        for p in s {
            let pct = p.seconds == 0 ? 0 : Int((Double(p.passing) / Double(p.seconds) * 100).rounded())
            if p.speech {
                // Pauses between phrases are seconds without speech, so judge
                // the seconds the detector is sure you spoke in.
                let dropped = p.spoken - p.spokenPassing
                if p.spoken == 0 || p.voiceP90 < 0.5 {
                    out.append("\(p.name): little speech detected (p90 voice \(fmt(p.voiceP90))): speak as you normally would, or move the mic closer, and run it again")
                } else if dropped > 0 {
                    out.append("\(p.name): \(dropped) of \(p.spoken) s you spoke in would be dropped (too quiet for the volume check, or under \(threshold)): lower voiceThreshold or move the mic closer")
                } else {
                    out.append("\(p.name): all \(p.spoken) s you spoke in would pass (\(p.passing) of \(p.seconds) s overall; pauses don't)")
                }
            } else {
                out.append(p.passing == 0
                    ? "\(p.name): no second would pass the gate (max voice \(fmt(p.voiceMax)))"
                    : "\(p.name): \(p.passing) of \(p.seconds) s (\(pct)%) would pass the gate (max voice \(fmt(p.voiceMax))): these would be transcribed")
            }
        }
        return out
    }

    static func fmt(_ x: Float) -> String { String(format: "%.2f", x) }
}

/// What `vad-calibrate` shows while it runs (#44): a banner when each part
/// starts, and one status line that updates in place, so the instruction
/// never scrolls away. Display only; scoring is unchanged.
public enum CalibrationDisplay {
    /// Rotated through in the commands part, one every `suggestionSeconds`.
    public static let suggestions = [
        "next", "select issues", "click send", "previous", "show numbers", "pick twelve",
        "activate", "next three", "switch to Brave", "unfocus", "show history", "escape",
    ]
    public static let suggestionSeconds = 5

    /// What to do, in one line, for each part.
    static let doThis: [String: String] = [
        "commands": "SAY COMMANDS, one at a time, with a pause between",
        "typing": "TYPE on the keyboard. Don't speak",
        "dictation": "SPEAK full sentences, like dictating a message",
        "silence": "STAY QUIET. Breathing and shifting are fine",
        "room": "LET YOUR USUAL BACKGROUND PLAY (music, fan). Don't speak",
    ]

    public static func banner(_ p: Calibration.Phase, index: Int, of count: Int) -> String {
        let what = doThis[p.name] ?? p.instruction
        let line = String(repeating: "━", count: 64)
        return """

        \(line)
          PART \(index + 1) OF \(count): \(p.name.uppercased())  ·  \(clock(p.seconds))
          \(what)
          \(p.instruction)
        \(line)
        """
    }

    /// The phrase to suggest `elapsed` seconds into the commands part; nil
    /// in other parts.
    public static func suggestion(phase: String, elapsed: Int) -> String? {
        guard phase == "commands" else { return nil }
        return suggestions[(elapsed / suggestionSeconds) % suggestions.count]
    }

    /// The live line: part, time left, what to do now, and the last second's score.
    public static func status(_ p: Calibration.Phase, elapsed: Int, voice: Float?, passes: Bool?) -> String {
        let left = max(0, p.seconds - elapsed)
        var s = "  \(p.name.uppercased())  \(clock(left)) left"
        if let say = suggestion(phase: p.name, elapsed: elapsed) {
            s += "  ·  say: \u{201C}\(say)\u{201D}"
        } else if let short = doThis[p.name]?.components(separatedBy: ".").first {
            s += "  ·  \(short.lowercased())"
        }
        if let voice {
            let bar = String(repeating: "█", count: Int((voice * 10).rounded())).padding(toLength: 10, withPad: "·", startingAt: 0)
            s += "  ·  voice \(bar)\(passes == true ? " heard" : "")"
        }
        return s
    }

    public enum Output: Equatable, Sendable {
        /// One status line rewritten in place.
        case liveLine
        /// Every second's scores as a row (piped, logged, or --verbose).
        case rows
    }

    /// The live line needs a terminal; anything else gets the per-second rows,
    /// mic or file alike (#45 review).
    public static func output(verbose: Bool, stdoutIsTerminal: Bool) -> Output {
        !verbose && stdoutIsTerminal ? .liveLine : .rows
    }

    /// `line` cut to fit `columns` without wrapping (one column spare for the
    /// cursor). Unknown width (0) leaves it whole.
    public static func fit(_ line: String, columns: Int) -> String {
        columns > 0 ? String(line.prefix(max(1, columns - 1))) : line
    }

    public static func clock(_ seconds: Int) -> String { String(format: "%d:%02d", seconds / 60, seconds % 60) }
}
