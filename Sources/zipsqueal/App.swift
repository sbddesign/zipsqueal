import AppKit
import AVFoundation
import ApplicationServices
import ZipsquealCore

/// Menu bar app. Hold the command key, speak, release: the transcript is
/// parsed as a command and acted on in whichever app was in front when you
/// pressed. Hold the dictation key instead and the transcript is typed.
final class AppController: NSObject, NSApplicationDelegate {
    enum Mode: String { case command, dictation }

    private let hotkeySpec: HotkeySpec
    private let dictationSpec: HotkeySpec
    private let usePrompt: Bool
    private var hotkeys: [HotKey] = []
    /// Hint overlay ("show numbers"). `overlay` and `escHotkey` are main
    /// thread; `hints` is what "pick N" acts on and lives on `work`.
    private let overlay = HintOverlay()
    private var escHotkey: HotKey?
    private var hints: HintSet?
    /// Dismisses hints from any thread without waiting for `work`.
    private let hintGeneration = HintGeneration()
    private var statusItem: NSStatusItem!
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

    init(hotkey: HotkeySpec, dictationHotkey: HotkeySpec, usePrompt: Bool) {
        hotkeySpec = hotkey
        dictationSpec = dictationHotkey
        self.usePrompt = usePrompt
    }

    func applicationDidFinishLaunching(_ note: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.title = "zsq"
        let menu = NSMenu()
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
            hotkeys = [
                try HotKey(hotkeySpec, id: 1, onPress: { [weak self] in self?.pressed(.command) },
                           onRelease: { [weak self] in self?.released(.command) }),
                try HotKey(dictationSpec, id: 2, onPress: { [weak self] in self?.pressed(.dictation) },
                           onRelease: { [weak self] in self?.released(.dictation) }),
            ]
        } catch {
            setStatus("Hotkey: \(error)")
            panel.show("zipsqueal: \(error)", state: .error)
            return
        }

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

        setStatus("Loading model…")
        work.async {
            do {
                let t = try Transcriber()
                DispatchQueue.main.async {
                    self.transcriber = t
                    if self.axTrusted { self.setStatus("Ready: \(self.hotkeySpec) commands, \(self.dictationSpec) dictation") }
                    self.panel.show(self.axTrusted ? "zipsqueal ready: hold \(self.hotkeySpec) for commands, \(self.dictationSpec) to dictate" : Readout.accessibilityMissing, state: self.axTrusted ? .info : .error)
                }
            } catch {
                DispatchQueue.main.async {
                    self.setStatus("\(error)")
                    self.panel.show("zipsqueal: \(error)", state: .error)
                }
            }
        }
        log.note("launch hotkey=\(hotkeySpec) dictation_hotkey=\(dictationSpec) prompt=\(usePrompt) ax_trusted=\(trusted) log=\(log.url.path)")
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

    /// Runs on `work`. Hint commands are handled here because they share
    /// the overlay state; everything else goes to `Actions`.
    private func runOnWork(_ cmd: Command, _ snap: AXSnapshot, _ r: inout ActionRecord) {
        switch cmd {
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
        grantItem.isHidden = trusted
        if !recording { statusItem.button?.title = trusted ? "zsq" : "zsq ⚠" }
        if trusted {
            if announce {
                log.note("accessibility granted")
                setStatus("Ready: \(hotkeySpec) commands, \(dictationSpec) dictation")
                panel.show("Accessibility granted. Ready.", state: .done)
                // Flags set while untrusted all failed with apiDisabled.
                Actions.runningApps().forEach(flagIfChromium)
            }
        } else {
            setStatus("Accessibility not granted: click Grant Accessibility…")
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
        statusItem.button?.title = mode == .command ? "zsq ●" : "zsq ✎"
        do { try recorder.start() } catch {
            recording = false
            statusItem.button?.title = "zsq"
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
        busy = true
        statusItem.button?.title = "zsq …"
        let releasedAt = DispatchTime.now()
        let samples = recorder.stop()
        let firstAudio = recorder.firstBufferMs
        panel.show("Transcribing…", state: .working)

        let appNames = Actions.runningApps().compactMap(\.localizedName)
        // The vocabulary prompt helps commands and would bias dictation.
        let prompt = usePrompt && mode == .command ? vocabularyPrompt(appNames: appNames) : nil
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
                : mode == .command ? CommandParser.parse(text, appNames: appNames)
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
                self.runOnWork(cmd, snap, &r)
            }
            r.timings.releaseToActionMs = round1(ms(since: releasedAt))
            DispatchQueue.main.async {
                self.busy = false
                self.statusItem.button?.title = self.axTrusted ? "zsq" : "zsq ⚠"
                self.log.write(r)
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
        guard let h = try? FileHandle(forWritingTo: url) else { return }
        defer { try? h.close() }
        _ = try? h.seekToEnd()
        try? h.write(contentsOf: Data((line + "\n").utf8))
    }
}

/// Floating readout that never becomes key or main, so the app you are
/// talking to keeps focus.
final class ReadoutPanel {
    private let panel: NSPanel
    private let label = NSTextField(wrappingLabelWithString: "")
    private var hideWork: DispatchWorkItem?

    init() {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 460, height: 64),
                        styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: true)
        panel.level = .statusBar
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.backgroundColor = NSColor.black.withAlphaComponent(0.78)
        panel.isOpaque = false
        panel.hasShadow = true
        label.textColor = .white
        label.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        label.frame = NSRect(x: 12, y: 8, width: 436, height: 48)
        panel.contentView?.addSubview(label)
    }

    /// `state` says what the line is about; how each state looks is
    /// ReadoutPanel's business (#11).
    func show(_ text: String, state: ReadoutState = .info) {
        label.stringValue = text
        if let screen = NSScreen.main {
            let f = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: f.maxX - 480, y: f.maxY - 84))
        }
        panel.orderFrontRegardless() // shows without activating zipsqueal
        hideWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.panel.orderOut(nil) }
        hideWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: w)
    }
}
