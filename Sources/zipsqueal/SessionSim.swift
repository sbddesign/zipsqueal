import Foundation
import ZipsquealCore

/// `zipsqueal session-sim <audio-file>` (#31): runs a recording through the
/// hands-free pipeline as if it were the mic (streamed voice detector,
/// segmenter, whisper, hold-and-merge) and prints what each phrase would
/// do. Acts on nothing.
enum SessionSim {
    static func run(path: String) -> Int32 {
        do {
            // A second of silence after the recording, so its last phrase ends.
            let all = try TranscribeFile.load(path) + [Float](repeating: 0, count: 16_000)
            let detector = try VoiceDetector()
            let tr = try Transcriber()
            let cfg = (try? ConfigStore().load().get()) ?? Config.defaults
            var seg = PhraseSegmenter()
            seg.settings.threshold = Float(cfg.voiceThreshold > 0 ? cfg.voiceThreshold : Config.defaultVoiceThreshold)
            var policy = HandsFreeSession()
            let grammar = CommandGrammar(config: cfg)
            let prompt = vocabularyPrompt(appNames: AXDump.testApps.map(\.name), extra: cfg.vocabulary)
            detector.resetStream()
            let f = PhraseSegmenter.frameSamples
            var held: (cmd: Command, start: Int, deadline: Int, text: String)?
            var merging = false
            func audio(_ a: Int, _ b: Int) -> [Float] { Array(all[min(all.count, a * f)..<min(all.count, b * f)]) }
            func show(_ t: Double, _ text: String, _ d: HandsFreeSession.Decision, _ ms: Double) {
                print(String(format: "%6.2fs  %-40@ -> %@  (%.0f ms)", t, "\"\(text)\"" as NSString, "\(d)", ms))
            }
            var i = 0
            // 0.1 s chunks, like the app's pump (3 frames + leftover).
            var pending: [Float] = []
            while i < all.count || !pending.isEmpty {
                let n = min(1600, all.count - i)
                pending += all[i..<(i + n)]
                i += n
                let whole = pending.count / f * f
                if whole == 0 { if i >= all.count { break } else { continue } }
                let chunk = Array(pending.prefix(whole)); pending.removeFirst(whole)
                for p in detector.stream(chunk) {
                    switch seg.feed(p) {
                    case .speechStart?: if held != nil { merging = true }
                    case let .phrase(start, end)?:
                        let from = merging ? held!.start : start
                        let a = audio(from, end)
                        let t0 = DispatchTime.now()
                        let usePrompt = !merging && Double(a.count) / 16 <= 1800
                        let text = tr.transcribe(a, prompt: usePrompt ? prompt : nil)
                        let d: HandsFreeSession.Decision = merging
                            ? policy.mergedDictation(CommandParser.dictation(text))
                            : policy.decide(text: text, command: grammar.parse(text), dictation: CommandParser.dictation(text))
                        merging = false; held = nil
                        if case let .hold(c) = d {
                            held = (c, start, seg.frame + (policy.settings.holdMs - seg.settings.endSilenceMs) / PhraseSegmenter.frameMs, text)
                        }
                        show(Double(end * f) / 16000, text, d, ms(since: t0))
                    case nil: break
                    }
                    if let h = held, !merging, seg.frame >= h.deadline {
                        show(Double(seg.frame * f) / 16000, h.text, policy.releaseHold(h.cmd), 0)
                        held = nil
                    }
                    if !seg.inSpeech, held == nil, seg.idleMs >= policy.settings.idleTimeoutMs {
                        print(String(format: "%6.2fs  session ends: 20 s of silence", Double(seg.frame * f) / 16000))
                        return 0
                    }
                }
            }
            return 0
        } catch {
            FileHandle.standardError.write(Data("session-sim: \(error)\n".utf8))
            return 1
        }
    }
}
