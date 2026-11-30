import AVFoundation

/// Records the default input while the hotkey is held and returns 16 kHz
/// mono Float32 samples, which is what whisper.cpp wants. The engine runs
/// only while recording, so the mic indicator is on only while you talk.
final class Recorder: @unchecked Sendable {
    static let sampleRate = 16_000.0

    // A new engine per utterance: a reused one keeps the input format of the
    // device it first saw, and installTap throws if the default input
    // changed since (AirPods connected, etc.).
    private var engine = AVAudioEngine()
    private let lock = NSLock()
    private var samples: [Float] = []
    private var converter: AVAudioConverter?
    private var startedAt: DispatchTime?
    private var _firstBufferMs: Double?
    /// Key press (`start`) to the first converted buffer: mic warm-up cost.
    var firstBufferMs: Double? { lock.withLock { _firstBufferMs } }

    private let outFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Recorder.sampleRate,
                                          channels: 1, interleaved: false)!

    func start() throws {
        lock.withLock {
            samples.removeAll(keepingCapacity: true)
            _firstBufferMs = nil
            startedAt = .now()
        }
        engine = AVAudioEngine()
        let input = engine.inputNode
        let inFormat = input.outputFormat(forBus: 0)
        guard inFormat.sampleRate > 0 else { throw RecorderError.noInput }
        converter = AVAudioConverter(from: inFormat, to: outFormat)
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: inFormat) { [weak self] buf, _ in
            self?.append(buf)
        }
        engine.prepare()
        try engine.start()
    }

    /// Everything recorded since the last drain, removed from the recorder
    /// (for `vad-calibrate`, which scores the mic second by second and must
    /// not keep ten minutes of audio).
    func drain() -> [Float] {
        lock.withLock {
            let out = samples
            samples.removeAll(keepingCapacity: true)
            return out
        }
    }

    /// Stops and returns everything recorded since `start`.
    func stop() -> [Float] {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        return lock.withLock { samples }
    }

    private func append(_ buf: AVAudioPCMBuffer) {
        guard let converter else { return }
        let ratio = outFormat.sampleRate / buf.format.sampleRate
        let cap = AVAudioFrameCount(Double(buf.frameLength) * ratio) + 32
        guard let out = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: cap) else { return }
        var fed = false
        var err: NSError?
        converter.convert(to: out, error: &err) { _, status in
            if fed {
                status.pointee = .noDataNow
                return nil
            }
            fed = true
            status.pointee = .haveData
            return buf
        }
        guard err == nil, let ch = out.floatChannelData?[0] else { return }
        let chunk = UnsafeBufferPointer(start: ch, count: Int(out.frameLength))
        lock.withLock {
            if _firstBufferMs == nil, let s = startedAt {
                _firstBufferMs = Double(DispatchTime.now().uptimeNanoseconds - s.uptimeNanoseconds) / 1e6
            }
            samples.append(contentsOf: chunk)
        }
    }

    enum RecorderError: Error, CustomStringConvertible {
        case noInput
        var description: String { "no audio input device (or Microphone permission denied)" }
    }
}
