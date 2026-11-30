import AppKit
import AVFoundation
import ZipsquealCore

/// `zipsqueal vad-calibrate` (#33): a guided 10-minute mic run that scores
/// every second with the voice detector and the volume check, so
/// `voiceThreshold` can be set from your own voice, keyboard and room.
/// Local only: audio is scored in memory and dropped. Nothing is saved
/// except the per-second scores.
enum Calibrate {
    struct Options {
        var minutes = 10.0
        var file: String?      // score a recording instead of the mic
        var threshold: Double?
    }

    static func run(_ o: Options) -> Int32 {
        let threshold = o.threshold ?? ((try? ConfigStore().load().get())?.voiceThreshold ?? Config.defaultVoiceThreshold)
        let detector: VoiceDetector
        do { detector = try VoiceDetector() } catch {
            fputs("vad-calibrate: \(error)\n", stderr)
            return 1
        }
        let phases = Calibration.script(minutes: o.minutes)
        let total = phases.map(\.seconds).reduce(0, +)
        let dir = ProcessInfo.processInfo.environment["ZSQ_CALIBRATION_DIR"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/zipsqueal")
        let logURL = dir.appendingPathComponent("vad-calibration-\(stamp()).jsonl")
        // The scores are the point of a ten-minute run: if they can't be
        // written, say so and fail rather than print a summary of lost data.
        let out: FileHandle
        do {
            try FileManager.default.createDirectory(at: logURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard FileManager.default.createFile(atPath: logURL.path, contents: nil) else {
                throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: logURL.path])
            }
            out = try FileHandle(forWritingTo: logURL)
        } catch {
            fputs("vad-calibrate: can't create \(logURL.path): \(error)\n", stderr)
            return 1
        }
        defer { try? out.close() }
        var writeError: Error?
        func write(_ obj: some Encodable) {
            guard writeError == nil else { return }
            let enc = JSONEncoder()
            enc.outputFormatting = .sortedKeys
            do { try out.write(contentsOf: try enc.encode(obj) + Data("\n".utf8)) } catch { writeError = error }
        }

        // Where the audio comes from: the mic, live, or a file at once.
        // `next(n)` returns up to n new samples (fewer if none have arrived).
        let next: (Int) -> [Float]
        var stopMic: (() -> Void)?
        if let file = o.file {
            guard let all = try? TranscribeFile.load(file) else {
                fputs("vad-calibrate: can't read \(file)\n", stderr)
                return 1
            }
            var pos = 0
            next = { n in
                let end = min(all.count, pos + n)
                defer { pos = end }
                return pos < end ? Array(all[pos..<end]) : [] // a bounded slice, never the rest of the file
            }
            print("Scoring \(file) (\(all.count / 16000) s) as if it were the mic.")
        } else {
            guard micAllowed() else {
                fputs("""
                vad-calibrate: no Microphone permission. Allow it for the app you run this from
                (Terminal, or Zipsqueal.app) in System Settings > Privacy & Security > Microphone.\n
                """, stderr)
                return 2
            }
            let rec = Recorder()
            do { try rec.start() } catch {
                fputs("vad-calibrate: \(error)\n", stderr)
                return 1
            }
            var pending: [Float] = []
            next = { n in
                pending += rec.drain() // the recorder keeps nothing once drained
                let take = Array(pending.prefix(n))
                pending.removeFirst(take.count)
                return take
            }
            stopMic = { _ = rec.stop() }
            print("""
            Voice detector calibration: \(total / 60) min \(total % 60) s, \(phases.count) parts. Follow each prompt.
            Nothing is recorded to disk: each second is scored and dropped. Scores go to
            \(logURL.path)
            Press Ctrl-C to stop early (scores so far are kept).

            """)
        }

        var rows: [Calibration.Second] = []
        var t = 0
        let sr = Int(Recorder.sampleRate)
        for ph in phases {
            print("\n▶ \(ph.name.uppercased()) (\(ph.seconds) s): \(ph.instruction)")
            if o.file == nil { NSSound.beep() }
            for _ in 0..<ph.seconds {
                var chunk: [Float] = []
                let deadline = Date().addingTimeInterval(o.file == nil ? 3 : 0)
                repeat {
                    chunk += next(sr - chunk.count)
                    if chunk.count >= sr || o.file != nil { break }
                    Thread.sleep(forTimeInterval: 0.05)
                } while Date() < deadline
                guard !chunk.isEmpty else { break }
                // Each second from a fresh detector state: carrying state (or
                // overlapping the previous second) lets one second's speech
                // leak into the next, which would credit silence after a word.
                let voice = detector.probabilities(chunk).max() ?? 0
                let row = Calibration.Second.scored(t: t, phase: ph.name, samples: chunk, sampleRate: Recorder.sampleRate,
                                                    voice: voice, threshold: threshold)
                rows.append(row)
                write(row)
                if let writeError {
                    stopMic?()
                    fputs("\nvad-calibrate: writing \(logURL.path) failed: \(writeError). Stopped; free some space and run it again.\n", stderr)
                    return 1
                }
                let bar = String(repeating: "█", count: Int((voice * 20).rounded())).padding(toLength: 20, withPad: "·", startingAt: 0)
                print(String(format: "  %d:%02d  voice %.2f %@  rms %.4f%@", t / 60, t % 60, voice, bar, row.peakRMS,
                             row.passes ? "  ← would pass" : ""))
                t += 1
            }
        }
        stopMic?()

        let summary = Calibration.summarize(rows, phases: phases, threshold: threshold)
        print("\nSummary at voiceThreshold \(threshold) (per second; p50/p90/max voice, median rms; passing = the push-to-talk gate, voice-only = the detector alone):")
        for s in summary {
            let name = s.name.padding(toLength: 10, withPad: " ", startingAt: 0)
            print(String(format: "  %@ %@  voice %.2f / %.2f / %.2f  rms %.4f  passing %d of %d  (voice-only %d)",
                         name, s.speech ? "speech" : "quiet ", s.voiceP50, s.voiceP90, s.voiceMax, s.rmsP50, s.passing, s.seconds, s.voiceOnlyPassing))
        }
        print("")
        for line in Calibration.verdict(summary, threshold: threshold) { print("  " + line) }
        struct SummaryLine: Encodable { let summary: [String]; let threshold: Double }
        write(SummaryLine(summary: Calibration.verdict(summary, threshold: threshold), threshold: threshold))
        if writeError == nil {
            do { try out.synchronize() } catch { writeError = error }
        }
        if let writeError {
            fputs("vad-calibrate: writing \(logURL.path) failed: \(writeError). The summary above is all that's left.\n", stderr)
            return 1
        }
        print("\nScores: \(logURL.path) (no audio). Paste the summary above into the thread.")
        return 0
    }

    static func micAllowed() -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined:
            let sem = DispatchSemaphore(value: 0)
            var ok = false
            AVCaptureDevice.requestAccess(for: .audio) { ok = $0; sem.signal() }
            sem.wait()
            return ok
        default: return false
        }
    }

    static func stamp() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f.string(from: Date())
    }
}
