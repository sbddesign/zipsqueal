import AppKit
import ZipsquealCore

/// Floating readout in the top right corner. It never becomes key or main
/// and ignores the mouse, so the app you are talking to keeps focus.
///
/// Layout: a dark HUD card with a coloured state caption ("● LISTENING"),
/// the first line of the text large, and the rest small and monospaced.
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
        let w = DispatchWorkItem { [weak self] in self?.panel.orderOut(nil) }
        hideWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: w)
    }
}

/// The readout's content. A plain view (not a window) so it can also be
/// drawn off screen for screenshots.
final class ReadoutView: NSVisualEffectView {
    private let dot = NSView()
    private let caption = NSTextField(labelWithString: "")
    private let headline = NSTextField(wrappingLabelWithString: "")
    private let detail = NSTextField(wrappingLabelWithString: "")

    private let pad: CGFloat = 14
    private let gap: CGFloat = 4

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: ReadoutPanel.width, height: 64))
        material = .hudWindow
        blendingMode = .behindWindow
        state = .active
        appearance = NSAppearance(named: .vibrantDark)
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.masksToBounds = true
        layer?.borderWidth = 0.5
        layer?.borderColor = NSColor.white.withAlphaComponent(0.12).cgColor

        dot.wantsLayer = true
        dot.layer?.cornerRadius = 3.5
        caption.font = .systemFont(ofSize: 10, weight: .semibold)
        headline.font = .systemFont(ofSize: 13.5, weight: .medium)
        headline.textColor = .white
        headline.maximumNumberOfLines = 3
        headline.lineBreakMode = .byWordWrapping
        headline.cell?.truncatesLastVisibleLine = true
        detail.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        detail.textColor = NSColor.white.withAlphaComponent(0.66)
        detail.maximumNumberOfLines = 4
        detail.lineBreakMode = .byWordWrapping
        detail.cell?.truncatesLastVisibleLine = true
        for v in [dot, caption, headline, detail] { addSubview(v) }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    static func color(_ s: ReadoutState) -> NSColor {
        switch s {
        case .info: NSColor.white.withAlphaComponent(0.55)
        case .listening: NSColor(srgbRed: 0.53, green: 0.51, blue: 1.0, alpha: 1) // the icon's indigo, lifted for dark
        case .working: .systemYellow
        case .done: .systemGreen
        case .refused: .systemOrange
        case .error: .systemRed
        }
    }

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
        let color = Self.color(s)
        dot.layer?.backgroundColor = color.cgColor
        caption.attributedStringValue = NSAttributedString(string: s.caption, attributes: [
            .font: NSFont.systemFont(ofSize: 10, weight: .semibold),
            .foregroundColor: color,
            .kern: 0.8,
        ])
        let parts = Readout.split(text)
        headline.stringValue = parts.headline
        detail.stringValue = parts.detail ?? ""
        detail.isHidden = parts.detail == nil

        let inner = width - pad * 2
        var y = pad
        caption.sizeToFit()
        dot.frame = NSRect(x: pad, y: y + (caption.frame.height - 7) / 2, width: 7, height: 7)
        caption.frame.origin = NSPoint(x: pad + 12, y: y)
        y += caption.frame.height + gap

        headline.preferredMaxLayoutWidth = inner
        let hh = Self.height(of: headline, width: inner)
        headline.frame = NSRect(x: pad, y: y, width: inner, height: ceil(hh))
        y += ceil(hh)

        if !detail.isHidden {
            y += gap
            detail.preferredMaxLayoutWidth = inner
            let dh = Self.height(of: detail, width: inner)
            detail.frame = NSRect(x: pad, y: y, width: inner, height: ceil(dh))
            y += ceil(dh)
        }
        let size = NSSize(width: width, height: ceil(y + pad))
        setFrameSize(size)
        return size
    }
}
