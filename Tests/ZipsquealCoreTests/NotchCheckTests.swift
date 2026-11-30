import XCTest
@testable import ZipsquealCore

final class NotchCheckTests: XCTestCase {
    // The owner's MacBook Pro 14/16: strips from NSScreen, item frames measured.
    let left = CGRect(x: 0, y: 1085, width: 771, height: 32)
    let right = CGRect(x: 956, y: 1085, width: 772, height: 32)

    func testOwnersHiddenZ() {
        // AX read 36x24 at x 933: straddles the notch's right edge.
        XCTAssertTrue(NotchCheck.isHidden(item: CGRect(x: 933, y: 1088, width: 36, height: 24), left: left, right: right))
        // A test item placed fully under the notch.
        XCTAssertTrue(NotchCheck.isHidden(item: CGRect(x: 832, y: 1084, width: 32, height: 33), left: left, right: right))
    }

    func testVisibleItems() {
        XCTAssertFalse(NotchCheck.isHidden(item: CGRect(x: 1400, y: 1084, width: 36, height: 33), left: left, right: right))
        XCTAssertFalse(NotchCheck.isHidden(item: CGRect(x: 956, y: 1084, width: 36, height: 33), left: left, right: right), "flush with the notch")
        XCTAssertFalse(NotchCheck.isHidden(item: CGRect(x: 600, y: 1084, width: 36, height: 33), left: left, right: right))
    }

    func testNoNotchOrNoFrame() {
        XCTAssertFalse(NotchCheck.isHidden(item: CGRect(x: 832, y: 0, width: 32, height: 24), left: nil, right: nil))
        XCTAssertFalse(NotchCheck.isHidden(item: .zero, left: left, right: right), "no frame yet is not hidden")
    }

    func testNotifyOncePerLaunchUnlessSuppressed() {
        XCTAssertTrue(NotchCheck.shouldNotify(hidden: true, shownThisLaunch: false, suppressed: false))
        XCTAssertFalse(NotchCheck.shouldNotify(hidden: true, shownThisLaunch: true, suppressed: false))
        XCTAssertFalse(NotchCheck.shouldNotify(hidden: true, shownThisLaunch: false, suppressed: true))
        XCTAssertFalse(NotchCheck.shouldNotify(hidden: false, shownThisLaunch: false, suppressed: false))
    }
}
