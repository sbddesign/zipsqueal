import AppKit
import ZipsquealCore

/// Floating readout in the top right corner. It never becomes key or main
/// and ignores the mouse, so the app you are talking to keeps focus.
///
/// Layout: see `ReadoutView`.
final class ReadoutPanel {
    static let width: CGFloat = 420

    private let panel: NSPanel
    let view = ReadoutView()
    private var hideWork: DispatchWorkItem?

    init() {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 64),
                        styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: true)
        panel.level = .statusBar
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.contentView = view
    }

    /// Shown whenever nothing else is (#31): while a hands-free session is
    /// open the mic is on, so the readout never disappears. Nil = hide as usual.
    private var pinned: (text: String, state: ReadoutState)?

    /// `showNow` false: the pinned line appears when the current message's
    /// time is up.
    func setPinned(_ text: String?, state: ReadoutState = .listening, showNow: Bool = true) {
        pinned = text.map { ($0, state) }
        if showNow, let p = pinned { show(p.text, state: p.state) }
    }

    /// `state` says what the line is about; this decides how it looks.
    func show(_ text: String, state: ReadoutState = .info) {
        let size = view.update(text: text, state: state, width: Self.width)
        panel.setContentSize(size)
        if let screen = NSScreen.main {
            let f = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: f.maxX - size.width - 16, y: f.maxY - size.height - 12))
        }
        panel.invalidateShadow()
        panel.orderFrontRegardless() // shows without activating zipsqueal
        hideWork?.cancel()
        // While pinned, a message falls back to the pinned line instead of hiding.
        let isPinnedLine = pinned.map { $0.text == text } ?? false
        if isPinnedLine { hideWork = nil; return }
        let w = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if let p = self.pinned { self.show(p.text, state: p.state) } else { self.panel.orderOut(nil) }
        }
        hideWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: w)
    }
}

/// The readout's content. A plain view (not a window) so it can also be
/// drawn off screen for screenshots.
///
/// Layout (#30): a solid graphite card. A caption row with the state mark
/// and word; then, for a transcript, two speaker lines: YOU (what whisper
/// heard, large) and ZSQ (what zipsqueal did, mono). Any other readout
/// (status, errors) shows its first line large and the rest small, untagged.
final class ReadoutView: NSView {
    private let mark = StateMark(size: 8)
    private let caption = NSTextField(labelWithString: "")
    private let youTag = Theme.tag("YOU", color: Theme.lilac)
    private let zsqTag = Theme.tag("ZSQ", color: Theme.meta)
    private let headline = NSTextField(wrappingLabelWithString: "")
    private let detail = NSTextField(wrappingLabelWithString: "")

    private let pad: CGFloat = 14
    private let gap: CGFloat = 5
    /// Width of the speaker-tag column.
    private let tagColumn: CGFloat = 34

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: ReadoutPanel.width, height: 64))
        appearance = NSAppearance(named: .darkAqua)
        wantsLayer = true
        layer?.backgroundColor = Theme.graphite.cgColor
        layer?.cornerRadius = 12
        layer?.masksToBounds = true
        layer?.borderWidth = 0.5
        layer?.borderColor = NSColor.white.withAlphaComponent(0.10).cgColor

        headline.font = .systemFont(ofSize: 15, weight: .semibold)
        headline.textColor = Theme.ink
        headline.maximumNumberOfLines = 3
        headline.lineBreakMode = .byWordWrapping
        headline.cell?.truncatesLastVisibleLine = true
        detail.font = Theme.mono(11.5)
        detail.textColor = Theme.body
        detail.maximumNumberOfLines = 4
        detail.lineBreakMode = .byWordWrapping
        detail.cell?.truncatesLastVisibleLine = true
        for v in [mark, caption, youTag, zsqTag, headline, detail] { addSubview(v) }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    /// Kept for callers that colour by state (History's footer).
    static func color(_ s: ReadoutState) -> NSColor { Theme.color(s) }

    /// Wrapped height, capped at the field's line limit.
    private static func height(of field: NSTextField, width: CGFloat) -> CGFloat {
        let full = field.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: .greatestFiniteMagnitude)).height ?? 0
        guard field.maximumNumberOfLines > 0, let font = field.font else { return full }
        let line = NSLayoutManager().defaultLineHeight(for: font)
        return min(full, line * CGFloat(field.maximumNumberOfLines) + 2)
    }

    /// Lays out for `text` and returns the size the card needs.
    @discardableResult
    func update(text: String, state s: ReadoutState, width: CGFloat) -> NSSize {
        let color = Theme.color(s)
        mark.state = s
        caption.attributedStringValue = Theme.caption(s.caption, color: color)
        let parts = Readout.split(text)
        let spoken = Theme.spoken(parts.headline)
        headline.stringValue = spoken ?? parts.headline
        // A transcript's first line is what you said: medium, like speech.
        // Status lines are zipsqueal talking: semibold.
        headline.font = .systemFont(ofSize: 15, weight: spoken != nil ? .medium : .semibold)
        detail.stringValue = parts.detail ?? ""
        detail.isHidden = parts.detail == nil
        youTag.isHidden = spoken == nil
        zsqTag.isHidden = spoken == nil || detail.isHidden
        setAccessibilityLabel(spoken.map { "You said \($0). \(parts.detail ?? "")" } ?? text)

        let indent = spoken != nil ? tagColumn : 0
        let inner = width - pad * 2 - indent
        var y = pad - 1
        caption.sizeToFit()
        mark.frame = NSRect(x: pad, y: y + (caption.frame.height - 8) / 2, width: 8, height: 8)
        caption.frame.origin = NSPoint(x: pad + 14, y: y)
        y += caption.frame.height + gap

        headline.preferredMaxLayoutWidth = inner
        let hh = ceil(Self.height(of: headline, width: inner))
        headline.frame = NSRect(x: pad + indent, y: y, width: inner, height: hh)
        // Tags sit on the first line's baseline.
        youTag.sizeToFit()
        youTag.frame.origin = NSPoint(x: pad, y: y + (headline.font!.ascender - Theme.mono(9.5).ascender) + 1)
        y += hh

        if !detail.isHidden {
            y += gap - 1
            detail.preferredMaxLayoutWidth = inner
            let dh = ceil(Self.height(of: detail, width: inner))
            detail.frame = NSRect(x: pad + indent, y: y, width: inner, height: dh)
            zsqTag.sizeToFit()
            zsqTag.frame.origin = NSPoint(x: pad, y: y + (detail.font!.ascender - Theme.mono(9.5).ascender) + 1)
            y += dh
        }
        let size = NSSize(width: width, height: ceil(y + pad))
        setFrameSize(size)
        return size
    }
}
