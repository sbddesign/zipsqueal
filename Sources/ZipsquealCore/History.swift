import Foundation
#if canImport(Darwin)
import Darwin
#endif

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
              r.command != "show-history", r.command != "show-settings", r.command != "copy-last" else { return nil }
        return HistoryEntry(time: r.time, text: text, mode: mode,
                            state: Readout.state(for: r.result).rawValue, app: r.frontApp)
    }
}

/// Recent transcripts, newest last, kept on this Mac only in
/// `~/Library/Application Support/zipsqueal/history.json` (owner-only
/// permissions). At most `limit` entries; a limit of 0 keeps nothing and
/// deletes the file. Main thread only.
///
/// Disk failures are never silent: `fileError` says what went wrong, and
/// `clear()` only empties the list once the file is really gone, so a file
/// that couldn't be deleted can't hand its transcripts back later.
public final class HistoryStore {
    public let url: URL
    public private(set) var entries: [HistoryEntry] = []
    public private(set) var limit: Int
    /// The last disk problem, nil once the operation succeeds.
    public private(set) var fileError: String?
    /// Which operation `fileError` is about, so Retry repeats that one:
    /// a failed save is retried by saving (never by deleting everything).
    public enum FailedOp: Equatable, Sendable { case save, delete }
    public private(set) var failedOp: FailedOp?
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
            deleteFile()
            return
        }
        // A missing or unreadable file starts an empty history; it is a
        // convenience, not a record.
        if !Self.isDirectory(url), let data = try? Data(contentsOf: url) {
            let dec = JSONDecoder()
            dec.dateDecodingStrategy = .iso8601
            entries = (try? dec.decode([HistoryEntry].self, from: data)) ?? []
        }
        // A limit lowered while the app was closed: write the trim back, or
        // a later, higher limit would bring the dropped entries back.
        if trim() { save() }
    }

    /// nil while history is off, even if a failed delete left entries in
    /// memory: "copy last" must not hand back a transcript the user turned
    /// history off for.
    public var last: HistoryEntry? { limit == 0 ? nil : entries.last }

    /// What may be shown or copied: nothing while history is off, even if
    /// a failed delete left entries in memory (they are kept only so a
    /// retry knows the file still holds them).
    public var visibleEntries: [HistoryEntry] { limit == 0 ? [] : entries }

    /// Copying is allowed only for visible entries.
    public var canCopy: Bool { !visibleEntries.isEmpty }

    /// "copy last" in one step on the main thread: the off check, the
    /// lookup and the clipboard write can't be split by a Clear or a config
    /// reload. `write` puts the text on the clipboard. Returns the copied
    /// entry, or why nothing was copied.
    public func copyLast(write: (String) -> Void) -> Result<HistoryEntry, CopyLastRefusal> {
        if limit == 0 { return .failure(.off) }
        guard let e = entries.last else { return .failure(.empty) }
        write(e.text)
        return .success(e)
    }

    public enum CopyLastRefusal: Error, Equatable { case off, empty }

    /// Repeats the operation that failed. Returns whether it worked.
    @discardableResult
    public func retry() -> Bool {
        switch failedOp {
        case .save?:
            save()
            return fileError == nil
        case .delete?:
            return clear()
        case nil:
            return true
        }
    }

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

    /// Deletes the file, then empties the list. If the delete fails, the
    /// entries stay (on screen and in memory) and `fileError` says why, so
    /// the user can retry. Returns whether the history is now gone.
    @discardableResult
    public func clear() -> Bool {
        let ok = deleteFile()
        if ok { entries = [] }
        onChange?()
        return ok
    }

    /// True when the file is gone (or never existed). Only a path that
    /// lstat reports as missing counts as gone: an unreadable parent folder
    /// (EACCES) is an error, not "deleted". Unlinks the file itself; a
    /// folder at the path is refused, never removed recursively.
    @discardableResult
    private func deleteFile() -> Bool {
        var st = stat()
        if lstat(url.path, &st) != 0 {
            let e = errno
            if e == ENOENT { return deleted() }
            return deleteFailed("couldn't check \(url.path): \(String(cString: strerror(e)))")
        }
        if (st.st_mode & S_IFMT) == S_IFDIR {
            return deleteFailed("\(url.path) is a folder, not the history file; not deleting it")
        }
        if unlink(url.path) != 0 {
            let e = errno
            if e == ENOENT { return deleted() }
            return deleteFailed("couldn't delete \(url.path): \(String(cString: strerror(e)))")
        }
        return deleted()
    }

    private func deleted() -> Bool {
        fileError = nil
        failedOp = nil
        return true
    }

    private func deleteFailed(_ message: String) -> Bool {
        fileError = message
        failedOp = .delete
        return false
    }

    private static func isDirectory(_ url: URL) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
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
        do {
            let data = try enc.encode(entries)
            guard !Self.isDirectory(url) else {
                fileError = "\(url.path) is a folder, not the history file; history isn't being saved"
                failedOp = .save
                return
            }
            let fm = FileManager.default
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            // Transcripts can be private: create the file owner-only.
            if !fm.fileExists(atPath: url.path) {
                fm.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
            }
            try data.write(to: url, options: .atomic)
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            fileError = nil
            failedOp = nil
        } catch {
            fileError = "couldn't save history to \(url.path): \(error.localizedDescription)"
            failedOp = .save
        }
    }
}
