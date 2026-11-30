import AppKit
import ZipsquealCore

/// "About Zipsqueal": the standard macOS About panel with the app icon,
/// the version bundle.sh wrote into Info.plist, a one-line description,
/// the licence and the repository.
enum About {
    static func show() {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = Readout.versionLine(short: info["CFBundleShortVersionString"] as? String,
                                          git: info["ZSQGitDescription"] as? String)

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
            .version: "", // the git description is already in applicationVersion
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

/// The menu bar mark, drawn in code from the same geometry as
/// assets/menubar.svg (18 pt, y down): a speech bubble with the Z cut out.
/// A template image, so macOS tints it for light and dark menu bars.
///
/// #19: the first version loaded a PDF made by rsvg-convert. AppKit drew it
/// as fully transparent (cairo's soft mask), so at idle the menu bar item
/// was invisible. Drawing in code needs no resource, and `image()` checks
/// the result has pixels before anyone uses it.
enum MenuBarIcon {
    static let size = NSSize(width: 18, height: 18)

    /// nil if the drawing came out empty; callers then show text instead.
    static func image() -> NSImage? {
        let img = NSImage(size: size, flipped: true) { _ in
            draw()
            return true
        }
        img.isTemplate = true
        img.accessibilityDescription = "zipsqueal"
        return opaquePixels(img) > 0 ? img : nil
    }

    static func draw() {
        NSColor.black.setFill()
        let bubble = NSBezierPath(roundedRect: NSRect(x: 1.6, y: 2.2, width: 14.8, height: 10.6), xRadius: 2, yRadius: 2)
        bubble.fill()
        let tail = NSBezierPath()
        tail.move(to: NSPoint(x: 8.6, y: 12.6))
        tail.line(to: NSPoint(x: 5.0, y: 15.8))
        tail.line(to: NSPoint(x: 5.8, y: 12.6))
        tail.close()
        tail.fill()

        // The Z, one stroke, cut out of the bubble.
        let z = NSBezierPath()
        z.move(to: NSPoint(x: 6.3, y: 5.3))
        z.line(to: NSPoint(x: 11.7, y: 5.3))
        z.line(to: NSPoint(x: 6.3, y: 10.7))
        z.line(to: NSPoint(x: 11.7, y: 10.7))
        z.lineWidth = 1.5
        z.lineCapStyle = .round
        z.lineJoinStyle = .round
        NSGraphicsContext.current?.compositingOperation = .destinationOut
        z.stroke()
        NSGraphicsContext.current?.compositingOperation = .sourceOver
    }

    /// Opaque pixels when drawn at 2x. Used to refuse a blank image, and by
    /// the self-check (`zipsqueal icon-check`).
    static func opaquePixels(_ img: NSImage) -> Int {
        let px = Int(size.width * 2)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { return 0 }
        rep.size = size // before making the context, or it draws at 1x
        guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return 0 }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        img.draw(in: NSRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()
        guard let data = rep.bitmapData, rep.samplesPerPixel == 4 else { return 0 }
        var n = 0
        for y in 0..<px {
            for x in 0..<px where data[y * rep.bytesPerRow + x * 4 + 3] > 77 { n += 1 } // alpha > 0.3
        }
        return n
    }
}
