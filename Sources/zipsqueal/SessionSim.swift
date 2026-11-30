import Foundation
import ZipsquealCore

/// `zipsqueal session-sim <audio-file> [--chunk-ms 100]` (#31): runs a
/// recording through the hands-free pipeline as if it were the mic (streamed
/// voice detector, `HandsFreeEngine`, whisper, `HandsFreeSession`) and
/// prints what each phrase would do. Acts on nothing.
enum SessionSim {
    static func run(path: String, chunkMs: Int) -> Int32 {
        do {
            // A second of silence after the recording, so its last phrase ends.
            let all = try TranscribeFile.load(path) + [Float](repeating: 0, count: 16_000)
            let detector = try VoiceDetector()
            let tr = try Transcriber()
            let cfg = (try? ConfigStore().load().get()) ?? Config.defaults
            var segSettings = PhraseSegmenter.Settings()
            segSettings.threshold = Float(cfg.voiceThreshold > 0 ? cfg.voiceThreshold : Config.defaultVoiceThreshold)
            var engine = HandsFreeEngine(segmenter: segSettings)
            var policy = HandsFreeSession()
            let grammar = CommandGrammar(config: cfg)
            let prompt = vocabularyPrompt(appNames: AXDump.testApps.map(\.name), extra: cfg.vocabulary)
            detector.resetStream()
            let f = PhraseSegmenter.frameSamples
            var heldCmd: (Command, String)?
            func secs() -> String { String(format: "%6.2fs", Double(engine.frame * f) / 16000) }
            var pending: [Float] = []
            var i = 0
            let step = max(1, chunkMs * 16)
            while i < all.count {
                let n = min(step, all.count - i)
                pending += all[i..<(i + n)]
                i += n
                let whole = pending.count / f * f
                guard whole > 0 else { continue }
                let chunk = Array(pending.prefix(whole)); pending.removeFirst(whole)
                for p in detector.stream(chunk) {
                    for e in engine.feed(p) {
                        switch e {
                        case .speechStart: break
                        case let .phrase(start, end, merged):
                            let a = Array(all[min(all.count, start * f)..<min(all.count, end * f)])
                            let t0 = DispatchTime.now()
                            let usePrompt = !merged && Double(a.count) / 16 <= 1800
                            let text = tr.transcribe(a, prompt: usePrompt ? prompt : nil)
                            let d: HandsFreeSession.Decision = merged
                                ? policy.mergedDictation(CommandParser.dictation(text))
                                : policy.decide(text: text, command: grammar.parse(text), dictation: CommandParser.dictation(text))
                            if case let .hold(c) = d { heldCmd = (c, text); engine.hold(start: start) }
                            print("\(secs())  \"\(text)\" -> \(d)  (\(Int(ms(since: t0))) ms)")
                        case .releaseHold:
                            if let (c, text) = heldCmd { print("\(secs())  \"\(text)\" -> \(policy.releaseHold(c))") }
                            heldCmd = nil
                        case .idle:
                            print("\(secs())  session ends: 20 s of silence")
                            return 0
                        }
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
