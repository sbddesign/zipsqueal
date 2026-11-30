import AppKit
import AVFoundation
import ApplicationServices
import ZipsquealCore

/// Menu bar app. Hold the command key, speak, release: the transcript is
/// parsed as a command and acted on in whichever app was in front when you
/// pressed. Hold the dictation key instead and the transcript is typed.
final class AppController: NSObject, NSApplicationDelegate {
    enum Mode: String { case command, dictation }

    private var hotkeySpec: HotkeySpec
    private var dictationSpec: HotkeySpec
    /// `--hotkey` / `--dictation-hotkey` given on the command line: they win
    /// over the config file for this run.
    private let hotkeyOverride: HotkeySpec?
    private let dictationOverride: HotkeySpec?
    private let usePrompt: Bool
    /// The user's config (main thread). Each utterance takes a copy to `work`.
    private var config: Config
    private let store: ConfigStore
    /// Set by main before launch when the config file couldn't be used.
    var startupConfigError: String? {
        get { status.configError }
        set { status.configError = newValue }
    }
    /// What the status line and the "ready" readout are derived from. Main thread.
    private var status = AppStatus()
    /// Bumped on every successful reload; confirmations are bound to it.
    private var configRevision = 0
    /// Registered pair, and the one pending from reloads while a key is held.
    private var bindings: HotkeyBindings
    /// Say-it-twice for risky macros. `work` only.
    private var confirmGate = ConfirmGate()
    private var hotkeys: [HotKey] = []
    /// Hint overlay ("show numbers"). `overlay` and `escHotkey` are main
    /// thread; `hints` is what "pick N" acts on and lives on `work`.
    private let overlay = HintOverlay()
    private var escHotkey: HotKey?
    private var hints: HintSet?
    /// Dismisses hints from any thread without waiting for `work`.
    private let hintGeneration = HintGeneration()
    private var statusItem: NSStatusItem!
    private var barIcon: NSImage?
    private var statusLine: NSMenuItem!
    private let panel = ReadoutPanel()
    private let recorder = Recorder()
    private var transcriber: Transcriber?
    private let log = ActionLogFile()
    private let work = DispatchQueue(label: "zipsqueal.work")

    // Per-utterance state. `recording` and `busy` live on the main thread;
    // `snapshot` lives on `work`, a serial queue, so the snapshot taken at
    // press time is always finished before the release block reads it.
    private var recording = false
    private var mode = Mode.command
    /// True from key release until the action has run. Presses in that
    /// window are refused, so focus captured at press is never stale.
    private var busy = false
    private var snapshot: AXSnapshot?
    private var flagLog: [pid_t: String] = [:]
    /// Accessibility, re-checked every 2 s and on every key press. Main thread.
    private var axTrusted = false
    private var grantItem: NSMenuItem!
    /// Recent transcripts for History… (#23). Main thread.
    private let history: HistoryStore
    private lazy var historyWindow = HistoryWindow(store: history)

    init(config: Config, store: ConfigStore, hotkeyOverride: HotkeySpec?, dictationOverride: HotkeySpec?, usePrompt: Bool) {
        self.config = config
        self.store = store
        history = HistoryStore(limit: config.historyLimit)
        self.hotkeyOverride = hotkeyOverride
        self.dictationOverride = dictationOverride
        hotkeySpec = hotkeyOverride ?? config.commandHotkey
        dictationSpec = dictationOverride ?? config.dictationHotkey
        bindings = HotkeyBindings(registered: .init(command: hotkeySpec, dictation: dictationSpec))
        self.usePrompt = usePrompt
    }

    func applicationDidFinishLaunching(_ note: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        barIcon = MenuBarIcon.image()
        statusItem.button?.image = barIcon
        statusItem.button?.imagePosition = .imageLeading
        setBarMark("")
        let menu = NSMenu()
        menu.addItem(withTitle: "About Zipsqueal", action: #selector(showAbout), keyEquivalent: "").target = self
        menu.addItem(withTitle: "History…", action: #selector(showHistory), keyEquivalent: "").target = self
        menu.addItem(.separator())
        statusLine = NSMenuItem(title: "Starting…", action: nil, keyEquivalent: "")
        menu.addItem(statusLine)
        grantItem = NSMenuItem(title: "Grant Accessibility…", action: #selector(openAccessibilitySettings), keyEquivalent: "")
        grantItem.target = self
        grantItem.isHidden = true
        menu.addItem(grantItem)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Open action log", action: #selector(openLog), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Quit zipsqueal", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu

        // A stuck AX call must not freeze the app.
        AXUIElementSetMessagingTimeout(AXElement.systemWide.ref, 1.0)

        let trusted = AXIsProcessTrustedWithOptions(
            [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        axTrusted = trusted
        applyTrust(trusted, announce: false)
        // The grant can arrive (or vanish) while running: Settings toggled,
        // or a rebuild with an ad-hoc signature. Keep checking.
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.refreshTrust() }
        AVCaptureDevice.requestAccess(for: .audio) { ok in
            DispatchQueue.main.async { if !ok { self.setStatus("Microphone permission denied") } }
        }

        do {
            hotkeys = try makeHotkeys(hotkeySpec, dictationSpec)
            status.hotkeys = .init(command: hotkeySpec, dictation: dictationSpec)
        } catch {
            // Keep starting up: with the config watch running, saving a
            // working pair registers it without a relaunch (#14).
            bindings.didRegister(nil)
            status.hotkeys = nil
            status.hotkeyError = "\(error)"
            log.note("hotkeys failed at launch: \(error)")
        }
        if let e = status.configError { log.note(e) }
        showStatus(readout: true)
        // Live reload: edits to the config file apply without a relaunch.
        store.watch { [weak self] in self?.reloadConfig() }

        // Chromium/Electron apps build their full AX tree only when asked,
        // and build it asynchronously, so ask as soon as each one launches or
        // comes to the front, not at key press. Installed even when
        // Accessibility isn't granted yet: owner run 1 launched untrusted
        // and was granted later, which left these observers off (#4).
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didActivateApplicationNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                if let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication {
                    self?.flagIfChromium(app)
                }
            }
        }
        Actions.runningApps().forEach(flagIfChromium)

        // Numbers are drawn over one app's window: close them when another
        // app comes to the front.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let self, let pid = self.overlay.pid,
                  let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.processIdentifier != pid else { return }
            self.dismissHintsNow()
        }

        showStatus(readout: false)
        work.async {
            do {
                let t = try Transcriber()
                DispatchQueue.main.async {
                    self.transcriber = t
                    // From the state *now*: hotkeys or the config may have
                    // changed while the model loaded.
                    self.status.modelLoaded = true
                    self.showStatus(readout: true)
                }
            } catch {
                DispatchQueue.main.async {
                    self.status.modelError = "\(error)"
                    self.showStatus(readout: true)
                }
            }
        }
        log.note("launch hotkey=\(hotkeySpec) dictation_hotkey=\(dictationSpec) prompt=\(usePrompt) ax_trusted=\(trusted) log=\(log.url.path)")
        if let e = history.fileError {
            // e.g. history is off but the old file couldn't be deleted.
            log.note("history failed: \(e)")
            panel.show("History: \(e)\nOpen the menu → History… to retry.", state: .error)
        }
    }

    /// Sets the flags on every launch and activation, not once per pid:
    /// setting is cheap and idempotent, and re-asserting it covers an app
    /// that ignored an early set (e.g. made before its window existed).
    /// Logged once per pid, or again if the result changes.
    private func flagIfChromium(_ app: NSRunningApplication) {
        guard AXFlags.isChromiumFamily(app) else { return }
        let pid = app.processIdentifier
        let r = AXFlags.enable(pid: pid)
        let summary = "manual=\(r.manual.name) enhanced=\(r.enhanced.name)"
        if flagLog[pid] != summary {
            flagLog[pid] = summary
            log.note("ax-flag \(app.bundleIdentifier ?? "?") pid=\(pid) \(AXFlags.electronVersion(app).map { "electron=\($0) " } ?? "")\(summary)")
        }
    }

    /// Runs on `work`. Hint commands and macros are handled here because
    /// they share state (the overlay, the confirm gate); everything else goes
    /// to `Actions`.
    private func runOnWork(_ cmd: Command, _ snap: AXSnapshot, _ cfg: Config, _ rev: Int, _ r: inout ActionRecord) {
        if case .macro = cmd {} else { confirmGate.reset() } // anything else in between disarms a confirm
        switch cmd {
        case let .macro(i):
            guard cfg.commands.indices.contains(i) else {
                r.result = "failed: macro #\(i) is gone (config reloaded?)"
                return
            }
            let m = cfg.commands[i]
            r.matched = m.displayName
            guard let target = snap.app else {
                confirmGate.reset()
                r.result = "cancelled: no front app at key press"
                return
            }
            if m.confirm {
                // Bound to this config revision, this macro and this app: a
                // reload or an app switch in between means say it twice again.
                let key = ConfirmGate.Key(revision: rev, macro: m, targetPID: target.processIdentifier)
                guard confirmGate.confirm(key, now: Double(monotonicMs()) / 1000) else {
                    r.result = "refused: say “\(m.displayName)” again within \(Int(Config.confirmSeconds)) s to run it"
                    return
                }
            } else {
                confirmGate.reset() // an unconfirmed macro in between disarms too
            }
            switch m.run {
            case let .keys(combo):
                // Keys go to the app that was in front at key press, and only
                // if it still is.
                guard let app = snap.app, Actions.focusedApp()?.processIdentifier == app.processIdentifier else {
                    r.result = "cancelled: front app changed since key press; keys not sent"
                    return
                }
                Actions.sendKeys(combo, toPID: app.processIdentifier, &r)
            case let .action(c):
                runOnWork(c, snap, cfg, rev, &r)
                r.method = "macro → \(c.logName)" + (r.method.map { ": \($0)" } ?? "")
            }
        case .showNumbers:
            guard let h = HintSet.build(from: snap, generation: hintGeneration.next()) else {
                r.result = "no-match: nothing to number in the front window"
                return
            }
            hints = h
            r.matched = "\(h.items.count) numbers in \(h.appName)"
            r.method = "overlay"
            r.result = "ok"
            DispatchQueue.main.async { self.showOverlay(h) }
        case .about:
            r.result = "ok"
            r.method = "about panel"
            DispatchQueue.main.async { About.show() }
        case .showHistory:
            r.result = "ok"
            r.method = "history window"
            DispatchQueue.main.async { self.showHistory() }
        case .copyLast:
            r.method = "clipboard"
            // One main-queue step (check, lookup, clipboard write), so a
            // Clear or config reload can't land in between. `history` is
            // main-thread state; this queue never blocks main.
            let outcome = DispatchQueue.main.sync {
                self.history.copyLast { text in
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                }
            }
            switch outcome {
            case let .success(last):
                r.matched = last.text.count > 60 ? String(last.text.prefix(57)) + "…" : last.text
                r.result = "ok"
            case .failure(.off):
                r.result = "no-match: history is off (historyLimit is 0)"
            case .failure(.empty):
                r.result = "no-match: nothing transcribed yet"
            }
        case .hideNumbers:
            r.result = hints == nil ? "skipped: no numbers shown" : "ok"
            r.method = "overlay"
            dropHints()
        case let .pick(n):
            guard let h = hints, hintGeneration.isCurrent(h.generation) else {
                hints = nil
                r.result = "no-match: no numbers shown; say \"show numbers\" first"
                return
            }
            // Live checks (app, window, target position, dismiss token)
            // happen inside pick, immediately before pressing. A number that
            // doesn't exist keeps the overlay up for another try.
            let keep = h.pick(n, live: hintGeneration, &r)
            if !keep { dropHints() }
        case .escape where hints != nil:
            // With numbers up, "escape" closes them instead of sending Esc.
            r.result = "ok"
            r.method = "overlay closed"
            dropHints()
        default:
            Actions.run(cmd, snapshot: snap, record: &r)
        }
    }

    /// On `work`: forget the hints and take the overlay down.
    private func dropHints() {
        hintGeneration.invalidate()
        hints = nil
        DispatchQueue.main.async { self.hideOverlay() }
    }

    /// From the main thread (Esc key, app switch): dismiss at once. The
    /// token flips before anything queued on `work` runs, so a pending
    /// "pick" sees the set as dismissed.
    private func dismissHintsNow() {
        hintGeneration.invalidate()
        hideOverlay()
        work.async { self.hints = nil }
    }

    private func showOverlay(_ h: HintSet) {
        // Esc or an app switch may have dismissed this set between `work`
        // building it and this main-thread hop.
        guard hintGeneration.isCurrent(h.generation) else { return }
        overlay.show(h)
        if escHotkey == nil {
            do {
                escHotkey = try HotKey(HotkeySpec.escapeKey, id: 3, onPress: { [weak self] in
                    self?.dismissHintsNow()
                }, onRelease: {})
            } catch {
                log.note("esc hotkey unavailable while numbers are shown: \(error)")
            }
        }
    }

    private func hideOverlay() {
        overlay.hide()
        escHotkey = nil // unregisters, so Esc reaches apps again
    }

    private func makeHotkeys(_ command: HotkeySpec, _ dictation: HotkeySpec) throws -> [HotKey] {
        [
            try HotKey(command, id: 1, onPress: { [weak self] in self?.pressed(.command) },
                       onRelease: { [weak self] in self?.released(.command) }),
            try HotKey(dictation, id: 2, onPress: { [weak self] in self?.pressed(.dictation) },
                       onRelease: { [weak self] in self?.released(.dictation) }),
        ]
    }

    /// Main thread. A bad file keeps the last good config; new hotkeys that
    /// can't be registered keep the old ones. Either way the readout says why.
    private func reloadConfig() {
        switch store.load() {
        case let .failure(e):
            let first = e.issues.first.map(\.description) ?? "invalid"
            log.note("config reload failed, kept the last good config: \(e.issues.map(\.description).joined(separator: " | "))")
            status.configError = "config.json: \(first) (kept the last good config; run `zipsqueal config check`)"
            panel.show("config.json: \(first)\n(kept the last good config; run `zipsqueal config check`)", state: .error)
        case let .success(new):
            var note = "config reloaded"
            let desired = HotkeyBindings.Pair(command: hotkeyOverride ?? new.commandHotkey,
                                              dictation: dictationOverride ?? new.dictationHotkey)
            // Every reload replaces any pending pair, so release applies what
            // the file says now (not an earlier save from the same hold).
            switch bindings.reload(desired: desired, keyHeld: recording) {
            case .keep: break
            case let .deferred(p): note += "; new hotkeys \(p.command) / \(p.dictation) apply when you let go"
            case let .apply(p): note += "; " + applyHotkeys(p.command, p.dictation)
            }
            config = new
            configRevision += 1
            history.setLimit(new.historyLimit)
            if let e = history.fileError { note += "; history failed: \(e)" }
            log.note(note)
            panel.show(note, state: note.contains("failed") || note.contains("NO hotkeys") ? .error : .done)
            status.configError = nil // fixed by this save
            showStatus(readout: false)
        }
    }

    /// Main thread, never while a key is held. Swaps the registered pair and
    /// returns what actually happened, including a failed rollback.
    private func applyHotkeys(_ cmd: HotkeySpec, _ dict: HotkeySpec) -> String {
        let old = (hotkeySpec, dictationSpec)
        hotkeys = [] // unregister the old pair first: re-registering a combo in use fails
        do {
            hotkeys = try makeHotkeys(cmd, dict)
            hotkeySpec = cmd
            dictationSpec = dict
            bindings.didRegister(.init(command: cmd, dictation: dict))
            status.hotkeys = .init(command: cmd, dictation: dict)
            status.hotkeyError = nil
            showStatus(readout: false)
            return "hotkeys now \(cmd) / \(dict)"
        } catch let newError {
            do {
                hotkeys = try makeHotkeys(old.0, old.1)
                bindings.didRegister(.init(command: old.0, dictation: old.1))
                status.hotkeys = .init(command: old.0, dictation: old.1)
                status.hotkeyError = nil
                showStatus(readout: false)
                return "new hotkeys failed (\(newError)); kept \(old.0) / \(old.1)"
            } catch let oldError {
                hotkeys = []
                // Nothing is registered now, so the next valid save (even of
                // the old pair) tries again (#14).
                bindings.didRegister(nil)
                status.hotkeys = nil
                status.hotkeyError = "\(newError); restoring the old pair: \(oldError)"
                showStatus(readout: false)
                return "new hotkeys failed (\(newError)) and restoring \(old.0) / \(old.1) failed too (\(oldError)): NO hotkeys are registered; save a working pair in the config or relaunch zipsqueal"
            }
        }
    }

    /// After a key is released: apply hotkeys from a reload that arrived
    /// while it was held.
    private func applyPendingHotkeys() {
        guard !recording, let p = bindings.released() else { return }
        let note = applyHotkeys(p.command, p.dictation)
        log.note("config: " + note)
        panel.show(note, state: note.contains("failed") ? .error : .done)
    }

    /// Re-reads AXIsProcessTrusted and updates the menu bar if it changed.
    @discardableResult
    private func refreshTrust() -> Bool {
        let now = AXIsProcessTrusted()
        if now != axTrusted {
            axTrusted = now
            applyTrust(now, announce: true)
        }
        return now
    }

    private func applyTrust(_ trusted: Bool, announce: Bool) {
        status.axTrusted = trusted
        if statusLine != nil { showStatus(readout: false) }
        grantItem.isHidden = trusted
        if !recording { setBarMark(trusted ? "" : "⚠") }
        if trusted {
            if announce {
                log.note("accessibility granted")
                panel.show("Accessibility granted.", state: .done)
                // Flags set while untrusted all failed with apiDisabled.
                Actions.runningApps().forEach(flagIfChromium)
            }
        } else {
            if announce {
                log.note("accessibility lost")
                panel.show(Readout.accessibilityMissing, state: .error)
            }
        }
    }

    @objc private func openAccessibilitySettings() {
        // Deep link to Privacy & Security > Accessibility.
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    private func setStatus(_ s: String) { statusLine.title = s }

    /// Status line (and optionally the readout) from `status`, never from
    /// whatever happened last.
    private func showStatus(readout: Bool) {
        setStatus(status.statusLine)
        if readout {
            let r = status.readout
            panel.show(r.text, state: r.state)
        }
    }

    /// The menu bar shows the mark (or "zsq" if it can't be drawn) plus a state
    /// sign: ● command, ✎ dictation, … working, ⚠ no Accessibility.
    private func setBarMark(_ sign: String) {
        guard let button = statusItem.button else { return }
        if barIcon != nil {
            button.title = sign.isEmpty ? "" : " \(sign)"
        } else {
            button.title = sign.isEmpty ? "zsq" : "zsq \(sign)"
        }
    }

    @objc private func showAbout() { About.show() }

    @objc private func showHistory() {
        history.onChange = { [weak self] in self?.historyWindow.reload() }
        historyWindow.show()
    }

    /// Opening the app again (Finder, Spotlight, `open`) while it runs
    /// shows About: a way in when the menu bar item is hidden (#19).
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        About.show()
        return false
    }

    @objc private func openLog() { NSWorkspace.shared.open(log.url) }

    // MARK: utterance

    private func pressed(_ mode: Mode) {
        guard !recording else { return } // key repeat, or the other key while one is held
        guard transcriber != nil else {
            panel.show("zipsqueal: model not loaded", state: .error)
            return
        }
        refreshTrust() // so the result below can't blame "no focused element" on a missing grant
        guard !busy else {
            panel.show("Busy: still working on the last command. Not listening; press again when this goes away.", state: .refused)
            log.note("press refused: busy")
            return
        }
        // Capture the intended recipient now, before the mic starts: this is
        // where dictation is allowed to go. Synchronous AX reads, bounded by
        // the 1 s messaging timeout.
        let front = Actions.focusedApp()
        let focusedAtPress = front.flatMap { AXElement.app($0.processIdentifier).element(kAXFocusedUIElementAttribute) }
        recording = true
        self.mode = mode
        setBarMark(mode == .command ? "●" : "✎")
        do { try recorder.start() } catch {
            recording = false
            setBarMark("")
            panel.show("Mic: \(error)", state: .error)
            return
        }
        panel.show(mode == .command ? "Listening for a command…" : "Dictating…", state: .listening)

        // Walk the front window's AX tree while you talk, so the work is
        // done by the time you let go. `work` is idle here (presses are
        // refused while busy), so this starts at once.
        work.async {
            var snap = AXSnapshot.take(app: front, focusedAtPress: focusedAtPress)
            // A Chromium/Electron window that is still a bare shell: set the
            // flag again and give the tree up to 1.5 s to fill in while you
            // talk. This delays the action only in that case.
            if let front, snap.nodes.count < electronShellThreshold, AXFlags.isChromiumFamily(front) {
                let start = DispatchTime.now()
                _ = AXFlags.enable(pid: front.processIdentifier)
                let result = TreePoll(intervalMs: 150, timeoutMs: 1500, stableSamples: 2).run(
                    baseline: snap.nodes.count,
                    sample: { let s = AXSnapshot.take(app: front, focusedAtPress: focusedAtPress); return (s.nodes.count, s) },
                    nowMs: monotonicMs,
                    sleepMs: { Thread.sleep(forTimeInterval: Double($0) / 1000) })
                snap = result.last
                snap.refillMs = ms(since: start)
            }
            self.snapshot = snap
        }
    }

    private func released(_ mode: Mode) {
        guard recording, mode == self.mode, let transcriber else { return }
        recording = false
        // Not inside the Carbon release callback: that would unregister the
        // very hotkey whose event is being handled.
        if bindings.pending != nil { DispatchQueue.main.async { self.applyPendingHotkeys() } }
        busy = true
        setBarMark("…")
        let releasedAt = DispatchTime.now()
        let samples = recorder.stop()
        let firstAudio = recorder.firstBufferMs
        panel.show("Transcribing…", state: .working)

        let appNames = Actions.runningApps().compactMap(\.localizedName)
        let cfg = config
        let rev = configRevision
        // The vocabulary prompt helps commands and would bias dictation.
        let prompt = usePrompt && mode == .command
            ? vocabularyPrompt(appNames: appNames, extra: cfg.vocabulary) : nil
        let grammar = CommandGrammar(config: cfg, prompt: prompt)
        work.async {
            let text = transcriber.transcribe(samples, prompt: prompt)
            let tText = ms(since: releasedAt)
            let snap = self.snapshot ?? AXSnapshot.take(app: nil)
            self.snapshot = nil
            // A tap shorter than this is padded to 1 s of silence, and whisper
            // then tends to invent "Thank you." or "you". Drop recordings
            // that are too short or too quiet to hold speech.
            let gate = AudioGate.check(samples, sampleRate: Recorder.sampleRate)
            let cmd: Command = gate != .speech ? .empty
                : mode == .command ? grammar.parse(text, appNames: appNames, frontApp: snap.app?.localizedName)
                : CommandParser.dictation(text)
            var r = ActionRecord(time: Date(), transcript: text, command: cmd.logName, result: "")
            r.target = cmd.target
            r.frontApp = snap.app?.localizedName
            r.frontBundleID = snap.app?.bundleIdentifier
            r.timings.pressToFirstAudioMs = firstAudio.map(round1)
            r.timings.audioMs = round1(Double(samples.count) / Recorder.sampleRate * 1000)
            r.audioPeakRMS = (AudioGate.peakRMS(samples, sampleRate: Recorder.sampleRate) * 10000).rounded() / 10000
            if gate != .speech { r.result = "skipped: audio \(gate)" }
            r.timings.snapshotMs = round1(snap.elapsedMs)
            r.timings.snapshotElements = snap.nodes.count
            r.timings.refillMs = snap.refillMs.map(round1)
            r.timings.releaseToTranscriptMs = round1(tText)
            // Missing Accessibility makes every AX read come back empty, which
            // would surface as "no focused element" or "nothing to number".
            // Say what is really wrong instead.
            if cmd.needsAccessibility && !AXIsProcessTrusted() {
                r.result = "needs Accessibility (not granted); nothing done"
            } else {
                self.runOnWork(cmd, snap, cfg, rev, &r)
            }
            r.timings.releaseToActionMs = round1(ms(since: releasedAt))
            DispatchQueue.main.async {
                self.busy = false
                self.setBarMark(self.axTrusted ? "" : "⚠")
                // History off means no transcript text is stored anywhere.
                self.log.write(self.history.limit == 0 ? r.redactedForLog() : r)
                if let e = HistoryEntry.from(r, mode: mode.rawValue) { self.history.append(e) }
                let out = Readout.render(r)
                self.panel.show(out.text, state: out.state)
            }
        }
    }

}

func ms(since t: DispatchTime) -> Double { Double(DispatchTime.now().uptimeNanoseconds - t.uptimeNanoseconds) / 1e6 }
func round1(_ x: Double) -> Double { (x * 10).rounded() / 10 }

/// Appends JSONL records to ~/Library/Logs/zipsqueal/actions.jsonl and echoes
/// them to stdout.
final class ActionLogFile {
    let url: URL

    init() {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/zipsqueal")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        url = dir.appendingPathComponent("actions.jsonl")
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil)
        }
    }

    func write(_ r: ActionRecord) { append(r.jsonLine()) }

    /// Non-action lines (launch, errors) as {"note": …}.
    func note(_ s: String) {
        let data = (try? JSONSerialization.data(withJSONObject: ["note": s, "time": ISO8601DateFormatter().string(from: Date())],
                                                options: [.sortedKeys])) ?? Data()
        append(String(decoding: data, as: UTF8.self))
    }

    private func append(_ line: String) {
        print(line)
        fflush(stdout)
        // Recreate the log if the user deleted it while zipsqueal runs.
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil)
        }
        guard let h = try? FileHandle(forWritingTo: url) else { return }
        defer { try? h.close() }
        _ = try? h.seekToEnd()
        try? h.write(contentsOf: Data((line + "\n").utf8))
    }
}

