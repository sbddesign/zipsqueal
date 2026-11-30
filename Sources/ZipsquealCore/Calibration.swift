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
        public init(t: Int, phase: String, voice: Float, peakRMS: Float) {
            self.t = t
            self.phase = phase
            self.voice = voice
            self.peakRMS = peakRMS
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
        /// Seconds scoring at or above the threshold.
        public var passing: Int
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
                passing: v.filter { Double($0) >= threshold }.count,
                loudEnough: r.filter { $0 >= AudioGate.minPeakRMS }.count)
        }
    }

    /// Plain-language verdict for the end of the run.
    public static func verdict(_ s: [PhaseSummary], threshold: Double) -> [String] {
        var out: [String] = []
        for p in s {
            let pct = p.seconds == 0 ? 0 : Int((Double(p.passing) / Double(p.seconds) * 100).rounded())
            if p.speech {
                // Pauses between phrases are seconds without speech, so only the
                // best seconds matter: the loudest speech must clear the bar.
                out.append(p.voiceP90 >= Float(threshold)
                    ? "\(p.name): speech clears \(threshold) (p90 \(fmt(p.voiceP90)))"
                    : "\(p.name): speech often stays under \(threshold) (p90 \(fmt(p.voiceP90))): lower voiceThreshold or move the mic closer")
            } else {
                out.append(p.passing == 0
                    ? "\(p.name): no second reached \(threshold) (max \(fmt(p.voiceMax)))"
                    : "\(p.name): \(p.passing) of \(p.seconds) s (\(pct)%) reached \(threshold) (max \(fmt(p.voiceMax))): these would be transcribed")
            }
        }
        return out
    }

    static func fmt(_ x: Float) -> String { String(format: "%.2f", x) }
}
