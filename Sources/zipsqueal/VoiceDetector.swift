import Foundation
import whisper
import ZipsquealCore

/// Silero voice activity detection through whisper.cpp's built-in VAD
/// (#33). Runs on the CPU in a few ms per second of audio. One context,
/// used from one queue.
final class VoiceDetector: @unchecked Sendable {
    private let ctx: OpaquePointer
    let modelPath: String
    private let queue = DispatchQueue(label: "zipsqueal.vad")

    /// Fetched by `scripts/fetch-model.sh silero`, next to the whisper model.
    static var defaultModelPath: String {
        if let p = ProcessInfo.processInfo.environment["ZSQ_VAD_MODEL"], !p.isEmpty { return p }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/zipsqueal/models/ggml-silero-v5.1.2.bin").path
    }

    init(modelPath: String = VoiceDetector.defaultModelPath) throws {
        guard FileManager.default.fileExists(atPath: modelPath) else { throw VoiceDetectorError.noModel(modelPath) }
        whisper_log_set({ _, _, _ in }, nil) // whisper.cpp logs every layer to stderr otherwise
        var p = whisper_vad_default_context_params()
        p.use_gpu = false // tiny model; the GPU is busy with whisper
        p.n_threads = 2
        guard let ctx = whisper_vad_init_from_file_with_params(modelPath, p) else {
            throw VoiceDetectorError.loadFailed(modelPath)
        }
        self.ctx = ctx
        self.modelPath = modelPath
    }

    deinit { whisper_vad_free(ctx) }

    /// Speech probability per frame (Silero frames are 32 ms at 16 kHz),
    /// from a fresh state. Empty on failure.
    func probabilities(_ samples: [Float]) -> [Float] {
        queue.sync {
            guard !samples.isEmpty else { return [] }
            let ok = samples.withUnsafeBufferPointer { whisper_vad_detect_speech(ctx, $0.baseAddress, Int32($0.count)) }
            guard ok else { return [] }
            let n = Int(whisper_vad_n_probs(ctx))
            guard n > 0, let p = whisper_vad_probs(ctx) else { return [] }
            return Array(UnsafeBufferPointer(start: p, count: n))
        }
    }

    /// Streaming (#31 hands-free): probabilities for the next chunk of a
    /// continuous stream, keeping the detector's state between calls. Call
    /// `resetStream()` when a session starts. Chunks should be whole
    /// 512-sample frames.
    func stream(_ chunk: [Float]) -> [Float] {
        queue.sync {
            guard !chunk.isEmpty else { return [] }
            let ok = chunk.withUnsafeBufferPointer { whisper_vad_detect_speech_no_reset(ctx, $0.baseAddress, Int32($0.count)) }
            guard ok else { return [] }
            let n = Int(whisper_vad_n_probs(ctx))
            guard n > 0, let p = whisper_vad_probs(ctx) else { return [] }
            return Array(UnsafeBufferPointer(start: p, count: n))
        }
    }

    func resetStream() { queue.sync { whisper_vad_reset_state(ctx) } }

    /// The recording's score for the push-to-talk gate. Nil if the
    /// detector failed, so the energy gate decides alone.
    func score(_ samples: [Float]) -> AudioGate.VoiceScore? {
        let probs = probabilities(samples)
        guard let maxP = probs.max() else { return nil }
        return AudioGate.VoiceScore(maxProb: maxP)
    }

    enum VoiceDetectorError: Error, CustomStringConvertible {
        case noModel(String), loadFailed(String)
        var description: String {
            switch self {
            case let .noModel(p): "no voice detector model at \(p); run scripts/fetch-model.sh silero"
            case let .loadFailed(p): "whisper.cpp could not load the voice detector \(p)"
            }
        }
    }
}
