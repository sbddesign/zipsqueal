import AppKit
import ZipsquealCore

/// History… (#23): recent transcripts, newest first, each with a Copy
/// button, plus Copy all and Clear. Styled like the readout card (#30):
/// solid graphite, never glass, so the meta line's contrast doesn't depend
/// on the desktop behind it. Each entry is a numbered transcript line.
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
    static let rowPad: CGFloat = 14
    static let footerHeight: CGFloat = 46
    static let titleHeight: CGFloat = 28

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
        var y: CGFloat = 0
        let entries = Array(store.visibleEntries.reversed())
        if store.limit == 0 {
            y = addNote("History is off. Set \"historyLimit\" in the config file to keep recent transcripts.", y, width)
        } else if entries.isEmpty {
            y = addNote("Nothing yet. What you dictate or say as a command shows up here.", y, width)
        }
        for (i, e) in entries.enumerated() {
            let row = HistoryRow(entry: e, number: entries.count - i, width: visible) { [weak self] in
                // Re-checked at click time: history may have been turned off.
                guard let self, self.store.canCopy else { return }
                self.copy(e.text)
            }
            row.frame.origin = NSPoint(x: 0, y: y)
            list.addSubview(row)
            y += row.frame.height
        }
        list.frame = NSRect(x: 0, y: 0, width: visible, height: max(y, window.contentView!.bounds.height - Self.footerHeight - Self.titleHeight))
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
            footer.textColor = Theme.meta
            footer.toolTip = nil
        }
    }

    private func addNote(_ s: String, _ y: CGFloat, _ width: CGFloat) -> CGFloat {
        let t = NSTextField(wrappingLabelWithString: s)
        t.textColor = Theme.body
        t.font = .systemFont(ofSize: 12.5)
        let h = t.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: .greatestFiniteMagnitude)).height ?? 18
        t.frame = NSRect(x: Self.rowPad, y: y + 14, width: width, height: ceil(h))
        list.addSubview(t)
        return y + 14 + ceil(h) + 14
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
        w.appearance = NSAppearance(named: .darkAqua)
        w.backgroundColor = Theme.graphite
        w.isReleasedWhenClosed = false
        w.minSize = NSSize(width: Self.width, height: 240)
        w.maxSize = NSSize(width: Self.width, height: 4000)
        w.delegate = self
        w.center()

        let bg = GraphiteView(frame: w.contentView!.bounds)
        bg.autoresizingMask = [.width, .height]
        w.contentView = bg

        let scroll = NSScrollView(frame: NSRect(x: 0, y: Self.footerHeight, width: Self.width,
                                                height: bg.bounds.height - Self.footerHeight - Self.titleHeight))
        scroll.autoresizingMask = [.width, .height]
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.documentView = list
        self.scroll = scroll
        bg.addSubview(scroll)

        // A hairline over the footer, like the rows'.
        let line = NSBox(frame: NSRect(x: 0, y: Self.footerHeight - 1, width: Self.width, height: 1))
        line.boxType = .custom
        line.borderWidth = 0
        line.fillColor = Theme.rule
        line.autoresizingMask = [.width, .maxYMargin]
        bg.addSubview(line)

        footer.font = .systemFont(ofSize: 11)
        footer.textColor = Theme.meta
        footer.frame = NSRect(x: Self.rowPad, y: 15, width: Self.width - 196 - Self.rowPad - 6, height: 16)
        footer.lineBreakMode = .byTruncatingMiddle
        bg.addSubview(footer)
        for (b, sel, x) in [(clear, #selector(clearAction), Self.width - 196), (copyAll, #selector(copyAllAction), Self.width - 100)] {
            b.target = self
            b.action = sel
            b.bezelStyle = .rounded
            b.controlSize = .small
            b.frame = NSRect(x: x, y: 11, width: 88, height: 24)
            bg.addSubview(b)
        }
        copyAll.bezelColor = Theme.indigo
        return w
    }
}

/// Solid graphite content view. A plain view (not the window's background
/// alone) so the off-screen screenshot renders the same ground.
final class GraphiteView: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = Theme.graphite.cgColor
    }

    required init?(coder: NSCoder) { fatalError("not used") }
}

final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// One transcript, as a numbered line of a transcript:
///
///     7  ■ DONE · Today 11:12 · Brave               Copy
///        YOU  Select issues.
///
/// The gutter number counts from the oldest kept entry. The meta line is
/// ZSQ's voice: the state mark and word, when, and in which app.
final class HistoryRow: NSView {
    private let onCopy: () -> Void
    private let button = NSButton(title: "Copy", target: nil, action: nil)
    private var spokenText: NSTextField?

    override var isFlipped: Bool { true }

    /// Only the transcript and its Copy button sit inside the group: the
    /// number, mark, meta line and YOU tag are already in the row's label.
    override func accessibilityChildren() -> [Any]? {
        [spokenText as Any?, button].compactMap { $0 }
    }

    static let timeFormat: DateFormatter = {
        let f = DateFormatter()
        f.doesRelativeDateFormatting = true
        f.dateStyle = .short
        f.timeStyle = .short
        return f
    }()

    static let gutter: CGFloat = 36
    static let tagColumn: CGFloat = 34

    init(entry e: HistoryEntry, number: Int, width: CGFloat, onCopy: @escaping () -> Void) {
        self.onCopy = onCopy
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: 60))
        let pad: CGFloat = 12
        let trailing: CGFloat = 14
        let state = ReadoutState(rawValue: e.state) ?? .info
        let color = Theme.color(state)
        let dictation = e.mode == "dictation"

        let right = NSMutableParagraphStyle()
        right.alignment = .right
        let num = NSTextField(labelWithAttributedString: NSAttributedString(
            string: String(number), attributes: [.font: Theme.mono(10), .foregroundColor: Theme.gutter, .paragraphStyle: right]))
        num.frame = NSRect(x: 0, y: pad + 1, width: Self.gutter - 12, height: 14)
        num.setAccessibilityElement(false)
        addSubview(num)

        let x0 = Self.gutter
        let mark = StateMark(size: 7)
        mark.state = state
        mark.frame = NSRect(x: x0, y: pad + 4, width: 7, height: 7)
        addSubview(mark)

        let meta = NSMutableAttributedString(attributedString: Theme.caption(state.caption, color: color, size: 10))
        let rest = [Self.timeFormat.string(from: e.time), e.app].compactMap { $0 }
        meta.append(NSAttributedString(string: " · " + rest.joined(separator: " · "),
                                       attributes: [.font: Theme.mono(10), .foregroundColor: Theme.meta]))
        let caption = NSTextField(labelWithAttributedString: meta)
        caption.lineBreakMode = .byTruncatingTail
        caption.sizeToFit()
        caption.frame = NSRect(x: x0 + 13, y: pad, width: min(caption.frame.width, width - x0 - 13 - 70 - trailing),
                               height: caption.frame.height)
        addSubview(caption)

        button.title = "Copy"
        button.target = self
        button.action = #selector(copyEntry)
        button.bezelStyle = .rounded
        button.controlSize = .small
        button.font = .systemFont(ofSize: 11)
        button.frame = NSRect(x: width - trailing - 60, y: pad - 5, width: 60, height: 22)
        button.setAccessibilityLabel("Copy transcript \(number)")
        button.cell?.setAccessibilityLabel("Copy transcript \(number)")
        addSubview(button)

        let tag = Theme.tag(dictation ? "DICT" : "YOU", color: Theme.lilac)
        tag.sizeToFit()
        addSubview(tag)

        let text = NSTextField(wrappingLabelWithString: e.text)
        text.isSelectable = true
        text.font = .systemFont(ofSize: 13, weight: dictation ? .regular : .medium)
        text.textColor = Theme.ink
        let tx = x0 + Self.tagColumn
        let inner = width - tx - trailing
        let h = text.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: inner, height: .greatestFiniteMagnitude)).height ?? 18
        let top = pad + caption.frame.height + 7
        text.frame = NSRect(x: tx, y: top, width: inner, height: ceil(h))
        tag.frame.origin = NSPoint(x: x0, y: top + (text.font!.ascender - Theme.mono(9.5).ascender) + 1)
        addSubview(text)

        frame.size.height = ceil(top + h + pad + 2)
        // The row is a group: VoiceOver reads its summary, then the
        // transcript text and its own Copy button inside it.
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("\(number). \(dictation ? "Dictation" : "Command"), \(state.caption.lowercased()), \(rest.joined(separator: ", "))")
        spokenText = text
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func draw(_ dirtyRect: NSRect) {
        // Hairline under each line.
        Theme.rule.setFill()
        NSRect(x: 0, y: bounds.maxY - 1, width: bounds.width, height: 1).fill()
    }

    @objc private func copyEntry() {
        onCopy()
        button.title = "Copied"
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in self?.button.title = "Copy" }
    }
}
