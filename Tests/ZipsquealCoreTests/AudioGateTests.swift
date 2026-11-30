import XCTest
@testable import ZipsquealCore

final class AudioGateTests: XCTestCase {
    let rate = 16_000.0

    private func tone(_ seconds: Double, amplitude: Float) -> [Float] {
        (0..<Int(rate * seconds)).map { amplitude * sin(Float($0) * 2 * .pi * 220 / Float(rate)) }
    }

    func testTooShort() {
        // Run 1: invented text came from 0, 85, 187 and 289 ms of audio.
        for ms in [0.0, 0.085, 0.187, 0.289] {
            XCTAssertEqual(AudioGate.check(tone(ms, amplitude: 0.3), sampleRate: rate), .tooShort, "\(ms)")
        }
    }

    func testSilenceAndRoomNoiseAreTooQuiet() {
        XCTAssertEqual(AudioGate.check([Float](repeating: 0, count: 16_000), sampleRate: rate), .tooQuiet)
        XCTAssertEqual(AudioGate.check(tone(1.0, amplitude: 0.002), sampleRate: rate), .tooQuiet)
    }

    func testSpeechLevelPasses() {
        XCTAssertEqual(AudioGate.check(tone(1.0, amplitude: 0.05), sampleRate: rate), .speech)
    }

    func testOneShortBurstInSilenceIsEnough() {
        // A quiet room with one spoken word: the loudest window decides.
        var s = [Float](repeating: 0, count: 32_000)
        let word = tone(0.25, amplitude: 0.05)
        s.replaceSubrange(10_000..<(10_000 + word.count), with: word)
        XCTAssertEqual(AudioGate.check(s, sampleRate: rate), .speech)
    }

    func testPeakRMSOfSine() {
        // RMS of a sine is amplitude / sqrt(2).
        XCTAssertEqual(AudioGate.peakRMS(tone(0.5, amplitude: 0.1), sampleRate: rate), 0.0707, accuracy: 0.002)
        XCTAssertEqual(AudioGate.peakRMS([], sampleRate: rate), 0)
    }

    // #33: the voice detector runs after the volume check.
    func testVoiceDetectorGate() {
        let loud = tone(1.0, amplitude: 0.05)
        let speech = AudioGate.VoiceScore(maxProb: 0.99), typing = AudioGate.VoiceScore(maxProb: 0.03)
        XCTAssertEqual(AudioGate.check(loud, sampleRate: rate, voice: speech, threshold: 0.5), .speech)
        XCTAssertEqual(AudioGate.check(loud, sampleRate: rate, voice: typing, threshold: 0.5), .noSpeech)
        XCTAssertEqual(AudioGate.check(loud, sampleRate: rate, voice: .init(maxProb: 0.5), threshold: 0.5), .speech, "at the threshold passes")
        // No detector, or threshold 0: the volume check decides alone.
        XCTAssertEqual(AudioGate.check(loud, sampleRate: rate, voice: nil, threshold: 0.5), .speech)
        XCTAssertEqual(AudioGate.check(loud, sampleRate: rate, voice: typing, threshold: 0), .speech)
        // Volume verdicts win: a short or silent clip never reaches the detector's verdict.
        XCTAssertEqual(AudioGate.check(tone(0.1, amplitude: 0.3), sampleRate: rate, voice: speech, threshold: 0.5), .tooShort)
        XCTAssertEqual(AudioGate.check([Float](repeating: 0, count: 16_000), sampleRate: rate, voice: speech, threshold: 0.5), .tooQuiet)
    }

    // #35 review: rejected audio never reaches whisper; the detector runs
    // only on audio the volume check passed.
    func testScreenCallsWhisperOnlyForAcceptedAudio() {
        func run(_ samples: [Float], voice: Float?, threshold: Double = 0.5) -> (AudioGate.Screened, scores: Int, whisper: Int) {
            var scores = 0, whisper = 0
            let out = AudioGate.screen(samples, sampleRate: rate, threshold: threshold,
                                       score: voice.map { v in { scores += 1; return AudioGate.VoiceScore(maxProb: v) } },
                                       transcribe: { whisper += 1; return "next" })
            return (out, scores, whisper)
        }
        let loud = tone(1.0, amplitude: 0.05)

        let speech = run(loud, voice: 0.99)
        XCTAssertEqual(speech.0, .init(verdict: .speech, voice: .init(maxProb: 0.99), text: "next"))
        XCTAssertEqual([speech.scores, speech.whisper], [1, 1])

        let typing = run(loud, voice: 0.03)
        XCTAssertEqual(typing.0, .init(verdict: .noSpeech, voice: .init(maxProb: 0.03), text: nil), "reason and score kept")
        XCTAssertEqual([typing.scores, typing.whisper], [1, 0])

        let quiet = run([Float](repeating: 0, count: 16_000), voice: 0.99)
        XCTAssertEqual(quiet.0.verdict, .tooQuiet)
        XCTAssertEqual([quiet.scores, quiet.whisper], [0, 0], "volume rejects before the detector or whisper")

        let short = run(tone(0.1, amplitude: 0.3), voice: 0.99)
        XCTAssertEqual(short.0.verdict, .tooShort)
        XCTAssertEqual([short.scores, short.whisper], [0, 0])

        // No detector, or threshold 0: volume alone, whisper once, detector never.
        let none = run(loud, voice: nil)
        XCTAssertEqual([none.scores, none.whisper], [0, 1])
        let off = run(loud, voice: 0.03, threshold: 0)
        XCTAssertEqual(off.0.verdict, .speech)
        XCTAssertEqual([off.scores, off.whisper], [0, 1])
    }
}
