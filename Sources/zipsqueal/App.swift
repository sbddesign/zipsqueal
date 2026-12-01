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
    /// Silero gate (#33). Nil when its model isn't installed: the volume
    /// check alone decides, as before.
    private var voiceDetector: VoiceDetector?
    private let log = ActionLogFile()
    private let work = DispatchQueue(label: "zipsqueal.work")

    // Per-utterance state. `recording` and `busy` live on the main thread;
    // `snapshot` lives on `work`, a serial queue, so the snapshot taken at
    // press time is always finished before the release block reads it.
    private var recording = false
    private var mode = Mode.command
    /// Hold/toggle state for both keys (Core, tested). Main thread.
    private var ptt = PushToTalk()
    private var toggleTimer: Timer?
    /// Was the recording in progress started in toggle mode.
    private var recordingIsToggle = false
    /// Hotkeys unregistered while the Settings window records keys.
    private var hotkeysSuspended = false
    private var settings: SettingsWindow?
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
        ptt = PushToTalk(command: config.commandMode, dictation: config.dictationMode)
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
        // The menu bar lays items out after launch; check where the Z landed
        // once it has settled.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.checkNotch() }
        menu.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",").target = self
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
            do {
                let v = try VoiceDetector()
                DispatchQueue.main.async { self.voiceDetector = v }
            } catch {
                DispatchQueue.main.async {
                    self.log.note("voice detector off: \(error); the volume check alone gates recordings")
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
        case .showSettings:
            r.result = "ok"
            r.method = "settings window"
            DispatchQueue.main.async { self.showSettings() }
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
        syncEscape()
    }

    private func hideOverlay() {
        overlay.hide()
        syncEscape()
    }

    /// The bare Esc key is grabbed only while something wants it: the number
    /// overlay, or a toggle-mode recording (Esc discards it). Otherwise it
    /// belongs to the apps. One registration serves both. Deferred to the
    /// next main-loop turn, never inside a Carbon callback (unregistering
    /// the hotkey whose event is being handled).
    private func syncEscape() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let wanted = self.ptt.wantsEscape || self.overlay.isVisible
            if wanted, self.escHotkey == nil {
                do {
                    self.escHotkey = try HotKey(HotkeySpec.escapeKey, id: 3, onPress: { [weak self] in self?.escPressed() },
                                                onRelease: {})
                } catch {
                    self.log.note("esc hotkey unavailable: \(error)")
                }
            } else if !wanted, self.escHotkey != nil {
                self.escHotkey = nil // unregisters, so Esc reaches apps again
            }
        }
    }

    private func escPressed() {
        if ptt.wantsEscape { handle(ptt.cancel()) } else { dismissHintsNow() }
    }

    // MARK: push-to-talk keys

    private func pttKey(_ m: Mode) -> PushToTalk.Key { m == .command ? .command : .dictation }
    private func mode(of k: PushToTalk.Key) -> Mode { k == .command ? .command : .dictation }
    private func nowSeconds() -> Double { Double(monotonicMs()) / 1000 }

    private func keyDown(_ m: Mode) { handle(ptt.keyDown(pttKey(m), now: nowSeconds())) }
    private func keyUp(_ m: Mode) { handle(ptt.keyUp(pttKey(m))) }

    /// Carries out what the push-to-talk state machine decided.
    private func handle(_ e: PushToTalk.Effect) {
        switch e {
        case .none: break
        case let .start(k):
            if !startRecording(mode(of: k)) { ptt.failed() }
        case let .finish(k, timedOut):
            finishRecording(mode(of: k), timedOut: timedOut)
        case let .discard(k):
            discardRecording(mode(of: k))
        case let .startSession(k):
            if !startSession(mode(of: k)) { ptt.failed() }
        case let .endSession(_, timedOut):
            endSession(reason: timedOut ? "time limit" : "key")
        }
        syncEscape()
        syncToggleTimer()
    }

    /// While a toggle recording runs, check its length cap.
    private func syncToggleTimer() {
        if ptt.wantsTick {
            guard toggleTimer == nil else { return }
            toggleTimer = commonModesTimer(interval: 0.25) { [weak self] in
                guard let self else { return }
                self.handle(self.ptt.tick(now: self.nowSeconds()))
            }
        } else {
            toggleTimer?.invalidate()
            toggleTimer = nil
        }
    }

    /// Esc or "cancel" during a toggle recording: stop the mic, keep nothing.
    private func discardRecording(_ mode: Mode) {
        guard recording, mode == self.mode else { return }
        // Also called by abort() mid-hold; make sure the timer stops too.
        recording = false
        _ = recorder.stop()
        work.async { self.snapshot = nil }
        setBarMark(axTrusted ? "" : "⚠")
        panel.show("Cancelled: recording discarded", state: .refused)
        log.note("recording discarded (\(mode.rawValue), \(recordingIsToggle ? "toggle" : "hold"))")
        if bindings.pending != nil { DispatchQueue.main.async { self.applyPendingHotkeys() } }
    }

    private func makeHotkeys(_ command: HotkeySpec, _ dictation: HotkeySpec) throws -> [HotKey] {
        [
            try HotKey(command, id: 1, onPress: { [weak self] in self?.keyDown(.command) },
                       onRelease: { [weak self] in self?.keyUp(.command) }),
            try HotKey(dictation, id: 2, onPress: { [weak self] in self?.keyDown(.dictation) },
                       onRelease: { [weak self] in self?.keyUp(.dictation) }),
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
            switch bindings.reload(desired: desired, keyHeld: recording || hotkeysSuspended) {
            case .keep: break
            case let .deferred(p): note += "; new hotkeys \(p.command) / \(p.dictation) apply when you let go"
            case let .apply(p): note += "; " + applyHotkeys(p.command, p.dictation)
            }
            config = new
            ptt.modes = [.command: new.commandMode, .dictation: new.dictationMode] // from the next recording on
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
        ptt.keysReregistered()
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
        guard !recording, !hotkeysSuspended, let p = bindings.released() else { return }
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

    // MARK: Notch

    private var notchNoticeShown = false
    static let notchNoticeDismissedKey = "notchNoticeDismissed"

    /// A full menu bar pushes new items behind the camera notch, where macOS
    /// still counts them as visible. Say so once, with the way out. Any
    /// dismissal is final. While a recording or command is running, look
    /// again in 2 s, re-reading where the Z is.
    private func checkNotch() {
        guard let window = statusItem.button?.window, let screen = window.screen else { return }
        let frame = window.frame
        let hidden = NotchCheck.isHidden(item: frame, left: screen.auxiliaryTopLeftArea, right: screen.auxiliaryTopRightArea)
        let dismissed = UserDefaults.standard.bool(forKey: Self.notchNoticeDismissedKey)
        switch NotchCheck.decide(hidden: hidden, dismissed: dismissed, shownThisLaunch: notchNoticeShown,
                                 busy: recording || busy || hotkeysSuspended) {
        case .none:
            return
        case .later:
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.checkNotch() }
        case .show:
            notchNoticeShown = true
            log.note("menu bar item is behind the notch (x \(Int(frame.minX))-\(Int(frame.maxX))); showing the notice")
            let alert = NSAlert()
            alert.messageText = NotchCheck.message
            alert.informativeText = NotchCheck.detail
            alert.addButton(withTitle: "OK")
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
            UserDefaults.standard.set(true, forKey: Self.notchNoticeDismissedKey)
            log.note("notch notice dismissed; it won't show again")
        }
    }

    @objc private func showHistory() {
        history.onChange = { [weak self] in self?.historyWindow.reload() }
        historyWindow.show()
    }

    // MARK: Settings

    @objc private func showSettings() {
        // Stop any recording, hold or toggle, before the keys go away: a held
        // key's release would never arrive once it is unregistered.
        handle(ptt.abort())
        if settings == nil {
            settings = SettingsWindow(store: store, onClose: { [weak self] in self?.settingsClosed() })
        }
        // The key recorder must see key presses, so zipsqueal's own hotkeys
        // step aside while the window is open.
        if !hotkeysSuspended {
            hotkeysSuspended = true
            hotkeys = []
            ptt.keysReregistered()
            bindings.didRegister(nil)
            log.note("hotkeys suspended while Settings is open")
        }
        settings?.show(overrides: (hotkeyOverride, dictationOverride))
    }

    private func settingsClosed() {
        settings = nil
        guard hotkeysSuspended else { return }
        hotkeysSuspended = false
        // Register whatever the config says now (a save may have changed it).
        let desired = HotkeyBindings.Pair(command: hotkeyOverride ?? config.commandHotkey,
                                          dictation: dictationOverride ?? config.dictationHotkey)
        _ = bindings.released()
        let note = applyHotkeys(desired.command, desired.dictation)
        log.note("settings closed: " + note)
        if note.contains("failed") { panel.show(note, state: .error) }
    }

    /// Opening the app again (Finder, Spotlight, `open`) while it runs
    /// shows About: a way in when the menu bar item is hidden (#19).
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        About.show()
        return false
    }

    @objc private func openLog() { NSWorkspace.shared.open(log.url) }

    // MARK: utterance

    /// Returns false when the press is refused (nothing recording).
    private func startRecording(_ mode: Mode) -> Bool {
        guard !recording else { return false }
        guard transcriber != nil else {
            panel.show("zipsqueal: model not loaded", state: .error)
            return false
        }
        refreshTrust() // so the result below can't blame "no focused element" on a missing grant
        guard !busy else {
            panel.show("Busy: still working on the last command. Not listening; press again when this goes away.", state: .refused)
            log.note("press refused: busy")
            return false
        }
        // Capture the intended recipient now, before the mic starts: this is
        // where dictation is allowed to go. Synchronous AX reads, bounded by
        // the 1 s messaging timeout.
        let front = Actions.focusedApp()
        // Three-way: an element, nothing focused, or a failed read (a 1 s
        // timeout). "unfocus" must not mistake a failed read for "nothing".
        let focusReadAtPress = front.map { AXElement.app($0.processIdentifier).focusRead(pressTime: true) }
        let focusedAtPress: AXElement? = if case let .element(e)? = focusReadAtPress { e } else { nil }
        // The window too, read now, never substituted: the tree walk below
        // may fall back to another window or re-sample during the refill.
        let windowAtPress = front.flatMap { AXElement.app($0.processIdentifier).element(kAXFocusedWindowAttribute) }
        recording = true
        self.mode = mode
        recordingIsToggle = (mode == .command ? config.commandMode : config.dictationMode).isToggle
        setBarMark(mode == .command ? "●" : "✎")
        do { try recorder.start() } catch {
            recording = false
            setBarMark("")
            panel.show("Mic: \(error)", state: .error)
            return false
        }
        let what = mode == .command ? "Listening for a command…" : "Dictating…"
        if case let .toggle(max) = mode == .command ? config.commandMode : config.dictationMode {
            let key = mode == .command ? hotkeySpec : dictationSpec
            panel.show("\(what)\nPress \(key) again to stop · Esc cancels · stops by itself after \(Int(max)) s", state: .listening)
        } else {
            panel.show(what, state: .listening)
        }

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
            snap.windowAtPress = windowAtPress // whatever the walk used, keys check this
            snap.focusReadAtPress = focusReadAtPress
            self.snapshot = snap
        }
        return true
    }

    private func finishRecording(_ mode: Mode, timedOut: Bool) {
        guard recording, mode == self.mode, let transcriber else { return }
        recording = false
        let wasToggle = recordingIsToggle
        // Not inside the Carbon release callback: that would unregister the
        // very hotkey whose event is being handled.
        if bindings.pending != nil { DispatchQueue.main.async { self.applyPendingHotkeys() } }
        busy = true
        setBarMark("…")
        let releasedAt = DispatchTime.now()
        let samples = recorder.stop()
        let firstAudio = recorder.firstBufferMs
        panel.show(timedOut ? "Stopped at the time limit. Transcribing…" : "Transcribing…", state: timedOut ? .refused : .working)
        if timedOut { log.note("toggle recording hit its time limit (\(mode.rawValue))") }

        let appNames = Actions.runningApps().compactMap(\.localizedName)
        let cfg = config
        let rev = configRevision
        // The vocabulary prompt helps commands and would bias dictation.
        let prompt = usePrompt && mode == .command
            ? vocabularyPrompt(appNames: appNames, extra: cfg.vocabulary) : nil
        let grammar = CommandGrammar(config: cfg, prompt: prompt)
        let detector = cfg.voiceThreshold > 0 ? voiceDetector : nil
        work.async {
            // A tap shorter than this is padded to 1 s of silence, and whisper
            // then tends to invent "Thank you." or "you"; typing and breath
            // become "and the next field." Only audio that passes the volume
            // check and the voice detector reaches whisper (#33).
            var voiceMs: Double?
            let screened = AudioGate.screen(
                samples, sampleRate: Recorder.sampleRate, threshold: cfg.voiceThreshold,
                score: detector.map { d in {
                    let t = DispatchTime.now()
                    defer { voiceMs = ms(since: t) }
                    return d.score(samples)
                } },
                transcribe: { transcriber.transcribe(samples, prompt: prompt) })
            let gate = screened.verdict, voice = screened.voice
            let text = screened.text ?? ""
            let tText = ms(since: releasedAt)
            let snap = self.snapshot ?? AXSnapshot.take(app: nil)
            self.snapshot = nil
            var cmd: Command = gate != .speech ? .empty
                : mode == .command ? grammar.parse(text, appNames: appNames, frontApp: snap.app?.localizedName)
                : CommandParser.dictation(text)
            // In toggle mode, a recording that is only "cancel" means "throw
            // this away" (you can't press Esc mid-sentence with your voice).
            var voiceCancelled = false
            if wasToggle, gate == .speech, ["cancel", "cancel that"].contains(Normalize.words(text).joined(separator: " ")) {
                cmd = .empty
                voiceCancelled = true
            }
            var r = ActionRecord(time: Date(), transcript: text, command: cmd.logName, result: "")
            r.target = cmd.target
            r.frontApp = snap.app?.localizedName
            r.frontBundleID = snap.app?.bundleIdentifier
            r.timings.pressToFirstAudioMs = firstAudio.map(round1)
            r.timings.audioMs = round1(Double(samples.count) / Recorder.sampleRate * 1000)
            r.audioPeakRMS = (AudioGate.peakRMS(samples, sampleRate: Recorder.sampleRate) * 10000).rounded() / 10000
            r.voiceScore = voice.map { ($0.maxProb * 1000).rounded() / 1000 }
            r.timings.voiceMs = voiceMs.map(round1)
            if gate != .speech { r.result = "skipped: audio \(gate)" }
            if voiceCancelled { r.result = "skipped: cancelled by voice" }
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
                let out = Readout.render(r, voiceThreshold: cfg.voiceThreshold)
                self.panel.show(out.text, state: out.state)
            }
        }
    }

    // MARK: Hands-free sessions (#31)

    /// A sample of where keyboard focus was when a stretch of audio arrived:
    /// `sample` is how many session samples had arrived by then.
    final class FocusSample: Equatable {
        let app: NSRunningApplication?
        let focus: FocusRead<AXElement>?
        let window: AXElement?
        init(app: NSRunningApplication?, focus: FocusRead<AXElement>?, window: AXElement?) {
            self.app = app
            self.focus = focus
            self.window = window
        }
        static func == (a: FocusSample, b: FocusSample) -> Bool { a === b }
    }

    /// The open session. `sessionQueue` owns the audio, the engine and the
    /// decisions; `work` runs actions in order, like push-to-talk.
    private final class SessionState: @unchecked Sendable {
        var engine: HandsFreeEngine
        var policy = HandsFreeSession()
        /// Session audio; `base` is the sample index of `audio[0]`.
        var audio: [Float] = []
        var base = 0
        var pending: [Float] = []
        /// Samples handed over so far (main thread).
        var receivedOnMain = 0
        /// The held command and its transcript, while `engine.held` is set.
        var heldCmd: (cmd: Command, text: String, start: Int, end: Int)?
        /// Where the current phrase's speech began (from `focusLog`); nil
        /// with `targetProblem` when that can't be known.
        var target: FocusSample?
        var targetProblem = ""
        let mode: Mode
        var idleSeconds = 0.0
        let pacer = FocusReadPacer()
        /// Spacing between typed pieces, by destination (only on `work`).
        var typing = TypingContinuity<AXElement>()
        private let lock = NSLock()
        private var _ended = false
        private var focusLog: [FocusTimeline<FocusSample>.Observation] = []
        /// Set at once on any end (key, Esc, cap, Settings), from any thread:
        /// nothing queued behind it may act (#41 review).
        var ended: Bool { lock.withLock { _ended } }
        func end() { lock.withLock { _ended = true } }
        init(mode: Mode, engine: HandsFreeEngine) { self.mode = mode; self.engine = engine }

        func recordFocus(_ s: FocusTimeline<FocusSample>.Observation) {
            lock.withLock {
                focusLog.append(s)
                if focusLog.count > 700 { focusLog.removeFirst(focusLog.count - 700) } // ~70 s at 10/s
            }
        }
        /// The focus read for the chunk that delivered `sample`, if it was
        /// read promptly enough to vouch for that audio.
        func focus(at sample: Int) -> FocusTimeline<FocusSample>.Target {
            lock.withLock { FocusTimeline.target(at: sample, in: focusLog) }
        }
    }
    private var session: SessionState?
    private var sessionTimer: Timer?
    private let sessionQueue = DispatchQueue(label: "zipsqueal.session")
    /// Reads focus beside the pump, so a slow app's AX timeout never blocks
    /// the main thread or the audio.
    private let focusQueue = DispatchQueue(label: "zipsqueal.session.focus")
    static let sessionKeepSeconds = 65.0
    static let sessionListening = "◉ Hands-free: listening"

    private func startSession(_ mode: Mode) -> Bool {
        guard !recording, session == nil else { return false }
        guard transcriber != nil else {
            panel.show("zipsqueal: model not loaded", state: .error)
            return false
        }
        guard let detector = voiceDetector, config.voiceThreshold > 0 else {
            // Without the detector, noise would be typed: refuse rather than guess.
            panel.show("Hands-free needs the voice detector: run scripts/fetch-model.sh silero (and keep voiceThreshold above 0).", state: .error)
            log.note("hands-free refused: voice detector unavailable")
            return false
        }
        guard !busy else {
            panel.show("Busy: still working on the last command. Press again when this goes away.", state: .refused)
            return false
        }
        refreshTrust()
        do { try recorder.start() } catch {
            panel.show("Mic: \(error)", state: .error)
            return false
        }
        var seg = PhraseSegmenter.Settings()
        seg.threshold = Float(config.voiceThreshold)
        let (cap, idle): (Double, Double) = if case let .session(m, i) = (mode == .command ? config.commandMode : config.dictationMode) { (m, i) } else { (0, 0) }
        var rules = HandsFreeSession.Settings()
        rules.idleTimeoutMs = Int(idle * 1000)
        let st = SessionState(mode: mode, engine: HandsFreeEngine(segmenter: seg, session: rules))
        st.idleSeconds = idle
        // On the session queue, after anything an earlier session left there:
        // the detector's stream state is only touched from this queue.
        sessionQueue.async { detector.resetStream() }
        session = st
        recording = true
        self.mode = mode
        setBarMark("◉")
        let key = mode == .command ? hotkeySpec : dictationSpec
        var limits: [String] = []
        if idle > 0 { limits.append("after \(Int(idle)) s of silence") }
        if cap > 0 { limits.append(cap >= 60 ? "after \(Int(cap / 60)) min" : "after \(Int(cap)) s") }
        let ends = limits.isEmpty ? "" : " · also ends " + limits.joined(separator: " or ")
        panel.show("Hands-free: listening\nPause between commands · say \u{201C}stop listening\u{201D}, press \(key) or Esc to end\(ends)", state: .listening)
        // The mic is on for the whole session: a listening line stays on
        // screen whenever no result is showing (the menu bar Z can be behind the notch).
        panel.setPinned(Self.sessionListening, showNow: false)
        log.note("hands-free session started (\(key), cap \(cap > 0 ? "\(Int(cap)) s" : "off"), silence \(idle > 0 ? "\(Int(idle)) s" : "off"))")
        sessionTimer = commonModesTimer(interval: 0.1) { [weak self] in self?.pumpSession() }
        return true
    }

    /// Ends the session: key, Esc, cap, silence, "stop listening", or
    /// Settings. The mic stops here, on the main thread, whatever the
    /// session queue is doing; anything still queued sees `ended` and does nothing.
    private func endSession(reason: String) {
        guard let st = session else { return }
        st.end()
        sessionTimer?.invalidate()
        sessionTimer = nil
        _ = recorder.stop()
        session = nil
        recording = false
        ptt.sessionEnded()
        syncEscape()
        syncToggleTimer()
        setBarMark(axTrusted ? "" : "⚠")
        panel.setPinned(nil)
        panel.show(reason == "silence" ? "Hands-free off: \(Int(st.idleSeconds)) s of silence"
                   : reason == "time limit" ? "Hands-free off: session time limit" : "Hands-free off", state: .info)
        log.note("hands-free session ended (\(reason))")
        if bindings.pending != nil { DispatchQueue.main.async { self.applyPendingHotkeys() } }
    }

    /// Every 100 ms: hand new mic audio to the session queue, and read
    /// focus beside it so each stretch of audio knows its target.
    private func pumpSession() {
        guard let st = session, !st.ended, let detector = voiceDetector else { return }
        let fresh = recorder.drain()
        guard !fresh.isEmpty else { return }
        let from = st.receivedOnMain
        st.receivedOnMain += fresh.count
        let mark = st.receivedOnMain
        let captured = Double(monotonicMs())
        // One read at a time (#47): a slow AX app can't pile reads up over a
        // long session. A chunk without a read has no target.
        if let id = st.pacer.shouldSubmit() { focusQueue.async {
            defer { st.pacer.finish(id) } // the only release of this reservation
            guard !st.ended else { return }
            // When the read starts decides whether it can vouch for this audio.
            let started = Double(monotonicMs())
            guard st.pacer.begin(id, capturedMs: captured, nowMs: started) else { return } // already too late: no AX call
            let app = Actions.focusedApp()
            let ax = app.map { AXElement.app($0.processIdentifier) }
            let s = FocusSample(app: app, focus: ax.map { $0.focusRead(pressTime: true) },
                                window: ax?.element(kAXFocusedWindowAttribute))
            // After every AX call: a read that stalled may have seen a later field.
            let finished = Double(monotonicMs())
            st.recordFocus(.init(fromSample: from, sample: mark, capturedMs: captured, readStartMs: started, readEndMs: finished, value: s))
        } }
        let cfg = config
        sessionQueue.async { [weak self] in
            guard let self, !st.ended else { return }
            st.pending += fresh
            let frame = PhraseSegmenter.frameSamples
            let whole = st.pending.count / frame * frame
            guard whole > 0 else { return }
            let chunk = Array(st.pending.prefix(whole))
            st.pending.removeFirst(whole)
            st.audio += chunk
            for p in detector.stream(chunk) {
                for e in st.engine.feed(p) {
                    guard !st.ended else { return }
                    self.handle(e, st, cfg)
                }
            }
            let keep = Int(Self.sessionKeepSeconds * Recorder.sampleRate)
            if st.audio.count > keep {
                let drop = st.audio.count - keep
                st.audio.removeFirst(drop)
                st.base += drop
            }
        }
    }

    private func samples(_ st: SessionState, frames start: Int, _ end: Int) -> [Float] {
        let f = PhraseSegmenter.frameSamples
        let a = max(0, start * f - st.base), b = min(st.audio.count, end * f - st.base)
        return a < b ? Array(st.audio[a..<b]) : []
    }

    /// On `sessionQueue`.
    private func handle(_ e: HandsFreeEngine.Event, _ st: SessionState, _ cfg: Config) {
        switch e {
        case let .speechStart(frame):
            // A merge continues the held phrase: keep its target.
            if !st.engine.merging {
                // Wait (briefly) for the focus read of the pump that delivered this audio.
                let sample = frame * PhraseSegmenter.frameSamples
                var t = st.focus(at: sample)
                for _ in 0..<20 where t == .missing && !st.ended {
                    Thread.sleep(forTimeInterval: 0.05)
                    t = st.focus(at: sample)
                }
                switch t {
                case let .found(s): st.target = s; st.targetProblem = ""
                case .late: st.target = nil; st.targetProblem = "focus was read too late to be sure where it was when this was said"
                case .missing: st.target = nil; st.targetProblem = "couldn't tell what had focus when this was said"
                }
            }
        case .releaseHold:
            guard let h = st.heldCmd else { return }
            st.heldCmd = nil
            act(st, st.policy.releaseHold(h.cmd), text: h.text, audio: samples(st, frames: h.start, h.end), cfg)
        case .idle:
            st.end()
            DispatchQueue.main.async { self.endSessionIfCurrent(st, reason: "silence") }
        case let .phrase(start, end, merged):
            phraseEnded(st, start: start, end: end, merged: merged, cfg)
        }
    }

    private func endSessionIfCurrent(_ st: SessionState, reason: String) {
        if session === st { endSession(reason: reason) }
    }

    /// On `sessionQueue`: transcribe the phrase and decide.
    private func phraseEnded(_ st: SessionState, start: Int, end: Int, merged: Bool, _ cfg: Config) {
        if merged { st.heldCmd = nil }
        let audio = samples(st, frames: start, end)
        let durMs = Double(audio.count) / Recorder.sampleRate * 1000
        let appNames = Actions.runningApps().compactMap(\.localizedName)
        // Short phrases are likely commands: the vocabulary prompt helps
        // them (the spike: "type next" lost "type" without it) and would
        // bias long dictation.
        let prompt = usePrompt && !merged && durMs <= 1800 ? vocabularyPrompt(appNames: appNames, extra: cfg.vocabulary) : nil
        guard let transcriber, !st.ended else { return }
        let text = transcriber.transcribe(audio, prompt: prompt)
        guard !st.ended else { return }
        let dictation = CommandParser.dictation(text)
        let decision: HandsFreeSession.Decision
        if merged {
            decision = st.policy.mergedDictation(dictation)
        } else {
            let grammar = CommandGrammar(config: cfg, prompt: prompt)
            let cmd = grammar.parse(text, appNames: appNames, frontApp: st.target?.app?.localizedName)
            decision = st.policy.decide(text: text, command: cmd, dictation: dictation)
        }
        if case let .hold(cmd) = decision {
            st.heldCmd = (cmd, text, start, end)
            st.engine.hold(start: start)
            return
        }
        act(st, decision, text: text, audio: audio, cfg)
    }

    /// On `sessionQueue`: carry out a decision on `work`, logged and shown
    /// like a push-to-talk utterance. Checks `ended` right before acting.
    private func act(_ st: SessionState, _ d: HandsFreeSession.Decision, text: String, audio: [Float], _ cfg: Config) {
        var cmd: Command
        switch d {
        case let .run(c): cmd = c
        case let .type(t): cmd = .dictation(text: t)
        case .end:
            st.end()
            DispatchQueue.main.async { self.endSessionIfCurrent(st, reason: "voice") }
            return
        case .ignore, .hold: return
        }
        let target = st.target, problem = st.targetProblem
        let rev = configRevision
        work.sync {
            guard !st.ended else { return }
            var r = ActionRecord(time: Date(), transcript: text, command: cmd.logName, result: "")
            r.target = cmd.target
            r.timings.audioMs = round1(Double(audio.count) / Recorder.sampleRate * 1000)
            r.audioPeakRMS = (AudioGate.peakRMS(audio, sampleRate: Recorder.sampleRate) * 10000).rounded() / 10000
            let focused: AXElement? = if case let .element(e)? = target?.focus { e } else { nil }
            defer {
                // Once, after every path (refused, failed, done): spacing for the next text.
                let typing: Bool = switch cmd { case .dictation, .type: true; default: false }
                st.typing.record(typing: typing, succeeded: r.result.hasPrefix("ok"), target: focused)
            }
            if let target {
                var snap = AXSnapshot.take(app: target.app, focusedAtPress: focused)
                snap.windowAtPress = target.window
                snap.focusReadAtPress = target.focus
                r.frontApp = snap.app?.localizedName
                r.frontBundleID = snap.app?.bundleIdentifier
                r.timings.snapshotMs = round1(snap.elapsedMs)
                r.timings.snapshotElements = snap.nodes.count
                let t0 = DispatchTime.now()
                if cmd.needsAccessibility && !AXIsProcessTrusted() {
                    r.result = "needs Accessibility (not granted); nothing done"
                } else if st.ended {
                    r.result = "cancelled: hands-free ended; nothing done"
                } else {
                    // Typed text continues earlier text only in the same element.
                    switch cmd {
                    case let .dictation(t): cmd = .dictation(text: st.typing.separator(for: focused) + t)
                    case let .type(t): cmd = .type(text: st.typing.separator(for: focused) + t)
                    default: break
                    }
                    self.runOnWork(cmd, snap, cfg, rev, &r)
                }
                r.timings.releaseToActionMs = round1(ms(since: t0))
            } else {
                // No focus read for when this was spoken: don't guess a target.
                r.result = "cancelled: \(problem.isEmpty ? "couldn't tell what had focus when this was said" : problem); nothing done"
            }
            let mode = st.mode
            DispatchQueue.main.async {
                self.log.write(self.history.limit == 0 ? r.redactedForLog() : r)
                if let e = HistoryEntry.from(r, mode: cmd.logName == "dictation" ? "dictation" : mode.rawValue) { self.history.append(e) }
                let out = Readout.render(r, voiceThreshold: cfg.voiceThreshold)
                switch SessionResultDisplay.decide(ownSessionOpen: self.session === st, anotherSessionOpen: self.session != nil && self.session !== st) {
                case .withListening: self.panel.show(out.text + "\n\(Self.sessionListening)", state: out.state) // the mic is still on
                case .plain: self.panel.show(out.text, state: out.state)
                case .suppress: break // logged above; a newer session's listening line stays
                }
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

