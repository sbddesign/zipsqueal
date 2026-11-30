import Foundation
import ZipsquealCore

/// The config file on disk: `~/Library/Application Support/zipsqueal/config.json`
/// (or `$ZSQ_CONFIG`). Loads, writes the commented default on first run, and
/// watches for edits.
final class ConfigStore {
    let url: URL
    private var dirSource: DispatchSourceFileSystemObject?
    private var pending: DispatchWorkItem?

    static var defaultURL: URL {
        if let p = ProcessInfo.processInfo.environment["ZSQ_CONFIG"], !p.isEmpty {
            return URL(fileURLWithPath: (p as NSString).expandingTildeInPath)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/zipsqueal/config.json")
    }

    init(url: URL = ConfigStore.defaultURL) { self.url = url }

    /// Writes the default file if there is none. Never overwrites.
    @discardableResult
    func ensureFile() throws -> Bool {
        guard !FileManager.default.fileExists(atPath: url.path) else { return false }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(ConfigLoader.defaultFileText().utf8).write(to: url, options: .withoutOverwriting)
        return true
    }

    /// The file's config. A missing file means the built-in defaults.
    func load() -> Result<Config, ConfigIssues> {
        guard FileManager.default.fileExists(atPath: url.path) else { return .success(.defaults) }
        guard let data = try? Data(contentsOf: url) else {
            return .failure(ConfigIssues(issues: [ConfigIssue(path: "", message: "can't read \(url.path)", position: nil)]))
        }
        return ConfigLoader.load(String(decoding: data, as: UTF8.self))
    }

    /// Calls `onChange` on the main queue after the file changes. Watches the
    /// directory rather than the file, because editors and agents usually
    /// replace the file (write a temp, rename), which a file watch misses.
    /// Debounced so a burst of writes reloads once.
    func watch(_ onChange: @escaping () -> Void) {
        let dir = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let fd = open(dir.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete, .extend], queue: .main)
        var lastStamp = stamp()
        src.setEventHandler { [weak self] in
            guard let self else { return }
            self.pending?.cancel()
            let w = DispatchWorkItem {
                let now = self.stamp()
                guard now != lastStamp else { return } // another file in the directory changed
                lastStamp = now
                onChange()
            }
            self.pending = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: w)
        }
        src.setCancelHandler { close(fd) }
        src.resume()
        dirSource = src
    }

    /// Modification date + size, to tell our file's changes from others'.
    private func stamp() -> String {
        let a = try? FileManager.default.attributesOfItem(atPath: url.path)
        let d = (a?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let s = (a?[.size] as? Int) ?? -1
        return "\(d)/\(s)"
    }
}
