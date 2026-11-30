import XCTest
@testable import ZipsquealCore

final class AppStatusTests: XCTestCase {
    let A = HotkeyBindings.Pair(command: try! HotkeySpec.parse("option+space"), dictation: try! HotkeySpec.parse("ctrl+option+d"))

    func testHotkeyFailureThenModelLoadsDoesNotSayReady() {
        // Review of 9160b47, order 1: hotkey occupied at launch, then the
        // model finishes loading with Accessibility granted.
        var s = AppStatus()
        s.axTrusted = true
        s.hotkeys = nil
        s.hotkeyError = "option+space is taken"
        s.modelLoaded = true
        XCTAssertFalse(s.statusLine.hasPrefix("Ready"))
        XCTAssertTrue(s.statusLine.contains("No hotkeys registered"))
        XCTAssertEqual(s.readout.state, .error)
        XCTAssertTrue(s.readout.text.contains("option+space is taken"))
    }

    func testSaveRestoresKeysBeforeModelLoadsThenNoStaleError() {
        // Order 2: a config save fixes the hotkeys while the model loads.
        var s = AppStatus()
        s.axTrusted = true
        s.hotkeys = nil
        s.hotkeyError = "option+space is taken"
        s.hotkeys = A          // the save registered a working pair
        s.hotkeyError = nil
        s.modelLoaded = true   // then loading finishes
        XCTAssertEqual(s.statusLine, "Ready: option+space commands, ctrl+option+d dictation")
        XCTAssertEqual(s.readout.state, .info)
        XCTAssertFalse(s.readout.text.contains("taken"))
    }

    func testConfigErrorClearsWhenFixed() {
        var s = AppStatus()
        s.axTrusted = true
        s.hotkeys = A
        s.modelLoaded = true
        s.configError = "config.json: 3:14 comands: unknown key"
        XCTAssertEqual(s.readout.state, .error)
        s.configError = nil
        XCTAssertEqual(s.readout.state, .info)
    }

    func testOrderOfOtherStates() {
        var s = AppStatus()
        s.hotkeys = A
        XCTAssertTrue(s.statusLine.hasPrefix("Accessibility not granted"))
        s.axTrusted = true
        XCTAssertEqual(s.statusLine, "Loading model…")
        s.modelError = "no model"
        XCTAssertEqual(s.statusLine, "Model: no model")
    }
}
