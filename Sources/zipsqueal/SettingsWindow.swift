import AppKit
import ZipsquealCore

/// Settings: the two push-to-talk keys and hold/toggle for each. It edits
/// only `hotkeys` in config.json, with `ConfigEditor`'s guards: it refuses
/// to save over a file that doesn't load, validates the result, and
/// refuses to save if the file changed since the window read it (an agent
/// may have edited it). Live reload applies the saved file.
final class SettingsWindow: NSObject, NSWindowDelegate {
    private let store: ConfigStore
    private let onClose: () -> Void
    private let window: NSWindow
    private var rows: [Row] = []
    private let message = NSTextField(wrappingLabelWithString: "")
    private let saveButton = NSButton(title: "Save", target: nil, action: nil)
    /// File stamp when the current values were read: the lost-update check.
    private var stampAtLoad = ""
    private var fileText: String?
    private var keyMonitor: Any?

    private final class Row {
        let title: String
        var keys: HotkeySpec
        let keyButton = NSButton(title: "", target: nil, action: nil)
        let modePopup = NSPopUpButton(frame: .zero, pullsDown: false)
        let seconds = NSTextField(string: "")
        let secondsLabel = NSTextField(labelWithString: "seconds")
        /// Hands-free only: end after this much silence (0 = never).
        let idle = NSTextField(string: "0")
        let idleLabel = NSTextField(labelWithString: "seconds of silence (0 = never)")
        /// The "Stop after" row: press-to-start and hands-free.
        var secondsRow: NSGridRow?
        var idleRow: NSGridRow?
        var recording = false

        init(title: String, keys: HotkeySpec) {
            self.title = title
            self.keys = keys
            modePopup.addItems(withTitles: ["Hold to talk", "Press to start, press again to stop", "Hands-free: press to start a listening session"])
        }

        var mode: HotkeyMode? {
            if modePopup.indexOfSelectedItem == 0 { return .hold }
            guard let n = Double(seconds.stringValue.trimmingCharacters(in: .whitespaces)) else { return nil }
            if modePopup.indexOfSelectedItem == 2 {
                guard let i = Double(idle.stringValue.trimmingCharacters(in: .whitespaces)),
                      HotkeyMode.validSessionMax(n), HotkeyMode.validSessionIdle(i) else { return nil }
                return .session(maxSeconds: n, idleSeconds: i)
            }
            guard n >= 1, n <= HotkeyMode.maxAllowedSeconds else { return nil }
            return .toggle(maxSeconds: n)
        }

        func set(_ keys: HotkeySpec, _ mode: HotkeyMode) {
            self.keys = keys
            showKeys()
            switch mode {
            case .hold:
                modePopup.selectItem(at: 0)
                seconds.stringValue = String(Int(HotkeyMode.defaultMaxSeconds))
            case let .toggle(max):
                modePopup.selectItem(at: 1)
                seconds.stringValue = max.rounded() == max ? String(Int(max)) : String(max)
            case let .session(max, idleSeconds):
                modePopup.selectItem(at: 2)
                seconds.stringValue = max.rounded() == max ? String(Int(max)) : String(max)
                idle.stringValue = idleSeconds.rounded() == idleSeconds ? String(Int(idleSeconds)) : String(idleSeconds)
            }
            updateEnabled()
        }

        func showKeys() {
            keyButton.title = Theme.keyLabel(keys.description)
            keyButton.toolTip = keys.description
            keyButton.setAccessibilityValue(keys.description)
        }

        func updateEnabled() {
            let toggle = modePopup.indexOfSelectedItem != 0 // press-to-start and hands-free both have a cap
            let session = modePopup.indexOfSelectedItem == 2
            seconds.isEnabled = toggle
            secondsRow?.isHidden = !toggle
            secondsLabel.stringValue = session ? "seconds (0 = no limit)" : "seconds"
            idleRow?.isHidden = !session
        }
    }

    init(store: ConfigStore, onClose: @escaping () -> Void) {
        self.store = store
        self.onClose = onClose
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
                          styleMask: [.titled, .closable], backing: .buffered, defer: true)
        super.init()
        window.title = "Zipsqueal Settings"
        window.isReleasedWhenClosed = false
        window.delegate = self
        build()
    }

    /// Layout (#30): a header, one box per key with its own label column,
    /// then the hint, the message line and the buttons. Everything is Auto
    /// Layout with 28 pt margins and the window sizes itself to fit, so
    /// longer labels or a larger text size grow the window instead of
    /// clipping at its edges.
    private func build() {
        let header = NSStackView()
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = 12
        if let icon = NSApp.applicationIconImage, Bundle.main.path(forResource: "AppIcon", ofType: "icns") != nil {
            let iv = NSImageView(image: icon)
            iv.widthAnchor.constraint(equalToConstant: 36).isActive = true
            iv.heightAnchor.constraint(equalToConstant: 36).isActive = true
            header.addArrangedSubview(iv)
        }
        let title = NSTextField(labelWithString: "Push-to-talk keys")
        title.font = .systemFont(ofSize: 15, weight: .semibold)
        let subtitle = NSTextField(wrappingLabelWithString: "zipsqueal’s hotkeys are paused while this window is open.")
        subtitle.font = .systemFont(ofSize: 12)
        subtitle.textColor = .secondaryLabelColor
        subtitle.preferredMaxLayoutWidth = 480
        let titles = NSStackView(views: [title, subtitle])
        titles.orientation = .vertical
        titles.alignment = .leading
        titles.spacing = 2
        header.addArrangedSubview(titles)

        var boxes: [NSView] = []
        for (i, (title, tag)) in [("Command key", "ZSQ"), ("Dictation key", "YOU")].enumerated() {
            let row = Row(title: title, keys: i == 0 ? .default : .defaultDictation)
            row.keyButton.target = self
            row.keyButton.action = #selector(recordKey(_:))
            row.keyButton.tag = i
            row.keyButton.bezelStyle = .rounded
            row.keyButton.font = Theme.mono(12.5, .medium)
            row.keyButton.setAccessibilityLabel(title)
            row.modePopup.target = self
            row.modePopup.action = #selector(modeChanged(_:))
            row.seconds.widthAnchor.constraint(equalToConstant: 52).isActive = true
            row.seconds.alignment = .right
            row.seconds.setAccessibilityLabel("\(title): stop after this many seconds")
            row.keyButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 150).isActive = true

            let help = NSTextField(labelWithString: "Click, then press the new keys")
            help.font = .systemFont(ofSize: 11)
            help.textColor = .secondaryLabelColor
            let keyLine = NSStackView(views: [row.keyButton, help])
            keyLine.spacing = 10
            let secondsLine = NSStackView(views: [row.seconds, row.secondsLabel])
            secondsLine.spacing = 8
            row.idle.widthAnchor.constraint(equalToConstant: 52).isActive = true
            row.idle.alignment = .right
            row.idle.setAccessibilityLabel("\(title): end after this many seconds of silence, 0 for never")
            let idleLine = NSStackView(views: [row.idle, row.idleLabel])
            idleLine.spacing = 8

            let grid = NSGridView(views: [
                [label("Shortcut"), keyLine],
                [label("Mode"), row.modePopup],
                [label("Stop after"), secondsLine],
                [label("Silence"), idleLine],
            ])
            grid.rowSpacing = 10
            grid.columnSpacing = 12
            grid.column(at: 0).xPlacement = .trailing
            grid.column(at: 0).width = 84
            grid.rowAlignment = .firstBaseline
            row.secondsRow = grid.row(at: 2)
            row.idleRow = grid.row(at: 3)

            let heading = Self.heading(tag: tag, title: title)
            let inner = NSStackView(views: [heading, grid])
            inner.orientation = .vertical
            inner.alignment = .leading
            inner.spacing = 12
            inner.edgeInsets = NSEdgeInsets(top: 14, left: 16, bottom: 16, right: 16)

            let box = GroupBox(content: inner)
            boxes.append(box)
            rows.append(row)
            row.showKeys()
            row.updateEnabled()
        }

        message.font = .systemFont(ofSize: 12)
        message.textColor = .secondaryLabelColor
        saveButton.target = self
        saveButton.action = #selector(save)
        saveButton.keyEquivalent = "\r"
        saveButton.bezelColor = Theme.indigo
        let cancel = NSButton(title: "Close", target: self, action: #selector(closeWindow))
        cancel.keyEquivalent = "\u{1b}"
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let buttons = NSStackView(views: [spacer, cancel, saveButton])
        buttons.orientation = .horizontal
        buttons.alignment = .centerY
        buttons.spacing = 10

        let hint = NSTextField(wrappingLabelWithString: "Each key needs at least one of ⌃ ⌥ ⇧ ⌘. Saving rewrites config.json with sorted keys; everything else in it is kept.")
        hint.font = .systemFont(ofSize: 11)
        hint.textColor = .secondaryLabelColor

        let stack = NSStackView(views: [header] + boxes + [hint, message, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.setCustomSpacing(18, after: header)
        stack.setCustomSpacing(16, after: message)
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 28, bottom: 24, right: 28)
        for v in boxes + [hint, message, buttons] {
            v.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -56).isActive = true
        }
        // Wide enough for the longest mode title; taller text grows it.
        stack.widthAnchor.constraint(greaterThanOrEqualToConstant: 600).isActive = true
        window.contentView = stack
        fitWindow()
    }

    private func label(_ s: String) -> NSTextField {
        NSTextField(labelWithString: s)
    }

    /// "ZSQ  Command key": the speaker tag, then the group's name.
    private static func heading(tag: String, title: String) -> NSTextField {
        let t = NSMutableAttributedString(string: tag + "  ", attributes: [
            .font: Theme.mono(10, .semibold), .foregroundColor: Theme.indigoText, .baselineOffset: 0.5])
        t.append(NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor.labelColor]))
        let f = NSTextField(labelWithAttributedString: t)
        f.setAccessibilityLabel(title)
        return f
    }

    /// Resizes the window to its content (rows can appear and disappear).
    private func fitWindow() {
        guard let v = window.contentView else { return }
        v.layoutSubtreeIfNeeded()
        let size = v.fittingSize
        var f = window.frame
        let content = window.frameRect(forContentRect: NSRect(origin: .zero, size: size))
        f.origin.y += f.height - content.height
        f.size = content.size
        window.setFrame(f, display: window.isVisible)
    }

    // MARK: lifecycle

    func show(overrides: (HotkeySpec?, HotkeySpec?)) {
        prepare(overrides: overrides)
        NSApp.activate(ignoringOtherApps: true)
        window.center()
        window.makeKeyAndOrderFront(nil)
    }

    /// Loads the file into the window without showing it (also used to
    /// draw the window off screen for screenshots).
    @discardableResult
    func prepare(overrides: (HotkeySpec?, HotkeySpec?) = (nil, nil)) -> NSWindow {
        loadFromFile()
        if overrides.0 != nil || overrides.1 != nil {
            note("Note: --hotkey / --dictation-hotkey were given on the command line; they win over this file until relaunch.", error: false)
        }
        return window
    }

    /// Reads the file and the stamp it is checked against on save.
    private func loadFromFile() {
        stampAtLoad = store.currentStamp()
        fileText = try? String(contentsOf: store.url, encoding: .utf8)
        switch store.load() {
        case let .success(c):
            rows[0].set(c.commandHotkey, c.commandMode)
            rows[1].set(c.dictationHotkey, c.dictationMode)
            fitWindow()
            saveButton.isEnabled = true
            note("", error: false)
        case let .failure(e):
            // Never overwrite a file the user or an agent is halfway through editing.
            saveButton.isEnabled = false
            note("config.json has errors, so Settings won't save over it. Fix them first (zipsqueal config check):\n\(e)", error: true)
        }
    }

    func windowWillClose(_ notification: Notification) {
        stopRecordingKey()
        onClose()
        NSApp.hide(nil) // give focus back to the app the user was in
    }

    @objc private func closeWindow() { window.close() }

    // MARK: key recorder

    @objc private func recordKey(_ sender: NSButton) {
        stopRecordingKey()
        let row = rows[sender.tag]
        row.recording = true
        sender.title = "Press keys…"
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, row.recording else { return event }
            if event.keyCode == 53, event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty {
                self.stopRecordingKey() // plain Esc: keep the old key
                return nil
            }
            let f = event.modifierFlags
            if let spec = HotkeySpec.recorded(keyCode: UInt32(event.keyCode), command: f.contains(.command), shift: f.contains(.shift),
                                              option: f.contains(.option), control: f.contains(.control)) {
                row.keys = spec
                self.stopRecordingKey()
                self.checkClash()
            } else {
                self.note("That needs at least one of ⌃ ⌥ ⇧ ⌘ plus a key zipsqueal knows.", error: true)
            }
            return nil
        }
    }

    private func stopRecordingKey() {
        if let m = keyMonitor { NSEvent.removeMonitor(m) }
        keyMonitor = nil
        for r in rows {
            r.recording = false
            r.showKeys()
        }
    }

    @objc private func modeChanged(_ sender: NSPopUpButton) {
        // Each mode has its own limits: switching starts from that mode's
        // defaults (#46: press-to-start's 60 s carried into hands-free).
        for r in rows where r.modePopup === sender {
            switch sender.indexOfSelectedItem {
            case 2: r.seconds.stringValue = "0"; r.idle.stringValue = "0" // hands-free: no limits by default
            case 1: r.seconds.stringValue = String(Int(HotkeyMode.defaultMaxSeconds))
            default: break
            }
        }
        rows.forEach { $0.updateEnabled() }
        fitWindow()
    }

    private func checkClash() {
        if rows[0].keys == rows[1].keys {
            note("The command and dictation keys must be different.", error: true)
        } else {
            note("", error: false)
        }
    }

    private func note(_ s: String, error: Bool) {
        message.stringValue = s
        message.textColor = error ? Theme.textColor(.error) : .secondaryLabelColor
        message.isHidden = s.isEmpty
        fitWindow()
    }

    // MARK: save

    @objc private func save() {
        stopRecordingKey()
        guard let m0 = rows[0].mode, let m1 = rows[1].mode else {
            note("Stop after: 1 to \(Int(HotkeyMode.maxAllowedSeconds)) seconds for press-to-start; 0 or \(Int(HotkeyMode.sessionSecondsRange.lowerBound)) to \(Int(HotkeyMode.sessionSecondsRange.upperBound)) for hands-free. Silence: 0 or \(Int(HotkeyMode.sessionIdleRange.lowerBound)) to \(Int(HotkeyMode.sessionIdleRange.upperBound)).", error: true)
            return
        }
        let edit = ConfigEditor.settingHotkeys(in: fileText,
                                               command: .init(keys: rows[0].keys, mode: m0),
                                               dictation: .init(keys: rows[1].keys, mode: m1))
        switch edit {
        case let .failure(e):
            note("\(e)", error: true)
        case let .success(text):
            switch store.save(text, ifUnchangedSince: stampAtLoad) {
            case let .saved(written):
                note("Saved. The new keys apply when you close this window.", error: false)
                // The stamp of the file we wrote, paired with the text we
                // wrote: if anything edits it after this, the next Save sees it.
                stampAtLoad = written
                fileText = text
            case .changedOnDisk:
                let alert = NSAlert()
                alert.messageText = "config.json changed since Settings opened"
                alert.informativeText = "Something else (an editor or an agent) saved it. Nothing was written. Load the current file and redo your change?"
                alert.addButton(withTitle: "Load current file")
                alert.addButton(withTitle: "Keep editing")
                if alert.runModal() == .alertFirstButtonReturn { loadFromFile() }
            case let .failed(why):
                note("Couldn't save: \(why)", error: true)
            }
        }
    }
}

/// Settings' rounded group: a filled, hairlined box around one key's
/// controls, pinned to its content with Auto Layout (NSBox sizes its
/// content view with springs, so a stack inside it collapses).
final class GroupBox: NSView {
    init(content: NSView) {
        super.init(frame: .zero)
        wantsLayer = true
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: leadingAnchor),
            content.trailingAnchor.constraint(equalTo: trailingAnchor),
            content.topAnchor.constraint(equalTo: topAnchor),
            content.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        // Dynamic colours resolve against this view's appearance.
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = Theme.groupFill.cgColor
            layer?.borderColor = Theme.groupLine.cgColor
        }
        layer?.cornerRadius = 10
        layer?.borderWidth = 0.5
    }
}
