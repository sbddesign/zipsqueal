import CoreGraphics

/// Whether the menu bar item sits behind the camera notch (#33 follow-up:
/// the owner's Z was at x 933-969 on a display whose notch spans 771-956;
/// macOS kept it "visible" but nobody could see or click it).
///
/// `left` / `right` are `NSScreen.auxiliaryTopLeftArea` / `auxiliaryTopRightArea`:
/// the visible menu bar strips on either side of the notch. Nil (both) means
/// the screen has no notch. Only the horizontal extent is compared: the
/// item's window and the strips can differ by a point vertically.
public enum NotchCheck {
    public static func isHidden(item: CGRect, left: CGRect?, right: CGRect?) -> Bool {
        guard left != nil || right != nil, item.width > 0 else { return false }
        let slack: CGFloat = 1
        func inside(_ a: CGRect?) -> Bool {
            guard let a else { return false }
            return item.minX >= a.minX - slack && item.maxX <= a.maxX + slack
        }
        return !inside(left) && !inside(right)
    }

    public enum Decision: Equatable, Sendable {
        case show
        /// Hidden, but a recording or command is in progress: check again later.
        case later
        case none
    }

    /// Whether to show the notice now. At most once per launch, and never
    /// again once it has been dismissed (any dismissal counts, #39 review).
    /// While zipsqueal is busy it waits instead of giving up for the launch.
    public static func decide(hidden: Bool, dismissed: Bool, shownThisLaunch: Bool, busy: Bool) -> Decision {
        guard hidden, !dismissed, !shownThisLaunch else { return .none }
        return busy ? .later : .show
    }

    public static let message = "The Z is hidden behind the notch."
    public static let detail = "Make room on the right of the menu bar, or say \u{201C}zipsqueal settings\u{201D}."
}
