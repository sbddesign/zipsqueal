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

    /// The notice, and whether to show it: at most once per launch, never
    /// after the person chose "Don't show again".
    public static func shouldNotify(hidden: Bool, shownThisLaunch: Bool, suppressed: Bool) -> Bool {
        hidden && !shownThisLaunch && !suppressed
    }

    public static let message = "The Z is hidden behind the notch."
    public static let detail = "Make room on the right of the menu bar, or say \u{201C}zipsqueal settings\u{201D}."
}
