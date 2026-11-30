import Foundation

/// The config file on disk: `~/Library/Application Support/zipsqueal/config.json`
/// (or `$ZSQ_CONFIG`). Loads, writes the default file on first run, and
/// watches for edits.
public final class ConfigStore {
    public let url: URL
    private let queue: DispatchQueue
    private var dirSource: DispatchSourceFileSystemObject?
    private var fileSource: DispatchSourceFileSystemObject?
    private var pending: DispatchWorkItem?
    private var lastStamp = ""
    private var onChange: (() -> Void)?
    /// Debounce for bursts of writes (editors write, chmod, rename…).
    public var debounce: TimeInterval = 0.3

    public static var defaultURL: URL {
        if let p = ProcessInfo.processInfo.environment["ZSQ_CONFIG"], !p.isEmpty {
            return URL(fileURLWithPath: (p as NSString).expandingTildeInPath)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/zipsqueal/config.json")
    }

    /// `queue` is where `onChange` runs (the app passes `.main`).
    public init(url: URL = ConfigStore.defaultURL, queue: DispatchQueue = .main) {
        self.url = url
        self.queue = queue
    }

    deinit {
        dirSource?.cancel()
        fileSource?.cancel()
    }

    /// Writes the default file if there is none. Never overwrites.
    @discardableResult
    public func ensureFile() throws -> Bool {
        guard !FileManager.default.fileExists(atPath: url.path) else { return false }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(ConfigLoader.defaultFileText().utf8).write(to: url, options: .withoutOverwriting)
        return true
    }

    /// The file's config. A missing file means the built-in defaults.
    public func load() -> Result<Config, ConfigIssues> {
        guard FileManager.default.fileExists(atPath: url.path) else { return .success(.defaults) }
        guard let data = try? Data(contentsOf: url) else {
            return .failure(ConfigIssues(issues: [ConfigIssue(path: "", message: "can't read \(url.path)", position: nil)]))
        }
        return ConfigLoader.load(String(decoding: data, as: UTF8.self))
    }

    /// Calls `onChange` on `queue` after the file's contents change.
    ///
    /// Two watches, because edits arrive two ways: an in-place write
    /// (`echo > file`, many editors) changes the file without touching the
    /// directory, and an atomic replace (write a temp, rename it over; most
    /// agents and safe-save editors) swaps the inode, which a file watch alone
    /// loses. So the directory is watched for replacements and the current
    /// file for writes; the file watch is re-opened after each replacement.
    /// A stamp (inode, size, mtime) filters out other files in the directory
    /// and no-op events, and bursts are debounced into one call.
    public func watch(_ onChange: @escaping () -> Void) {
        self.onChange = onChange
        lastStamp = stamp()
        let dir = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let fd = open(dir.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete, .link], queue: queue)
        src.setEventHandler { [weak self] in self?.changed() }
        src.setCancelHandler { close(fd) }
        src.resume()
        dirSource = src
        watchFile()
    }

    private func watchFile() {
        fileSource?.cancel()
        fileSource = nil
        let fd = open(url.path, O_EVTONLY)
        guard fd >= 0 else { return } // no file yet: the directory watch sees it appear
        let src = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write, .extend, .attrib, .rename, .delete], queue: queue)
        src.setEventHandler { [weak self] in self?.changed() }
        src.setCancelHandler { close(fd) }
        src.resume()
        fileSource = src
    }

    private func changed() {
        pending?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self else { return }
            // The file may have been replaced: follow the new inode.
            self.watchFile()
            let now = self.stamp()
            guard now != self.lastStamp else { return }
            self.lastStamp = now
            self.onChange?()
        }
        pending = w
        queue.asyncAfter(deadline: .now() + debounce, execute: w)
    }

    /// inode / size / mtime (ns): tells a real change of this file from
    /// events about other files in the directory. "missing" when there is
    /// no file. Settings records it on open for its lost-update check.
    public func currentStamp() -> String { stamp() }

    private func stamp() -> String {
        var st = stat()
        guard stat(url.path, &st) == 0 else { return "missing" }
        return "\(st.st_ino)/\(st.st_size)/\(st.st_mtimespec.tv_sec).\(st.st_mtimespec.tv_nsec)"
    }
}
