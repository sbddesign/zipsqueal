import Foundation
import whisper

/// whisper.cpp, in process, on this Mac. One context, used from one queue.
final class Transcriber: @unchecked Sendable {
    private let ctx: OpaquePointer
    let modelPath: String
    private let queue = DispatchQueue(label: "zipsqueal.whisper")

    static var defaultModelPath: String {
        if let p = ProcessInfo.processInfo.environment["ZSQ_MODEL"], !p.isEmpty { return p }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/zipsqueal/models/ggml-base.en.bin").path
    }

    init(modelPath: String = Transcriber.defaultModelPath) throws {
        guard FileManager.default.fileExists(atPath: modelPath) else {
            throw TranscriberError.noModel(modelPath)
        }
        whisper_log_set({ _, _, _ in }, nil) // whisper logs every layer to stderr otherwise
        var cparams = whisper_context_default_params()
        cparams.use_gpu = true
        guard let ctx = whisper_init_from_file_with_params(modelPath, cparams) else {
            throw TranscriberError.loadFailed(modelPath)
        }
        self.ctx = ctx
        self.modelPath = modelPath
    }

    deinit { whisper_free(ctx) }

    /// Blocking. `prompt` biases the decoder toward on-screen names.
    func transcribe(_ samples: [Float], prompt: String?) -> String {
        queue.sync {
            var p = whisper_full_default_params(WHISPER_SAMPLING_GREEDY)
            p.n_threads = Int32(min(8, max(1, ProcessInfo.processInfo.activeProcessorCount - 2)))
            p.print_progress = false
            p.print_realtime = false
            p.print_special = false
            p.print_timestamps = false
            p.no_timestamps = true
            p.single_segment = true
            p.suppress_blank = true
            p.translate = false

            let lang = strdup("en")
            let cprompt = prompt.map { strdup($0) } ?? nil
            defer {
                free(lang)
                free(cprompt)
            }
            p.language = UnsafePointer(lang)
            p.initial_prompt = UnsafePointer(cprompt)

            // whisper needs at least 1 s of audio; pad short commands with silence.
            var audio = samples
            let minSamples = Int(Recorder.sampleRate * 1.05)
            if audio.count < minSamples { audio += [Float](repeating: 0, count: minSamples - audio.count) }

            let rc = audio.withUnsafeBufferPointer { whisper_full(ctx, p, $0.baseAddress, Int32($0.count)) }
            guard rc == 0 else { return "" }
            var text = ""
            for i in 0..<whisper_full_n_segments(ctx) {
                if let c = whisper_full_get_segment_text(ctx, i) { text += String(cString: c) }
            }
            return text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    enum TranscriberError: Error, CustomStringConvertible {
        case noModel(String), loadFailed(String)
        var description: String {
            switch self {
            case let .noModel(p): "no model at \(p); run scripts/fetch-model.sh"
            case let .loadFailed(p): "whisper could not load \(p)"
            }
        }
    }
}
