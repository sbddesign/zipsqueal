import AppKit
import ApplicationServices
import ZipsquealCore

/// Carries out a parsed command against a snapshot of the front app.
/// Fills in the matched / result / method fields of the record.
/// Runs on the app's serial work queue, never the main thread.
enum Actions {
    /// Regular (Dock) apps, the switch-to vocabulary.
    static func runningApps() -> [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && $0.localizedName != nil
        }
    }

    /// The app that has keyboard focus, read through AX so it is current
    /// even off the main thread.
    static func focusedApp() -> NSRunningApplication? {
        if let el = AXElement.systemWide.element(kAXFocusedApplicationAttribute) {
            var pid: pid_t = 0
            if AXUIElementGetPid(el.ref, &pid) == .success, let app = NSRunningApplication(processIdentifier: pid) {
                return app
            }
        }
        return NSWorkspace.shared.frontmostApplication
    }

    static func run(_ cmd: Command, snapshot: AXSnapshot, record r: inout ActionRecord) {
        switch cmd {
        case .empty:
            r.result = "skipped: empty"
        case let .switchTo(app):
            switchTo(app, &r)
        case let .window(title):
            window(title, snapshot, &r)
        case let .click(label):
            click(label, snapshot, &r)
        case .nextField:
            stepField(forward: true, snapshot, &r)
        case .previousField:
            stepField(forward: false, snapshot, &r)
        case let .type(text), let .dictation(text):
            guard focusUnchanged(since: snapshot, &r) else { return }
            typeText(text, &r)
        }
    }

    /// Typed text goes wherever keyboard focus is when it is posted, which
    /// can differ from where it was at key press (a click, a notification
    /// taking focus, a new message moving the selection). Refuse unless the
    /// app, and the focused element when AX exposes one, are still the ones
    /// captured in the hotkey press handler. `click` and the field commands don't need
    /// this: they act on elements from the snapshot directly.
    static func focusUnchanged(since s: AXSnapshot, _ r: inout ActionRecord) -> Bool {
        let now = focusedApp()
        let nowElement = s.app.flatMap { AXElement.app($0.processIdentifier).element(kAXFocusedUIElementAttribute) }
        switch focusDecision(pressApp: s.app?.processIdentifier, nowApp: now?.processIdentifier,
                             pressElement: s.focused, nowElement: nowElement) {
        case .ok:
            return true
        case .appLevelOnly:
            // Without a focused element AX can't tell two windows or fields
            // of one app apart, so the destination can't be verified.
            r.result = "unsupported: \(s.app?.localizedName ?? "app") exposes no focused element, destination unverifiable; nothing typed"
        case .noAppAtPress:
            r.result = "cancelled: no front app at key press; nothing typed"
        case .appChanged:
            r.result = "cancelled: focus moved from \(s.app?.localizedName ?? "?") to \(now?.localizedName ?? "nothing"); nothing typed"
        case .elementChanged:
            let what = nowElement.map { "\($0.role) \($0.label ?? "")" } ?? "nothing"
            r.result = "cancelled: focus moved within \(s.app?.localizedName ?? "?") (from \(s.focused?.role ?? "?") to \(what)); nothing typed"
        }
        return false
    }

    /// An ambiguous match is not acted on: two distinct "Remove" buttons, or
    /// two names within the matcher's margin, would be a coin flip.
    private static func refuseIfAmbiguous<P>(_ m: Match<P>, _ r: inout ActionRecord) -> Bool {
        guard m.isAmbiguous else { return false }
        let labels = ([m.candidate] + m.contenders).prefix(5).map { "\"\($0.label)\"" }.joined(separator: ", ")
        r.result = "ambiguous: \(1 + m.contenders.count) matches (\(labels)); nothing done"
        return true
    }

    // MARK: switch to

    static func switchTo(_ spoken: String, _ r: inout ActionRecord) {
        let apps = runningApps()
        let cands = apps.enumerated().map { Candidate(label: $1.localizedName ?? "", order: $0, payload: $0) }
        guard let m = FuzzyMatcher.best(spoken, in: cands) else {
            r.result = "no-match"
            return
        }
        note(m, &r)
        if refuseIfAmbiguous(m, &r) { return }
        let app = apps[m.candidate.payload]
        // From a background accessory app, NSRunningApplication.activate is
        // advisory on macOS 14+ (cooperative activation) and can be ignored.
        // Setting AXFrontmost through accessibility is not. Try the polite
        // path, check, then force.
        _ = app.activate()
        if waitFrontmost(app) {
            r.method = "NSRunningApplication.activate"
            r.result = "ok"
            return
        }
        let err = AXElement.app(app.processIdentifier).set(kAXFrontmostAttribute, kCFBooleanTrue)
        if waitFrontmost(app) {
            r.method = "AXFrontmost"
            r.result = "ok"
        } else {
            r.method = "AXFrontmost"
            r.result = "failed: still not frontmost (AX \(err.name))"
        }
    }

    private static func waitFrontmost(_ app: NSRunningApplication, timeout: TimeInterval = 0.4) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        // Ask AX, not NSWorkspace: this runs off the main thread, where
        // NSWorkspace.frontmostApplication would not update.
        let ax = AXElement.app(app.processIdentifier)
        while Date() < deadline {
            if ax.bool(kAXFrontmostAttribute) == true { return true }
            Thread.sleep(forTimeInterval: 0.02)
        }
        return false
    }

    // MARK: window

    static func window(_ spoken: String, _ s: AXSnapshot, _ r: inout ActionRecord) {
        let cands = s.windowTitles.enumerated().map { Candidate(label: $1.title, order: $0, payload: $0) }
        guard let m = FuzzyMatcher.best(spoken, in: cands) else {
            r.result = s.windowTitles.isEmpty ? "no-match: app exposes no titled windows" : "no-match"
            return
        }
        note(m, &r)
        if refuseIfAmbiguous(m, &r) { return }
        let w = s.windowTitles[m.candidate.payload].element
        let raise = w.perform(kAXRaiseAction)
        let main = w.set(kAXMainAttribute, kCFBooleanTrue)
        r.method = "AXRaise(\(raise.name)) + AXMain(\(main.name))"
        r.result = raise == .success || main == .success ? "ok" : "failed"
    }

    // MARK: click

    static func click(_ spoken: String, _ s: AXSnapshot, _ r: inout ActionRecord) {
        let pressables = s.clickTargets
        let cands = pressables.enumerated().map { Candidate(label: $1.label ?? "", order: $0, payload: $0) }
        guard let m = FuzzyMatcher.best(spoken, in: cands) else {
            r.result = "no-match (\(pressables.count) labeled pressables)"
            return
        }
        note(m, &r)
        if refuseIfAmbiguous(m, &r) { return }
        let err = pressables[m.candidate.payload].element.perform(kAXPressAction)
        r.method = "AXPress"
        r.result = err == .success ? "ok" : "failed: \(err.name)"
    }

    // MARK: next / previous field

    static func stepField(forward: Bool, _ s: AXSnapshot, _ r: inout ActionRecord) {
        let inputs = s.textInputs
        let focused = s.app.flatMap { AXElement.app($0.processIdentifier).element(kAXFocusedUIElementAttribute) }
        let current = focused.flatMap { f in inputs.firstIndex { $0.element == f } }
        guard let next = stepFieldIndex(count: inputs.count, current: current, forward: forward) else {
            r.result = "no-match: no text inputs in front window"
            return
        }
        let node = inputs[next]
        r.matched = "\(node.role) \(node.label ?? "(unlabeled)") [\(next + 1)/\(inputs.count)]"
        let err = node.element.set(kAXFocusedAttribute, kCFBooleanTrue)
        r.method = "AXFocused"
        // Some apps accept the set but leave focus where it was; check.
        Thread.sleep(forTimeInterval: 0.05)
        let now = s.app.flatMap { AXElement.app($0.processIdentifier).element(kAXFocusedUIElementAttribute) }
        if err != .success {
            r.result = "failed: \(err.name)"
        } else if let now, now == node.element {
            r.result = "ok"
        } else {
            r.result = "failed: set succeeded but focus did not move"
        }
    }

    // MARK: type

    /// Types through synthesized key events carrying Unicode text, which works
    /// in native, web and terminal views alike. Needs Accessibility, not
    /// Input Monitoring.
    static func typeText(_ text: String, _ r: inout ActionRecord) {
        let src = CGEventSource(stateID: .hidSystemState)
        // CGEventKeyboardSetUnicodeString is reliable up to ~20 UTF-16 units.
        // Chunk on Character boundaries so emoji and other surrogate pairs
        // are never split.
        var chunks: [[UniChar]] = [[]]
        for ch in text {
            let u = Array(String(ch).utf16)
            if chunks[chunks.count - 1].count + u.count > 20 { chunks.append([]) }
            chunks[chunks.count - 1] += u
        }
        for var chunk in chunks where !chunk.isEmpty {
            for down in [true, false] {
                guard let ev = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: down) else {
                    r.result = "failed: CGEvent"
                    return
                }
                ev.flags = [] // the hotkey's Option is still physically held otherwise
                ev.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: &chunk)
                ev.post(tap: .cghidEventTap)
            }
        }
        r.method = "CGEvent unicode"
        r.result = "ok"
        r.matched = "\(text.count) chars"
    }

    private static func note<P>(_ m: Match<P>, _ r: inout ActionRecord) {
        r.matched = m.candidate.label
        r.score = (m.score * 1000).rounded() / 1000
        r.runnerUp = m.runnerUp?.label
    }
}
