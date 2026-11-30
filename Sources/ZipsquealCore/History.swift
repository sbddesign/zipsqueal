import Foundation

/// One transcript in History… (#23).
public struct HistoryEntry: Codable, Equatable, Sendable {
    public var time: Date
    /// What whisper heard, as typed or parsed.
    public var text: String
    /// "dictation" or "command".
    public var mode: String
    /// The readout state of the outcome (`ReadoutState.rawValue`), so the
    /// window can colour it like the readout: done, refused, error.
    public var state: String
    /// The app in front when the key was pressed.
    public var app: String?

    public init(time: Date, text: String, mode: String, state: String, app: String?) {
        self.time = time
        self.text = text
        self.mode = mode
        self.state = state
        self.app = app
    }

    /// The entry for a finished utterance, or nil when it shouldn't be kept:
    /// skipped audio and filtered noise (whisper's phantom URLs are not
    /// something you said), empty text, and the history commands themselves.
    public static func from(_ r: ActionRecord, mode: String) -> HistoryEntry? {
        let text = r.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !r.result.hasPrefix("skipped"), r.command != "empty",
              r.command != "show-history", r.command != "copy-last" else { return nil }
        return HistoryEntry(time: r.time, text: text, mode: mode,
                            state: Readout.state(for: r.result).rawValue, app: r.frontApp)
    }
}

/// Recent transcripts, newest last, kept on this Mac only in
/// `~/Library/Application Support/zipsqueal/history.json` (owner-only
/// permissions). At most `limit` entries; a limit of 0 keeps nothing and
/// deletes the file. Main thread only.
public final class HistoryStore {
    public let url: URL
    public private(set) var entries: [HistoryEntry] = []
    public private(set) var limit: Int
    /// Called after every change (the History window redraws).
    public var onChange: (() -> Void)?

    public static var defaultURL: URL {
        if let p = ProcessInfo.processInfo.environment["ZSQ_HISTORY"], !p.isEmpty {
            return URL(fileURLWithPath: (p as NSString).expandingTildeInPath)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/zipsqueal/history.json")
    }

    public init(url: URL = HistoryStore.defaultURL, limit: Int) {
        self.url = url
        self.limit = max(0, limit)
        if self.limit == 0 {
            try? FileManager.default.removeItem(at: url)
            return
        }
        // A missing or unreadable file starts an empty history; it is a
        // convenience, not a record.
        if let data = try? Data(contentsOf: url) {
            let dec = JSONDecoder()
            dec.dateDecodingStrategy = .iso8601
            entries = (try? dec.decode([HistoryEntry].self, from: data)) ?? []
        }
        trim()
    }

    public var last: HistoryEntry? { entries.last }

    public func append(_ e: HistoryEntry) {
        guard limit > 0 else { return }
        entries.append(e)
        trim()
        save()
    }

    /// A config reload can change the limit. Shrinking trims at once; 0
    /// clears and deletes the file.
    public func setLimit(_ n: Int) {
        let n = max(0, n)
        guard n != limit else { return }
        limit = n
        if n == 0 { clear(); return }
        if trim() { save() }
    }

    public func clear() {
        entries = []
        try? FileManager.default.removeItem(at: url)
        onChange?()
    }

    @discardableResult
    private func trim() -> Bool {
        guard entries.count > limit else { return false }
        entries.removeFirst(entries.count - limit)
        return true
    }

    private func save() {
        defer { onChange?() }
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        guard let data = try? enc.encode(entries) else { return }
        let dir = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // Transcripts can be private: create the file owner-only.
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        try? data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
