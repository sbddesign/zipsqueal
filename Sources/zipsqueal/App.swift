import AppKit
import AVFoundation
import ApplicationServices
import ZipsquealCore

/// Menu bar app: hold the hotkey, speak, release; the transcript is parsed
/// and acted on in whichever app was in front when you pressed.
final class AppController: NSObject, NSApplicationDelegate {
    private let hotkeySpec: HotkeySpec
    private let dictation: Bool
    private let usePrompt: Bool
    private var hotkey: HotKey?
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
    /// True from key release until the action has run. Presses in that
    /// window are refused, so focus captured at press is never stale.
    private var busy = false
    private var snapshot: AXSnapshot?
    private var flaggedPIDs: Set<pid_t> = []

    init(hotkey: HotkeySpec, dictation: Bool, usePrompt: Bool) {
        hotkeySpec = hotkey
        self.dictation = dictation
        self.usePrompt = usePrompt
    }

    func applicationDidFinishLaunching(_ note: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.title = "zsq"
        let menu = NSMenu()
        statusLine = NSMenuItem(title: "Starting…", action: nil, keyEquivalent: "")
        menu.addItem(statusLine)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Open action log", action: #selector(openLog), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Quit zipsqueal", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu

        // A stuck AX call must not freeze the app.
        AXUIElementSetMessagingTimeout(AXElement.systemWide.ref, 1.0)

        let trusted = AXIsProcessTrustedWithOptions(
            [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        AVCaptureDevice.requestAccess(for: .audio) { ok in
            DispatchQueue.main.async { if !ok { self.setStatus("Microphone permission denied") } }
        }

        do {
            hotkey = try HotKey(hotkeySpec, onPress: { [weak self] in self?.pressed() },
                                onRelease: { [weak self] in self?.released() })
        } catch {
            setStatus("Hotkey: \(error)")
            panel.show("zipsqueal: \(error)")
            return
        }

        // Chromium/Electron apps build their full AX tree only when asked,
        // and build it asynchronously, so ask as soon as each one is in front
        // rather than at key press.
        if trusted {
            NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
            ) { [weak self] note in
                if let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication {
                    self?.flagIfChromium(app)
                }
            }
            Actions.runningApps().forEach(flagIfChromium)
        }

        setStatus("Loading model…")
        work.async {
            do {
                let t = try Transcriber()
                DispatchQueue.main.async {
                    self.transcriber = t
                    self.setStatus("Ready: hold \(self.hotkeySpec)\(trusted ? "" : " (grant Accessibility, then relaunch)")")
                    self.panel.show("zipsqueal ready: hold \(self.hotkeySpec) and speak")
                }
            } catch {
                DispatchQueue.main.async {
                    self.setStatus("\(error)")
                    self.panel.show("zipsqueal: \(error)")
                }
            }
        }
        log.note("launch hotkey=\(hotkeySpec) dictation=\(dictation) prompt=\(usePrompt) ax_trusted=\(trusted) log=\(log.url.path)")
    }

    private func flagIfChromium(_ app: NSRunningApplication) {
        let pid = app.processIdentifier
        guard !flaggedPIDs.contains(pid), AXFlags.isChromiumFamily(app) else { return }
        flaggedPIDs.insert(pid)
        let r = AXFlags.enable(pid: pid)
        log.note("ax-flag \(app.bundleIdentifier ?? "?") pid=\(pid) manual=\(r.manual.name) enhanced=\(r.enhanced.name)")
    }

    private func setStatus(_ s: String) { statusLine.title = s }

    @objc private func openLog() { NSWorkspace.shared.open(log.url) }

    // MARK: utterance

    private func pressed() {
        guard !recording else { return } // key repeat
        guard transcriber != nil else {
            panel.show("zipsqueal: model not loaded")
            return
        }
        guard !busy else {
            panel.show("Busy: still working on the last command. Not listening; press again when this goes away.")
            log.note("press refused: busy")
            return
        }
        // Capture the intended recipient now, before the mic starts: this is
        // where dictation is allowed to go. Synchronous AX reads, bounded by
        // the 1 s messaging timeout.
        let front = Actions.focusedApp()
        let focusedAtPress = front.flatMap { AXElement.app($0.processIdentifier).element(kAXFocusedUIElementAttribute) }
        recording = true
        statusItem.button?.title = "zsq ●"
        do { try recorder.start() } catch {
            recording = false
            statusItem.button?.title = "zsq"
            panel.show("Mic: \(error)")
            return
        }
        panel.show("Listening…")

        // Walk the front window's AX tree while you talk, so the work is
        // done by the time you let go. `work` is idle here (presses are
        // refused while busy), so this starts at once.
        work.async { self.snapshot = AXSnapshot.take(app: front, focusedAtPress: focusedAtPress) }
    }

    private func released() {
        guard recording, let transcriber else { return }
        recording = false
        busy = true
        statusItem.button?.title = "zsq …"
        let releasedAt = DispatchTime.now()
        let samples = recorder.stop()
        let firstAudio = recorder.firstBufferMs
        panel.show("Transcribing…")

        let prompt = usePrompt ? vocabularyPrompt(appNames: Actions.runningApps().compactMap(\.localizedName)) : nil
        let dictation = self.dictation
        work.async {
            let text = transcriber.transcribe(samples, prompt: prompt)
            let tText = ms(since: releasedAt)
            let snap = self.snapshot ?? AXSnapshot.take(app: nil)
            self.snapshot = nil
            // A tap shorter than this is padded to 1 s of silence, and whisper
            // then tends to invent "Thank you." or "you", which dictation
            // would type. Drop it.
            let tooShort = Double(samples.count) / Recorder.sampleRate < 0.3
            let cmd = tooShort ? .empty : CommandParser.parse(text, dictationFallback: dictation)
            var r = ActionRecord(time: Date(), transcript: text, command: cmd.logName, result: "")
            r.target = cmd.target
            r.frontApp = snap.app?.localizedName
            r.frontBundleID = snap.app?.bundleIdentifier
            r.timings.pressToFirstAudioMs = firstAudio.map(round1)
            r.timings.audioMs = round1(Double(samples.count) / Recorder.sampleRate * 1000)
            r.timings.snapshotMs = round1(snap.elapsedMs)
            r.timings.snapshotElements = snap.nodes.count
            r.timings.releaseToTranscriptMs = round1(tText)
            Actions.run(cmd, snapshot: snap, record: &r)
            r.timings.releaseToActionMs = round1(ms(since: releasedAt))
            DispatchQueue.main.async {
                self.busy = false
                self.statusItem.button?.title = "zsq"
                self.log.write(r)
                self.panel.show(Self.readout(r))
            }
        }
    }

    static func readout(_ r: ActionRecord) -> String {
        var s = "“\(r.transcript)”\n\(r.command)"
        if let m = r.matched { s += " → \(m)" }
        s += ": \(r.result)"
        if let t = r.timings.releaseToActionMs { s += "  (\(Int(t)) ms)" }
        return s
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

    func show(_ text: String) {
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
