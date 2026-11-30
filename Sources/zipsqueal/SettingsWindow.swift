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
        let secondsLabel = NSTextField(labelWithString: "s max")
        var recording = false

        init(title: String, keys: HotkeySpec) {
            self.title = title
            self.keys = keys
            modePopup.addItems(withTitles: ["Hold to talk", "Press to start, press again to stop"])
        }

        var mode: HotkeyMode? {
            if modePopup.indexOfSelectedItem == 0 { return .hold }
            guard let n = Double(seconds.stringValue.trimmingCharacters(in: .whitespaces)),
                  n >= 1, n <= HotkeyMode.maxAllowedSeconds else { return nil }
            return .toggle(maxSeconds: n)
        }

        func set(_ keys: HotkeySpec, _ mode: HotkeyMode) {
            self.keys = keys
            keyButton.title = keys.description
            switch mode {
            case .hold:
                modePopup.selectItem(at: 0)
                seconds.stringValue = String(Int(HotkeyMode.defaultMaxSeconds))
            case let .toggle(max):
                modePopup.selectItem(at: 1)
                seconds.stringValue = max.rounded() == max ? String(Int(max)) : String(max)
            }
            updateEnabled()
        }

        func updateEnabled() {
            let toggle = modePopup.indexOfSelectedItem == 1
            seconds.isEnabled = toggle
            secondsLabel.textColor = toggle ? .labelColor : .disabledControlTextColor
        }
    }

    init(store: ConfigStore, onClose: @escaping () -> Void) {
        self.store = store
        self.onClose = onClose
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 250),
                          styleMask: [.titled, .closable], backing: .buffered, defer: true)
        super.init()
        window.title = "Zipsqueal Settings"
        window.isReleasedWhenClosed = false
        window.delegate = self
        build()
    }

    private func build() {
        let grid = NSGridView()
        grid.rowSpacing = 10
        grid.columnSpacing = 10
        for (i, title) in ["Command key", "Dictation key"].enumerated() {
            let row = Row(title: title, keys: i == 0 ? .default : .defaultDictation)
            row.keyButton.target = self
            row.keyButton.action = #selector(recordKey(_:))
            row.keyButton.tag = i
            row.keyButton.bezelStyle = .rounded
            row.modePopup.target = self
            row.modePopup.action = #selector(modeChanged(_:))
            row.seconds.widthAnchor.constraint(equalToConstant: 48).isActive = true
            row.keyButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 150).isActive = true
            grid.addRow(with: [NSTextField(labelWithString: title + ":"), row.keyButton, row.modePopup, row.seconds, row.secondsLabel])
            rows.append(row)
        }
        message.textColor = .secondaryLabelColor
        message.preferredMaxLayoutWidth = 520
        saveButton.target = self
        saveButton.action = #selector(save)
        saveButton.keyEquivalent = "\r"
        let cancel = NSButton(title: "Close", target: self, action: #selector(closeWindow))
        cancel.keyEquivalent = "\u{1b}"
        let buttons = NSStackView(views: [cancel, saveButton])
        buttons.orientation = .horizontal
        let hint = NSTextField(wrappingLabelWithString: "Click a key field, then press the new combination (it needs at least one modifier). Zipsqueal's hotkeys are paused while this window is open. Saving rewrites config.json with sorted keys; everything else in it is kept.")
        hint.font = .systemFont(ofSize: 11)
        hint.textColor = .secondaryLabelColor
        hint.preferredMaxLayoutWidth = 520
        let stack = NSStackView(views: [grid, hint, message, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        buttons.setHuggingPriority(.defaultLow, for: .horizontal)
        window.contentView = stack
    }

    // MARK: lifecycle

    func show(overrides: (HotkeySpec?, HotkeySpec?)) {
        loadFromFile()
        if overrides.0 != nil || overrides.1 != nil {
            note("Note: --hotkey / --dictation-hotkey were given on the command line; they win over this file until relaunch.", error: false)
        }
        NSApp.activate(ignoringOtherApps: true)
        window.center()
        window.makeKeyAndOrderFront(nil)
    }

    /// Reads the file and the stamp it is checked against on save.
    private func loadFromFile() {
        stampAtLoad = store.currentStamp()
        fileText = try? String(contentsOf: store.url, encoding: .utf8)
        switch store.load() {
        case let .success(c):
            rows[0].set(c.commandHotkey, c.commandMode)
            rows[1].set(c.dictationHotkey, c.dictationMode)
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
            r.keyButton.title = r.keys.description
        }
    }

    @objc private func modeChanged(_ sender: NSPopUpButton) {
        rows.forEach { $0.updateEnabled() }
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
        message.textColor = error ? .systemRed : .secondaryLabelColor
    }

    // MARK: save

    @objc private func save() {
        stopRecordingKey()
        guard let m0 = rows[0].mode, let m1 = rows[1].mode else {
            note("Max seconds must be a number from 1 to \(Int(HotkeyMode.maxAllowedSeconds)).", error: true)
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
