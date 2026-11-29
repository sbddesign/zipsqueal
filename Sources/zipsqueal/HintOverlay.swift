import AppKit
import ApplicationServices
import ZipsquealCore

extension AXElement {
    /// AXPosition + AXSize, in AX (top-left origin) coordinates.
    var frame: AXRect? {
        guard let p = attr(kAXPositionAttribute), CFGetTypeID(p) == AXValueGetTypeID(),
              let s = attr(kAXSizeAttribute), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &point),
              AXValueGetValue(s as! AXValue, .cgSize, &size) else { return nil }
        return AXRect(x: point.x, y: point.y, width: size.width, height: size.height)
    }
}

/// The numbers shown by "show numbers", and what "pick N" acts on.
/// Built and read on the app's serial work queue only.
struct HintSet {
    let pid: pid_t
    let appName: String
    /// The window the numbers were drawn on; "pick" requires it still focused.
    let window: AXElement
    let windowFrame: AXRect
    /// number -> node
    let targets: [Int: AXNode]
    /// number -> the target's unclipped frame when it was numbered.
    let frames: [Int: AXRect]
    let items: [HintLayout.Item]
    /// `HintGeneration` value this set was drawn under.
    let generation: Int

    /// Pressables and text inputs of the snapshot's front window, numbered
    /// in reading order. Nil when there is nothing to number.
    static func build(from s: AXSnapshot, generation: Int) -> HintSet? {
        guard let app = s.app, let window = s.window, let wf = window.frame else { return nil }
        let nodes = s.nodes.filter { $0.pressable || $0.isTextInput }
        let raw = nodes.map(\.element.frame)
        let items = HintLayout.number(frames: raw, window: wf)
        guard !items.isEmpty else { return nil }
        var targets: [Int: AXNode] = [:], frames: [Int: AXRect] = [:]
        for it in items {
            targets[it.number] = nodes[it.index]
            frames[it.number] = raw[it.index]
        }
        return HintSet(pid: app.processIdentifier, appName: app.localizedName ?? "app", window: window,
                       windowFrame: wf, targets: targets, frames: frames, items: items, generation: generation)
    }

    /// Text inputs are focused, everything else is pressed. Everything is
    /// re-checked live first: the numbers must not have been dismissed, and
    /// the same app, the same window and the target at the same place must
    /// still be in front. Returns false when the set is stale and should be
    /// dropped.
    func pick(_ n: Int, live: HintGeneration, _ r: inout ActionRecord) -> Bool {
        guard let node = targets[n], let hinted = frames[n] else {
            r.result = "no-match: no number \(n) (1–\(items.count) shown)"
            return true
        }
        r.matched = "#\(n) \(node.role.replacingOccurrences(of: "AX", with: "")) \(node.label ?? "(unlabeled)")"
        func check() -> PickCheck {
            let pidNow = Actions.focusedApp()?.processIdentifier
            let windowNow = pidNow.flatMap { AXElement.app($0).element(kAXFocusedWindowAttribute) }
            return pickCheck(stillCurrent: live.isCurrent(generation), hintPID: pid, livePID: pidNow,
                             hintWindow: window, liveWindow: windowNow,
                             hintFrame: hinted, liveFrame: node.element.frame)
        }
        let c = check()
        guard c == .ok else {
            r.result = "cancelled: \(c.reason); nothing pressed, numbers hidden"
            return false
        }
        // Last look at the dismiss token right before acting: the checks
        // above take a few AX round trips, and Esc may land meanwhile.
        guard live.isCurrent(generation) else {
            r.result = "cancelled: \(PickCheck.dismissed.reason); nothing pressed"
            return false
        }
        if node.isTextInput {
            let err = node.element.set(kAXFocusedAttribute, kCFBooleanTrue)
            r.method = "AXFocused"
            r.result = err == .success ? "ok" : "failed: \(err.name)"
        } else {
            let err = node.element.perform(kAXPressAction)
            r.method = "AXPress"
            r.result = err == .success ? "ok" : "failed: \(err.name)"
        }
        return false // acted (or tried): the numbers are done either way
    }
}

/// Click-through, non-activating overlay with one number badge per hint,
/// drawn over the front window. Main thread only.
final class HintOverlay {
    private var panel: NSPanel?
    private(set) var pid: pid_t?
    var isVisible: Bool { panel != nil }

    func show(_ hints: HintSet) {
        hide()
        guard let primary = NSScreen.screens.first else { return }
        let h = primary.frame.height
        let wf = hints.windowFrame
        let o = wf.cocoaOrigin(primaryScreenHeight: h)
        let p = NSPanel(contentRect: NSRect(x: o.x, y: o.y, width: wf.width, height: wf.height),
                        styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        p.level = .statusBar
        p.isFloatingPanel = true
        p.hidesOnDeactivate = false
        p.ignoresMouseEvents = true // clicks go through to the app
        p.becomesKeyOnlyIfNeeded = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hasShadow = false
        let content = NSView(frame: NSRect(x: 0, y: 0, width: wf.width, height: wf.height))
        for it in hints.items {
            let badge = NSTextField(labelWithString: String(it.number))
            badge.font = .monospacedDigitSystemFont(ofSize: 11, weight: .bold)
            badge.textColor = .black
            badge.backgroundColor = NSColor.systemYellow.withAlphaComponent(0.92)
            badge.drawsBackground = true
            badge.alignment = .center
            badge.sizeToFit()
            var size = badge.frame.size
            size.width += 6
            // Top-left corner of the element, in the panel's flipped-back coordinates.
            let x = it.frame.x - wf.x
            let yTop = it.frame.y - wf.y
            badge.frame = NSRect(x: max(0, x), y: max(0, wf.height - yTop - size.height),
                                 width: size.width, height: size.height)
            content.addSubview(badge)
        }
        p.contentView = content
        p.orderFrontRegardless() // shown without activating zipsqueal
        panel = p
        pid = hints.pid
    }

    func hide() {
        panel?.orderOut(nil)
        panel = nil
        pid = nil
    }
}
