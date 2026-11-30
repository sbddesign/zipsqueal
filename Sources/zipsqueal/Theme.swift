import AppKit
import ZipsquealCore

/// zipsqueal's look (#30, direction A "Transcript"): one place for the
/// colours, type and small marks every surface shares. DESIGN.md at the
/// repo root is the written version; keep the two in step.
///
/// The idea: each pop-up reads as a two-voice record. YOU is what whisper
/// heard, ZSQ is what zipsqueal did. State is a printed mark (filled, open,
/// struck square) as well as a colour and a word, so it never relies on
/// colour alone.
enum Theme {
    // MARK: colour

    private static func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
                blue: CGFloat(hex & 0xff) / 255, alpha: a)
    }

    /// The icon's indigo. Buttons and number badges (white on it: 5.1:1).
    static let indigo = rgb(0x5a52ff)
    /// Indigo lifted for dark grounds: the YOU tag, links (7.9:1 on graphite).
    static let lilac = rgb(0xa9a6ff)

    /// The dark surfaces (readout, History) are solid, never glass, so their
    /// contrast doesn't depend on what is behind the window.
    static let graphite = rgb(0x1b1a22)
    /// Hairlines and quiet fills on graphite.
    static let rule = rgb(0x2a2833)
    static let raised = rgb(0x2a2833)
    /// Text on graphite, strongest to quietest. Ratios on graphite:
    /// ink 16.9, body 12.5, meta 6.2 (all ≥ 4.5).
    static let ink = NSColor.white
    static let body = rgb(0xd9d7e6)
    static let meta = rgb(0x9b97b8)
    /// Line numbers in History's gutter: ornament, also given as an
    /// accessibility label, so it may sit below 4.5 (3.4:1).
    static let gutter = rgb(0x6f6b86)

    /// State colours on graphite: done 10.7, nothing done 9.7, problem 6.8,
    /// listening 7.9, working 12.0, info 6.2.
    static func color(_ s: ReadoutState) -> NSColor {
        switch s {
        case .info: meta
        case .listening: lilac
        case .working: rgb(0xf2d675)
        case .done: rgb(0x7ee0a0)
        case .refused: rgb(0xffb35c)
        case .error: rgb(0xff7a7a)
        }
    }

    /// Text colour for a state on a system window ground (Settings'
    /// message line), resolved per appearance. Light: 5.3–7.1:1 on white.
    /// Dark: the graphite state colours, ≥ 6.8:1 on the dark window.
    static func textColor(_ s: ReadoutState) -> NSColor {
        let pair: (UInt32, UInt32)
        switch s {
        case .done: pair = (0x1d6b3a, 0x7ee0a0)
        case .refused: pair = (0x8a4b00, 0xffb35c)
        case .error: pair = (0xb3261e, 0xff7a7a)
        default: return .secondaryLabelColor
        }
        return NSColor(name: "zsqState.\(s.rawValue)") { a in
            a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? rgb(pair.1) : rgb(pair.0)
        }
    }

    /// Settings' group boxes: white on the window's grey in light mode,
    /// one step up from the window in dark mode.
    static let groupFill = NSColor(name: "zsqGroupFill") { a in
        a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? rgb(0x2a2833) : .white
    }
    static let groupLine = NSColor(name: "zsqGroupLine") { a in
        a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor.white.withAlphaComponent(0.08) : NSColor.black.withAlphaComponent(0.10)
    }

    /// Indigo for small text on Settings' boxes: 6.5:1 on white,
    /// lilac (8.9:1) on the dark box.
    static let indigoText = NSColor(name: "zsqIndigoText") { a in
        a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? rgb(0xa9a6ff) : rgb(0x4a42e8)
    }

    // MARK: type

    /// SF Pro for words people said; SF Mono only for things that are
    /// measured or machine-made: tags, captions, numbers, times, results.
    static func mono(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        .monospacedSystemFont(ofSize: size, weight: weight)
    }

    static func caption(_ s: String, color: NSColor, size: CGFloat = 10) -> NSAttributedString {
        NSAttributedString(string: s, attributes: [.font: mono(size, .semibold), .foregroundColor: color, .kern: 0.4])
    }

    /// "YOU" / "DICT" / "ZSQ": the speaker tag in front of a line.
    static func tag(_ s: String, color: NSColor) -> NSTextField {
        let t = NSTextField(labelWithAttributedString: NSAttributedString(
            string: s, attributes: [.font: mono(9.5, .semibold), .foregroundColor: color]))
        t.setAccessibilityElement(false) // the line's own text says it
        return t
    }

    /// "ctrl+option+d" -> "⌃ ⌥ D". Display only: config.json keeps the words.
    static func keyLabel(_ description: String) -> String { Readout.keyLabel(description) }

    /// The words of a transcript headline, or nil for any other line.
    static func spoken(_ headline: String) -> String? { Readout.spoken(headline) }
}

/// The printed state mark: a small square, filled when done, open when
/// nothing was done, struck through on a problem; a dot while listening or
/// working. Shape + colour + the caption's word, never colour alone.
final class StateMark: NSView {
    var state: ReadoutState = .info { didSet { needsDisplay = true } }

    init(size: CGFloat = 8) {
        super.init(frame: NSRect(x: 0, y: 0, width: size, height: size))
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let c = Theme.color(state)
        let r = bounds.insetBy(dx: 0.75, dy: 0.75)
        switch state {
        case .listening, .working:
            c.setFill()
            NSBezierPath(ovalIn: bounds).fill()
        case .done, .info:
            c.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 1.5, yRadius: 1.5).fill()
        case .refused, .error:
            c.setStroke()
            let box = NSBezierPath(roundedRect: r, xRadius: 1.5, yRadius: 1.5)
            box.lineWidth = 1.5
            box.stroke()
            if state == .error {
                let slash = NSBezierPath()
                slash.move(to: NSPoint(x: r.minX, y: r.minY))
                slash.line(to: NSPoint(x: r.maxX, y: r.maxY))
                slash.lineWidth = 1.5
                slash.stroke()
            }
        }
    }
}

/// The number badge "show numbers" draws: white mono digits on indigo,
/// tucked just above and left of the element so the label stays readable.
enum HintBadge {
    static func make(_ number: Int) -> NSTextField {
        let b = NSTextField(labelWithString: String(number))
        b.font = .monospacedDigitSystemFont(ofSize: 11, weight: .bold)
        b.textColor = .white
        b.alignment = .center
        b.wantsLayer = true
        b.layer?.backgroundColor = Theme.indigo.cgColor
        b.layer?.cornerRadius = 3
        b.layer?.shadowColor = NSColor.black.cgColor
        b.layer?.shadowOpacity = 0.35
        b.layer?.shadowRadius = 2
        b.layer?.shadowOffset = CGSize(width: 0, height: -1)
        b.sizeToFit()
        b.frame.size = NSSize(width: b.frame.width + 8, height: b.frame.height + 2)
        return b
    }

    /// How far the badge sits outside the element's top-left corner.
    static let offset = NSPoint(x: -9, y: -11)
}
