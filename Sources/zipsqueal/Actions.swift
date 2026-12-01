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
            if r.result.isEmpty { r.result = "skipped: empty" } // keep an audio-gate reason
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
        case .escape:
            escape(snapshot, &r)
        case .unfocus:
            unfocus(snapshot, &r)
        case let .noMatch(text):
            r.result = "no-match: nothing done" + hint(for: text, snapshot)
        case let .select(label):
            select(label, snapshot, &r)
        case let .moveFocus(forward, count):
            moveFocus(forward: forward, count: count, snapshot, &r)
        case .activate:
            activate(snapshot, &r)
        case .showNumbers, .hideNumbers, .pick, .macro, .about, .showHistory, .showSettings, .copyLast:
            // Handled by AppController, which owns the overlay.
            r.result = "failed: hint command reached Actions.run"
        }
    }

    /// Commands first means plain speech does nothing. If it names
    /// something on screen, say which command would have reached it.
    static func hint(for text: String, _ s: AXSnapshot) -> String {
        let targets = s.clickTargets.enumerated().map { Candidate(label: $1.label ?? "", order: $0, payload: $0) }
        if let m = FuzzyMatcher.best(text, in: targets, threshold: 0.8), !m.isAmbiguous {
            return " (to press \"\(m.candidate.label)\", say \"click \(m.candidate.label)\")"
        }
        let windows = s.windowTitles.enumerated().map { Candidate(label: $1.title, order: $0, payload: $0) }
        if let m = FuzzyMatcher.best(text, in: windows, threshold: 0.8), !m.isAmbiguous {
            return " (to raise that window, say \"window …\")"
        }
        return " (to type it, hold the dictation key or say \"type …\")"
    }

    // MARK: escape / unfocus

    /// Esc goes to whatever has focus, so only send it if the app in front
    /// is still the one from key press. Esc is safe in an app with no AX
    /// focus (Finder), unlike typed text, so the element is not checked.
    static func escape(_ s: AXSnapshot, _ r: inout ActionRecord) {
        guard let app = s.app, focusedApp()?.processIdentifier == app.processIdentifier else {
            r.result = "cancelled: front app changed since key press; Esc not sent"
            return
        }
        postKey(53, toPID: app.processIdentifier, &r) // kVK_Escape, to that app only
        r.method = "CGEvent Esc (to pid)"
    }

    /// Takes focus out of the field focused at key press. AX has no "blur"
    /// action, and apps honour different requests (owner run 2: Esc alone
    /// left the Hermes input focused). Tries, in order, and verifies each by
    /// re-reading the app's focused element:
    ///   1. AXFocused = false on the field
    ///   2. the app's AXFocusedUIElement = the window
    ///   3. AXFocused = true on the AXWebArea the field sits in (web/Electron)
    ///   4. Shift-Tab, only for a field inside a web area, where it moves
    ///      focus to the previous control instead of typing anything
    /// The log's `method` lists every attempt, so per-app results can be
    /// read straight from a live run.
    static func unfocus(_ s: AXSnapshot, _ r: inout ActionRecord) {
        guard let app = s.app else {
            r.result = "no-match: no front app at key press"
            return
        }
        // Nothing to leave (#29: a second "unfocus" in Hermes found focus on
        // the page, where the first had put it, and reported "unsupported").
        // A failed read is not "nothing focused" (#32 review).
        let field: AXElement
        switch unfocusStart(s.focusReadAtPress, roles: { ($0.readableRole, $0.subrole) }) {
        case let .leave(e):
            field = e
        case let .alreadyOff(e):
            r.matched = "\(e.role) \(e.label ?? "")"
            r.method = "none needed"
            r.result = "ok (already unfocused: focus is on \(describe(e)), not a text field)"
            return
        case .nothingFocused:
            r.method = "none needed"
            r.result = "ok (already unfocused: nothing has focus)"
            return
        case let .unknown(why):
            r.result = "unsupported: couldn't read what had focus at key press (\(why)); nothing done"
            return
        }
        let pid = app.processIdentifier
        let axApp = AXElement.app(pid)
        r.matched = "\(field.role) \(field.label ?? "")"
        var tried: [String] = []

        /// Destination unchanged since key press? Checked before every step.
        func precheck() -> UnfocusPrecheck {
            unfocusPrecheck(pid: pid, livePID: focusedApp()?.processIdentifier,
                            window: s.window, liveWindow: axApp.element(kAXFocusedWindowAttribute),
                            field: field, liveFocused: axApp.focusRead())
        }
        /// After a step: did focus leave the field? A failed read is "unknown",
        /// never success.
        func outcome(_ name: String, _ err: AXError) -> Bool {
            guard err == .success else {
                tried.append("\(name): \(err.name)")
                return false
            }
            Thread.sleep(forTimeInterval: 0.08)
            switch focusLeft(field, axApp.focusRead()) {
            case true?: tried.append("\(name): moved"); return true
            case false?: tried.append("\(name): accepted, focus stayed"); return false
            case nil: tried.append("\(name): accepted, focus unreadable"); return false
            }
        }
        func finish(ok how: String?) {
            r.method = tried.joined(separator: "; ")
            r.result = how.map { "ok (\($0))" }
                ?? "unsupported: \(app.localizedName ?? "app") kept focus on \(field.role); try \"escape\", or just say an app name"
        }
        /// Runs one step if the destination is still right; false = stop.
        func step(_ name: String, _ run: () -> AXError) -> Bool? {
            let pc = precheck()
            guard pc == .proceed else {
                tried.append("\(name): skipped (\(pc))")
                r.method = tried.joined(separator: "; ")
                r.result = "cancelled: \(pc == .appChanged ? "another app" : pc == .windowChanged ? "another window" : pc == .fieldChanged ? "another field" : "an unreadable focus") since key press; nothing more sent"
                return nil
            }
            return outcome(name, run())
        }

        guard let s1 = step("AXFocused=false", { field.set(kAXFocusedAttribute, kCFBooleanFalse) }) else { return }
        if s1 { return finish(ok: "AXFocused=false") }
        if let window = s.window {
            guard let s2 = step("focus window", { axApp.set(kAXFocusedUIElementAttribute, window.ref) }) else { return }
            if s2 { return finish(ok: "focus window") }
        }
        // The web area the field is in, from the press-time tree.
        let webArea: AXElement? = s.nodes.firstIndex { $0.element == field }.flatMap { i in
            var p = s.nodes[i].parent
            while let pi = p {
                if s.nodes[pi].role == "AXWebArea" { return s.nodes[pi].element }
                p = s.nodes[pi].parent
            }
            return nil
        }
        if let webArea {
            guard let s3 = step("focus web area", { webArea.set(kAXFocusedAttribute, kCFBooleanTrue) }) else { return }
            if s3 { return finish(ok: "focus web area") }
            // Shift-Tab, delivered to this process only, never globally.
            guard let s4 = step("Shift-Tab", {
                var kr = ActionRecord(time: Date(), transcript: "", command: "", result: "")
                postKey(48, flags: .maskShift, toPID: pid, &kr) // kVK_Tab
                return kr.result == "ok" ? .success : .failure
            }) else { return }
            if s4 { return finish(ok: "Shift-Tab") }
        }
        finish(ok: nil)
    }

    /// A config macro's keys, to the front app at key press only.
    static func sendKeys(_ combo: HotkeySpec, toPID pid: pid_t, _ r: inout ActionRecord) {
        var flags: CGEventFlags = []
        if combo.modifiers & HotkeySpec.cmdKey != 0 { flags.insert(.maskCommand) }
        if combo.modifiers & HotkeySpec.shiftKey != 0 { flags.insert(.maskShift) }
        if combo.modifiers & HotkeySpec.optionKey != 0 { flags.insert(.maskAlternate) }
        if combo.modifiers & HotkeySpec.controlKey != 0 { flags.insert(.maskControl) }
        postKey(CGKeyCode(combo.keyCode), flags: flags, toPID: pid, &r)
        r.method = "keys \(combo) (to pid)"
    }

    /// Posts a key press. With `toPID` it goes to that process only
    /// (CGEvent.postToPid), so a focus change in between can't redirect it.
    /// A single key press (optionally with Shift) to one process.
    static func postKeyTo(_ pid: pid_t, _ code: UInt16, shift: Bool, option: Bool = false, _ r: inout ActionRecord) {
        var flags: CGEventFlags = []
        if shift { flags.insert(.maskShift) }
        if option { flags.insert(.maskAlternate) }
        postKey(CGKeyCode(code), flags: flags, toPID: pid, &r)
    }

    private static func postKey(_ code: CGKeyCode, flags: CGEventFlags = [], toPID: pid_t? = nil, _ r: inout ActionRecord) {
        let src = CGEventSource(stateID: .hidSystemState)
        for down in [true, false] {
            guard let ev = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: down) else {
                r.result = "failed: CGEvent"
                return
            }
            ev.flags = flags // exactly these; the hotkey's modifiers may still be physically held
            if let toPID { ev.postToPid(toPID) } else { ev.post(tap: .cghidEventTap) }
        }
        r.result = "ok"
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
        // The AX fallback needs the Accessibility grant.
        guard AXIsProcessTrusted() else {
            r.method = "NSRunningApplication.activate"
            r.result = "failed: not frontmost after activate (the AXFrontmost fallback needs Accessibility, not granted)"
            return
        }
        let err = AXElement.app(app.processIdentifier).set(kAXFrontmostAttribute, kCFBooleanTrue)
        r.method = "AXFrontmost"
        r.result = waitFrontmost(app) ? "ok" : "failed: still not frontmost (AXFrontmost: \(err.name))"
    }

    /// Waits for `app` to be frontmost, as NSWorkspace sees it. AX can't
    /// be the judge: without the Accessibility grant every AX read fails,
    /// and owner run 2 logged working switches as "still not frontmost".
    /// This runs on the work queue, so the read hops to the main thread,
    /// where NSWorkspace keeps frontmostApplication current. The main
    /// thread never waits on the work queue, so this can't deadlock.
    private static func waitFrontmost(_ app: NSRunningApplication, timeout: TimeInterval = 0.6) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let front = DispatchQueue.main.sync { NSWorkspace.shared.frontmostApplication?.processIdentifier }
            if front == app.processIdentifier { return true }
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
        var pick = m.candidate.payload
        if m.isAmbiguous {
            // Same control twice (Buzz's channel and thread "Send message"):
            // press the one beside the focused element, if exactly one is.
            let tied = [m.candidate] + m.contenders
            let nodeIdx = s.clickTargetIndices
            if let best = TreeWalk.breakTie(labels: tied.map(\.label), nodes: tied.map { nodeIdx[$0.payload] },
                                            focused: s.focusedIndex, parent: s.nodes.map(\.parent),
                                            isTextInput: s.nodes.map(\.isTextInput)),
               let p = tied.first(where: { nodeIdx[$0.payload] == best })?.payload {
                pick = p
                r.method = "nearest to focus of \(tied.count); "
            } else if refuseIfAmbiguous(m, &r) {
                return
            }
        }
        let err = pressables[pick].element.perform(kAXPressAction)
        r.method = (r.method ?? "") + "AXPress"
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
