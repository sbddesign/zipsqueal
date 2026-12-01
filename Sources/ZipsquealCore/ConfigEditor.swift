import Foundation

/// Edits that zipsqueal itself makes to config.json (the Settings window).
/// Guards, so a user's or agent's edit is never lost:
/// - a file that doesn't load as-is is never rewritten;
/// - the new file is validated with the same `ConfigLoader` before saving;
/// - `ConfigStore.save` refuses if the file changed since it was read.
public enum ConfigEditor {
    public struct HotkeyChoice: Equatable, Sendable {
        public var keys: HotkeySpec
        public var mode: HotkeyMode
        public init(keys: HotkeySpec, mode: HotkeyMode) {
            self.keys = keys
            self.mode = mode
        }

        var json: [String: Any] {
            switch mode {
            case .hold: ["keys": keys.description, "mode": "hold"]
            case let .session(max, idle): ["keys": keys.description, "mode": "session",
                                           "maxSeconds": max.rounded() == max ? Int(max) as Any : max as Any,
                                           "idleSeconds": idle.rounded() == idle ? Int(idle) as Any : idle as Any]
            case let .toggle(max): ["keys": keys.description, "mode": "toggle", "maxSeconds": max.rounded() == max ? Int(max) as Any : max as Any]
            }
        }
    }

    public enum EditError: Error, Equatable, CustomStringConvertible {
        /// The current file doesn't load; fix it (or let the agent finish) first.
        case currentFileInvalid(ConfigIssues)
        /// The edited file wouldn't load (e.g. the two keys are the same).
        case resultInvalid(ConfigIssues)

        public var description: String {
            switch self {
            case let .currentFileInvalid(i):
                "config.json has errors, so Settings won't overwrite it. Fix them first (zipsqueal config check):\n\(i)"
            case let .resultInvalid(i): "\(i)"
            }
        }
    }

    /// `text` with `hotkeys` replaced and everything else kept. Pass nil
    /// when there is no file yet. The result is JSON with sorted keys, so
    /// formatting and key order are normalized (values, notes included, are kept).
    public static func settingHotkeys(in text: String?, command: HotkeyChoice, dictation: HotkeyChoice) -> Result<String, EditError> {
        var root: [String: Any] = ["version": Config.version]
        if let text {
            if case let .failure(issues) = ConfigLoader.load(text) { return .failure(.currentFileInvalid(issues)) }
            guard let obj = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else {
                return .failure(.currentFileInvalid(ConfigIssues(issues: [ConfigIssue(path: "", message: "not a JSON object", position: nil)])))
            }
            root = obj
        }
        var hotkeys: [String: Any] = ["command": command.json, "dictation": dictation.json]
        if let old = root["hotkeys"] as? [String: Any], let note = old["note"] { hotkeys["note"] = note }
        root["hotkeys"] = hotkeys
        guard let data = try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) else {
            return .failure(.resultInvalid(ConfigIssues(issues: [ConfigIssue(path: "", message: "couldn't serialize", position: nil)])))
        }
        let out = String(decoding: data, as: UTF8.self) + "\n"
        if case let .failure(issues) = ConfigLoader.load(out) { return .failure(.resultInvalid(issues)) }
        return .success(out)
    }
}

extension ConfigStore {
    public enum SaveResult: Equatable {
        /// `stamp` identifies the file that was written (taken from the temp
        /// file before the rename), for the next lost-update check. Re-reading
        /// the stamp after the rename could pick up an edit made in between.
        case saved(stamp: String)
        /// The file changed on disk since `stamp` was taken (an agent or an
        /// editor saved it): nothing was written. Reload and ask.
        case changedOnDisk
        case failed(String)
    }

    /// Writes `text` atomically (temp file + rename in the same directory),
    /// keeping the file's permissions (0600 for a new file), but only if the
    /// file is still the one `expectedStamp` describes.
    public func save(_ text: String, ifUnchangedSince expectedStamp: String) -> SaveResult {
        guard currentStamp() == expectedStamp else { return .changedOnDisk }
        let fm = FileManager.default
        let dir = url.deletingLastPathComponent()
        let mode = (try? fm.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int) ?? 0o600
        let tmp = dir.appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).tmp")
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            guard fm.createFile(atPath: tmp.path, contents: Data(text.utf8), attributes: [.posixPermissions: mode]) else {
                return .failed("couldn't write \(tmp.path)")
            }
            // Check once more right before replacing: the window between the
            // first check and here is small, but an agent may write in it.
            guard currentStamp() == expectedStamp else {
                try? fm.removeItem(at: tmp)
                return .changedOnDisk
            }
            let written = Self.stamp(of: tmp.path)
            guard rename(tmp.path, url.path) == 0 else {
                let err = String(cString: strerror(errno))
                try? fm.removeItem(at: tmp)
                return .failed("rename failed: \(err)")
            }
            return .saved(stamp: written)
        } catch {
            try? fm.removeItem(at: tmp)
            return .failed("\(error)")
        }
    }

    /// Same format as `currentStamp()`, for any path.
    static func stamp(of path: String) -> String {
        var st = stat()
        guard stat(path, &st) == 0 else { return "missing" }
        return "\(st.st_ino)/\(st.st_size)/\(st.st_mtimespec.tv_sec).\(st.st_mtimespec.tv_nsec)"
    }
}
