import XCTest
@testable import ZipsquealCore

final class CalibrationTests: XCTestCase {
    func testScriptIsTenMinutesInFivePhases() {
        let s = Calibration.script()
        XCTAssertEqual(s.map(\.name), ["commands", "typing", "dictation", "silence", "room"])
        XCTAssertEqual(s.map(\.seconds).reduce(0, +), 600)
        XCTAssertEqual(s.filter(\.speech).map(\.name), ["commands", "dictation"])
        XCTAssertEqual(Calibration.script(minutes: 0.1).map(\.seconds), [5, 5, 5, 5, 5], "short test runs keep a floor")
    }

    private func sec(_ t: Int, _ phase: String, _ voice: Float, _ rms: Float, threshold: Double = 0.5) -> Calibration.Second {
        // A 1 s block at that peak RMS, scored through the real gate.
        let samples = (0..<16_000).map { rms * 1.4142 * sin(Float($0) * 2 * .pi * 220 / 16_000) }
        return .scored(t: t, phase: phase, samples: samples, sampleRate: 16_000, voice: voice, threshold: threshold)
    }

    func testSummaryAndVerdict() {
        let phases = [Calibration.Phase(name: "commands", instruction: "", speech: true, seconds: 4),
                      Calibration.Phase(name: "typing", instruction: "", speech: false, seconds: 4)]
        let rows = [sec(0, "commands", 0.99, 0.009), sec(1, "commands", 0.02, 0.001), // a pause
                    sec(2, "commands", 0.97, 0.008), sec(3, "commands", 0.95, 0.007),
                    sec(4, "typing", 0.03, 0.035), sec(5, "typing", 0.61, 0.040),
                    sec(6, "typing", 0.04, 0.030), sec(7, "typing", 0.02, 0.002)]
        let s = Calibration.summarize(rows, phases: phases, threshold: 0.5)
        XCTAssertEqual(s[0].passing, 3)
        XCTAssertEqual(s[0].spoken, 3)
        XCTAssertEqual(s[0].spokenPassing, 3)
        XCTAssertEqual(s[0].voiceMax, 0.99)
        XCTAssertEqual(s[1].passing, 1)
        XCTAssertEqual(s[1].loudEnough, 3, "typing is loud enough for the volume check")
        let v = Calibration.verdict(s, threshold: 0.5)
        XCTAssertTrue(v[0].hasPrefix("commands: all 3 s you spoke in would pass"), v[0])
        XCTAssertTrue(v[1].contains("1 of 4 s (25%) would pass the gate"), v[1])
    }

    // #35 review: threshold 0 turns off only the detector; silence still
    // fails the volume check and must not be reported as passing.
    func testThresholdZeroStillAppliesTheVolumeCheck() {
        let phases = [Calibration.Phase(name: "silence", instruction: "", speech: false, seconds: 3)]
        let rows = (0..<3).map { sec($0, "silence", 0.01, 0, threshold: 0) }
        XCTAssertTrue(rows.allSatisfy { !$0.passes })
        let s = Calibration.summarize(rows, phases: phases, threshold: 0)
        XCTAssertEqual(s[0].passing, 0)
        XCTAssertEqual(s[0].voiceOnlyPassing, 3, "the voice-only count is separate and labelled")
        XCTAssertTrue(Calibration.verdict(s, threshold: 0)[0].hasPrefix("silence: no second would pass the gate"))
    }

    func testQuietSpeechDroppedByTheVolumeCheckIsCalledOut() {
        let phases = [Calibration.Phase(name: "commands", instruction: "", speech: true, seconds: 3)]
        // The detector hears speech, but it's under AudioGate.minPeakRMS.
        let rows = (0..<3).map { sec($0, "commands", 0.98, 0.002) }
        let s = Calibration.summarize(rows, phases: phases, threshold: 0.5)
        XCTAssertEqual([s[0].spoken, s[0].spokenPassing], [3, 0])
        XCTAssertTrue(Calibration.verdict(s, threshold: 0.5)[0].contains("3 of 3 s you spoke in would be dropped"))
        // And speech the detector barely hears.
        let faint = (0..<3).map { sec($0, "commands", 0.2, 0.009) }
        XCTAssertTrue(Calibration.verdict(Calibration.summarize(faint, phases: phases, threshold: 0.5), threshold: 0.5)[0].contains("little speech detected"))
    }

    func testEmptyPhasesAreLeftOut() {
        XCTAssertTrue(Calibration.summarize([], phases: Calibration.script(), threshold: 0.5).isEmpty)
        XCTAssertEqual(Calibration.percentile([], 0.5), 0)
    }
}

final class CalibrationDisplayTests: XCTestCase {
    let script = Calibration.script()

    func testBannerSaysWhatToDo() {
        let b = CalibrationDisplay.banner(script[1], index: 1, of: 5)
        XCTAssertTrue(b.contains("PART 2 OF 5: TYPING"))
        XCTAssertTrue(b.contains("2:00"))
        XCTAssertTrue(b.contains("Don't speak"))
    }

    func testSuggestionsRotateOnlyInCommands() {
        XCTAssertEqual(CalibrationDisplay.suggestion(phase: "commands", elapsed: 0), "next")
        XCTAssertEqual(CalibrationDisplay.suggestion(phase: "commands", elapsed: 4), "next")
        XCTAssertEqual(CalibrationDisplay.suggestion(phase: "commands", elapsed: 5), "select issues")
        XCTAssertEqual(CalibrationDisplay.suggestion(phase: "commands", elapsed: 5 * 12), "next", "wraps")
        XCTAssertNil(CalibrationDisplay.suggestion(phase: "typing", elapsed: 5))
    }

    // #45 review: piped or logged runs, mic or file, get every second's row.
    func testOutputModeChoice() {
        XCTAssertEqual(CalibrationDisplay.output(verbose: false, stdoutIsTerminal: true), .liveLine)
        XCTAssertEqual(CalibrationDisplay.output(verbose: false, stdoutIsTerminal: false), .rows, "| tee")
        XCTAssertEqual(CalibrationDisplay.output(verbose: true, stdoutIsTerminal: true), .rows)
    }

    func testFitHonoursAnyWidth() {
        let line = String(repeating: "x", count: 100)
        XCTAssertEqual(CalibrationDisplay.fit(line, columns: 40).count, 39)
        XCTAssertEqual(CalibrationDisplay.fit(line, columns: 12).count, 11, "narrow terminals are honoured")
        XCTAssertEqual(CalibrationDisplay.fit(line, columns: 1).count, 1)
        XCTAssertEqual(CalibrationDisplay.fit(line, columns: 0), line, "unknown width")
    }

    func testStatusLine() {
        let s = CalibrationDisplay.status(script[0], elapsed: 18, voice: 0.97, passes: true)
        XCTAssertTrue(s.contains("COMMANDS  1:42 left"), s)
        XCTAssertTrue(s.contains("say: \u{201C}previous\u{201D}"), s)
        XCTAssertTrue(s.hasSuffix(" heard"), s)
        let q = CalibrationDisplay.status(script[3], elapsed: 120, voice: nil, passes: nil)
        XCTAssertTrue(q.contains("SILENCE  0:00 left  ·  stay quiet"), q)
    }
}
