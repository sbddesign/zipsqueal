import AppKit
import ZipsquealCore

/// History… (#23): recent transcripts, newest first, each with a Copy
/// button, plus Copy all and Clear. Styled like the readout card: dark HUD
/// material, a coloured caption per entry.
///
/// Unlike the readout it is a normal window you click into, so it activates
/// zipsqueal. When it closes, zipsqueal hides so focus returns to the app
/// you were using, the same as About.
final class HistoryWindow: NSObject, NSWindowDelegate {
    private let store: HistoryStore
    private var window: NSWindow?
    private let list = FlippedView()
    private var scroll: NSScrollView?
    private let footer = NSTextField(labelWithString: "")
    private let copyAll = NSButton(title: "Copy all", target: nil, action: nil)
    private let clear = NSButton(title: "Clear", target: nil, action: nil)

    static let width: CGFloat = 460
    static let rowPad: CGFloat = 12

    init(store: HistoryStore) {
        self.store = store
        super.init()
    }

    var isOpen: Bool { window?.isVisible == true }

    func show() {
        let w = prepare()
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }

    /// Builds the window and its rows without showing it.
    @discardableResult
    func prepare() -> NSWindow {
        let w = window ?? makeWindow()
        window = w
        reload()
        return w
    }

    /// Called by the store after every change.
    func reload() {
        guard let window else { return }
        list.subviews.forEach { $0.removeFromSuperview() }
        // The scroller (when shown) takes width from the clip view.
        let visible = scroll?.contentSize.width ?? Self.width
        let width = visible - 2 * Self.rowPad
        var y: CGFloat = Self.rowPad
        let entries = store.visibleEntries.reversed()
        if store.limit == 0 {
            y = addNote("History is off. Set \"historyLimit\" in the config file to keep recent transcripts.", y, width)
        } else if entries.isEmpty {
            y = addNote("Nothing yet. What you dictate or say as a command shows up here.", y, width)
        }
        for (i, e) in entries.enumerated() {
            let row = HistoryRow(entry: e, width: width) { [weak self] in
                // Re-checked at click time: history may have been turned off.
                guard let self, self.store.canCopy else { return }
                self.copy(e.text)
            }
            row.setAccessibilityLabel("Transcript \(i + 1)")
            row.frame.origin = NSPoint(x: Self.rowPad, y: y)
            list.addSubview(row)
            y += row.frame.height + 8
        }
        list.frame = NSRect(x: 0, y: 0, width: visible, height: max(y + Self.rowPad - 8, window.contentView!.bounds.height - 44))
        copyAll.isEnabled = store.canCopy
        // A failed delete leaves Clear on, so it doubles as Retry.
        clear.isEnabled = store.canCopy || store.fileError != nil
        clear.title = store.fileError != nil ? "Retry" : "Clear"
        if let e = store.fileError {
            footer.stringValue = "⚠ " + e
            footer.textColor = ReadoutView.color(.error)
            footer.toolTip = e
        } else {
            footer.stringValue = store.limit == 0 ? "History off"
                : "\(store.visibleEntries.count) of \(store.limit) kept · on this Mac only"
            footer.textColor = NSColor.white.withAlphaComponent(0.5)
            footer.toolTip = nil
        }
    }

    private func addNote(_ s: String, _ y: CGFloat, _ width: CGFloat) -> CGFloat {
        let t = NSTextField(wrappingLabelWithString: s)
        t.textColor = NSColor.white.withAlphaComponent(0.6)
        t.font = .systemFont(ofSize: 12.5)
        let h = t.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: .greatestFiniteMagnitude)).height ?? 18
        t.frame = NSRect(x: Self.rowPad, y: y + 8, width: width, height: ceil(h))
        list.addSubview(t)
        return y + 8 + ceil(h) + 8
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    @objc private func copyAllAction() {
        // Oldest first, one per line, as they were said.
        guard store.canCopy else { return }
        copy(store.visibleEntries.map(\.text).joined(separator: "\n"))
        copyAll.title = "Copied"
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in self?.copyAll.title = "Copy all" }
    }

    @objc private func clearAction() {
        // Retry repeats whatever failed (a save stays a save), with no
        // confirmation: it never deletes anything a failed save kept.
        if store.fileError != nil { store.retry(); return }
        let a = NSAlert()
        a.messageText = "Clear history?"
        a.informativeText = "This deletes every saved transcript from this Mac."
        a.addButton(withTitle: "Clear")
        a.addButton(withTitle: "Cancel")
        guard let window else { return }
        a.beginSheetModal(for: window) { [weak self] r in
            if r == .alertFirstButtonReturn { self?.store.clear() }
        }
    }

    func windowWillClose(_ notification: Notification) {
        DispatchQueue.main.async { NSApp.hide(nil) }
    }

    private func makeWindow() -> NSWindow {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 520),
                         styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.title = "Zipsqueal History"
        w.titlebarAppearsTransparent = true
        w.appearance = NSAppearance(named: .vibrantDark)
        w.isReleasedWhenClosed = false
        w.minSize = NSSize(width: Self.width, height: 240)
        w.maxSize = NSSize(width: Self.width, height: 4000)
        w.delegate = self
        w.center()

        let bg = NSVisualEffectView(frame: w.contentView!.bounds)
        bg.material = .hudWindow
        bg.blendingMode = .behindWindow
        bg.state = .active
        bg.autoresizingMask = [.width, .height]
        w.contentView = bg

        let scroll = NSScrollView(frame: NSRect(x: 0, y: 44, width: Self.width, height: bg.bounds.height - 44 - 28))
        scroll.autoresizingMask = [.width, .height]
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.documentView = list
        self.scroll = scroll
        bg.addSubview(scroll)

        footer.font = .systemFont(ofSize: 11)
        footer.textColor = NSColor.white.withAlphaComponent(0.5)
        footer.frame = NSRect(x: Self.rowPad + 2, y: 14, width: Self.width - 196 - Self.rowPad - 10, height: 16)
        footer.lineBreakMode = .byTruncatingMiddle
        bg.addSubview(footer)
        for (b, sel, x) in [(clear, #selector(clearAction), Self.width - 196), (copyAll, #selector(copyAllAction), Self.width - 100)] {
            b.target = self
            b.action = sel
            b.bezelStyle = .rounded
            b.controlSize = .small
            b.frame = NSRect(x: x, y: 10, width: 88, height: 24)
            bg.addSubview(b)
        }
        return w
    }
}

final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// One transcript: "● DICTATION · 10:42 · Hermes", the text (selectable),
/// and a Copy button.
final class HistoryRow: NSView {
    private let onCopy: () -> Void
    private let button = NSButton(title: "Copy", target: nil, action: nil)

    override var isFlipped: Bool { true }

    static let timeFormat: DateFormatter = {
        let f = DateFormatter()
        f.doesRelativeDateFormatting = true
        f.dateStyle = .short
        f.timeStyle = .short
        return f
    }()

    init(entry e: HistoryEntry, width: CGFloat, onCopy: @escaping () -> Void) {
        self.onCopy = onCopy
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: 60))
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.backgroundColor = NSColor.white.withAlphaComponent(0.06).cgColor
        layer?.borderWidth = 0.5
        layer?.borderColor = NSColor.white.withAlphaComponent(0.10).cgColor

        let pad: CGFloat = 12
        let state = ReadoutState(rawValue: e.state) ?? .info
        let color = ReadoutView.color(state)

        let dot = NSView(frame: NSRect(x: pad, y: pad + 3.5, width: 7, height: 7))
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 3.5
        dot.layer?.backgroundColor = color.cgColor
        addSubview(dot)

        let parts = [e.mode.uppercased(), Self.timeFormat.string(from: e.time), e.app].compactMap { $0 }
        let caption = NSTextField(labelWithAttributedString: NSAttributedString(
            string: parts.joined(separator: " · "),
            attributes: [.font: NSFont.systemFont(ofSize: 10, weight: .semibold),
                         .foregroundColor: color, .kern: 0.6]))
        caption.sizeToFit()
        caption.frame.origin = NSPoint(x: pad + 12, y: pad)
        addSubview(caption)

        button.title = "Copy"
        button.target = self
        button.action = #selector(copyEntry)
        button.bezelStyle = .rounded
        button.controlSize = .small
        button.font = .systemFont(ofSize: 11)
        button.frame = NSRect(x: width - pad - 60, y: pad - 5, width: 60, height: 22)
        button.setAccessibilityLabel("Copy this transcript")
        addSubview(button)

        let text = NSTextField(wrappingLabelWithString: e.text)
        text.isSelectable = true
        text.font = .systemFont(ofSize: 13, weight: e.mode == "dictation" ? .regular : .medium)
        text.textColor = .white
        let inner = width - 2 * pad
        let h = text.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: inner, height: .greatestFiniteMagnitude)).height ?? 18
        let top = pad + caption.frame.height + 6
        text.frame = NSRect(x: pad, y: top, width: inner, height: ceil(h))
        addSubview(text)

        frame.size.height = ceil(top + h + pad)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    @objc private func copyEntry() {
        onCopy()
        button.title = "Copied"
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in self?.button.title = "Copy" }
    }
}
