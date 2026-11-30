import AppKit
import ZipsquealCore

/// "About Zipsqueal": the standard macOS About panel with the app icon,
/// the version bundle.sh wrote into Info.plist, a one-line description,
/// the licence and the repository.
enum About {
    static func show() {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = Readout.versionLine(short: info["CFBundleShortVersionString"] as? String,
                                          build: info["CFBundleVersion"] as? String)

        let body = NSMutableParagraphStyle()
        body.alignment = .center
        body.paragraphSpacing = 6
        let small = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        let credits = NSMutableAttributedString(
            string: "Local voice control for macOS. Hold a key, say a command, let go. Nothing leaves this Mac.\n",
            attributes: [.font: small, .foregroundColor: NSColor.labelColor, .paragraphStyle: body])
        credits.append(NSAttributedString(
            string: "MIT License\n",
            attributes: [.font: small, .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: body]))
        // The URL lives in Info.plist (bundle.sh), not in the sources:
        // clicking it opens the browser; the app itself never connects.
        if let repo = info["ZSQRepositoryURL"] as? String, let url = URL(string: repo) {
            let shown = repo.split(separator: "/", omittingEmptySubsequences: true).dropFirst().joined(separator: "/")
            credits.append(NSAttributedString(
                string: shown,
                attributes: [.font: small, .link: url, .paragraphStyle: body]))
        }

        var options: [NSApplication.AboutPanelOptionKey: Any] = [
            .applicationName: "Zipsqueal",
            .applicationVersion: version,
            .version: "", // already in applicationVersion; don't repeat the build number
            .credits: credits,
        ]
        // Unbundled runs have no AppIcon.icns; the panel would show a
        // generic icon, so use the menu bar mark instead.
        if Bundle.main.path(forResource: "AppIcon", ofType: "icns") == nil, let mark = MenuBarIcon.image() {
            options[.applicationIcon] = mark
        }
        // A menu bar app is never active; without this the panel opens
        // behind the front app.
        let before = Set(NSApp.windows.map(ObjectIdentifier.init))
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: options)
        // When it closes, give focus back to the app you were using.
        // Otherwise zipsqueal stays frontmost with no window, and the next
        // command would act on zipsqueal itself.
        guard closeObserver == nil,
              let panel = NSApp.windows.first(where: { !before.contains(ObjectIdentifier($0)) }) ?? NSApp.keyWindow
        else { return }
        closeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: panel, queue: .main
        ) { _ in
            if let o = closeObserver { NotificationCenter.default.removeObserver(o) }
            closeObserver = nil
            DispatchQueue.main.async { NSApp.hide(nil) }
        }
    }

    private static var closeObserver: NSObjectProtocol?
}

/// The menu bar mark (assets/menubar.pdf, copied into the bundle by
/// bundle.sh). A template image, so macOS tints it for light and dark menu
/// bars. nil when running unbundled; the menu bar then falls back to text.
enum MenuBarIcon {
    static func image() -> NSImage? {
        guard let url = Bundle.main.url(forResource: "menubar", withExtension: "pdf"),
              let img = NSImage(contentsOf: url) else { return nil }
        img.size = NSSize(width: 18, height: 18)
        img.isTemplate = true
        img.accessibilityDescription = "zipsqueal"
        return img
    }
}
