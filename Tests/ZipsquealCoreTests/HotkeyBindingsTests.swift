import XCTest
@testable import ZipsquealCore

final class HotkeyBindingsTests: XCTestCase {
    let A = HotkeyBindings.Pair(command: try! HotkeySpec.parse("option+space"), dictation: try! HotkeySpec.parse("ctrl+option+d"))
    let B = HotkeyBindings.Pair(command: try! HotkeySpec.parse("cmd+shift+f5"), dictation: try! HotkeySpec.parse("ctrl+option+d"))

    func testReloadWhileIdleAppliesNow() {
        var b = HotkeyBindings(registered: A)
        XCTAssertEqual(b.reload(desired: B, keyHeld: false), .apply(B))
        b.didRegister(B)
        XCTAssertEqual(b.reload(desired: B, keyHeld: false), .keep)
        XCTAssertEqual(b.reload(desired: A, keyHeld: false), .apply(A))
        // A failed apply (rollback): registered stays B, so A is still wanted.
        XCTAssertEqual(b.reload(desired: A, keyHeld: false), .apply(A))
    }

    func testReloadWhileHeldIsAppliedOnRelease() {
        var b = HotkeyBindings(registered: A)
        XCTAssertEqual(b.reload(desired: B, keyHeld: true), .deferred(B))
        XCTAssertEqual(b.released(), B)
        XCTAssertNil(b.released(), "applied once")
    }

    func testChangeThenRestoreDuringOneHoldLeavesTheOriginal() {
        // Review of 945937e: hold A, save B, save A again, release.
        var b = HotkeyBindings(registered: A)
        XCTAssertEqual(b.reload(desired: B, keyHeld: true), .deferred(B))
        XCTAssertEqual(b.reload(desired: A, keyHeld: true), .keep)
        XCTAssertNil(b.pending)
        XCTAssertNil(b.released(), "the file says A again: nothing to register")
    }

    func testLatestSaveWinsDuringOneHold() {
        let C = HotkeyBindings.Pair(command: try! HotkeySpec.parse("cmd+shift+f6"), dictation: A.dictation)
        var b = HotkeyBindings(registered: A)
        _ = b.reload(desired: B, keyHeld: true)
        _ = b.reload(desired: C, keyHeld: true)
        XCTAssertEqual(b.released(), C)
    }

    func testIdleReloadClearsAStalePending() {
        var b = HotkeyBindings(registered: A)
        _ = b.reload(desired: B, keyHeld: true)
        XCTAssertEqual(b.reload(desired: A, keyHeld: false), .keep)
        XCTAssertNil(b.released())
    }

    func testAfterAFailedRollbackAnyValidSaveRetries() {
        // #14: new pair B and the rollback to A both failed; nothing is registered.
        var b = HotkeyBindings(registered: A)
        XCTAssertEqual(b.reload(desired: B, keyHeld: false), .apply(B))
        b.didRegister(nil)
        XCTAssertNil(b.registered)
        // Saving A again (what was registered before) must try to register it.
        XCTAssertEqual(b.reload(desired: A, keyHeld: false), .apply(A))
        XCTAssertEqual(b.reload(desired: B, keyHeld: false), .apply(B))
        // And while a key is held (it can't be ours, but the rule is the same), it's deferred.
        XCTAssertEqual(b.reload(desired: A, keyHeld: true), .deferred(A))
        XCTAssertEqual(b.released(), A)
    }

    func testStartingWithNothingRegistered() {
        var b = HotkeyBindings(registered: nil)
        XCTAssertEqual(b.reload(desired: A, keyHeld: false), .apply(A))
        b.didRegister(A)
        XCTAssertEqual(b.reload(desired: A, keyHeld: false), .keep)
    }
}
