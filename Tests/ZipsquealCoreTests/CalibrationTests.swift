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

    func testSummaryAndVerdict() {
        let phases = [Calibration.Phase(name: "commands", instruction: "", speech: true, seconds: 4),
                      Calibration.Phase(name: "typing", instruction: "", speech: false, seconds: 4)]
        let rows: [Calibration.Second] = [
            .init(t: 0, phase: "commands", voice: 0.99, peakRMS: 0.009),
            .init(t: 1, phase: "commands", voice: 0.02, peakRMS: 0.001), // a pause
            .init(t: 2, phase: "commands", voice: 0.97, peakRMS: 0.008),
            .init(t: 3, phase: "commands", voice: 0.95, peakRMS: 0.007),
            .init(t: 4, phase: "typing", voice: 0.03, peakRMS: 0.035),
            .init(t: 5, phase: "typing", voice: 0.61, peakRMS: 0.040),
            .init(t: 6, phase: "typing", voice: 0.04, peakRMS: 0.030),
            .init(t: 7, phase: "typing", voice: 0.02, peakRMS: 0.002),
        ]
        let s = Calibration.summarize(rows, phases: phases, threshold: 0.5)
        XCTAssertEqual(s[0].passing, 3)
        XCTAssertEqual(s[0].voiceMax, 0.99)
        XCTAssertEqual(s[1].passing, 1)
        XCTAssertEqual(s[1].loudEnough, 3, "typing is loud enough for the volume check")
        let v = Calibration.verdict(s, threshold: 0.5)
        XCTAssertTrue(v[0].hasPrefix("commands: speech clears 0.5"), v[0])
        XCTAssertTrue(v[1].contains("1 of 4 s (25%)"), v[1])
        // A quiet speaker: p90 under the threshold is called out.
        let quiet = rows.map { var r = $0; if r.phase == "commands" { r.voice = 0.3 }; return r }
        XCTAssertTrue(Calibration.verdict(Calibration.summarize(quiet, phases: phases, threshold: 0.5), threshold: 0.5)[0].contains("lower voiceThreshold"))
    }

    func testEmptyPhasesAreLeftOut() {
        XCTAssertTrue(Calibration.summarize([], phases: Calibration.script(), threshold: 0.5).isEmpty)
        XCTAssertEqual(Calibration.percentile([], 0.5), 0)
    }
}
