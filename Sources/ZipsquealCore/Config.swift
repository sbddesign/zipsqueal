import Foundation

/// The user's config file (`~/Library/Application Support/zipsqueal/config.json`),
/// validated and merged with the built-in defaults. Every section is
/// optional; a missing one means "use the defaults", which are exactly the
/// behaviour without a file. See docs/CONFIG.md and schema/config.schema.json.
public struct Config: Sendable {
    public static let version = 1

    public var commandHotkey: HotkeySpec
    public var dictationHotkey: HotkeySpec
    /// Hold to talk, or press to start / press again to stop.
    public var commandMode: HotkeyMode = .hold
    public var dictationMode: HotkeyMode = .hold
    /// Verb phrases (normalized words) per verb, longest first when matched.
    public var verbs: [Verb: [[String]]]
    /// Exact phrases (normalized words) per fixed command.
    public var phrases: [Phrase: [[String]]]
    public var bareAppNames: Bool
    public var apps: [AppAlias]
    public var commands: [Macro]
    public var vocabulary: [String]
    /// How many recent transcripts History… keeps (0 = off, nothing stored).
    public var historyLimit: Int = Config.defaultHistoryLimit

    /// Voice detector score a recording needs before its text is used
    /// (#33). 0 turns the detector off (the volume check alone decides).
    public var voiceThreshold: Double = Config.defaultVoiceThreshold

    public static let defaultHistoryLimit = 200
    public static let defaultVoiceThreshold = 0.5
    public static let maxHistoryLimit = 5000

    public enum Verb: String, CaseIterable, Sendable {
        case `switch`, window, click, pick, type, select
    }

    public enum Phrase: String, CaseIterable, Sendable {
        case nextField, previousField, escape, unfocus, showNumbers, hideNumbers, about, showHistory, copyLast, showSettings
        /// Move focus like Tab / Shift-Tab or the arrow keys (#26).
        case nextItem, previousItem
        /// AXPress the focused element (#26).
        case activate

        public var command: Command {
            switch self {
            case .nextField: .nextField
            case .previousField: .previousField
            case .escape: .escape
            case .unfocus: .unfocus
            case .showNumbers: .showNumbers
            case .hideNumbers: .hideNumbers
            case .about: .about
            case .showHistory: .showHistory
            case .copyLast: .copyLast
            case .showSettings: .showSettings
            case .nextItem: .moveFocus(forward: true, count: 1)
            case .previousItem: .moveFocus(forward: false, count: 1)
            case .activate: .activate
            }
        }
    }

    public struct AppAlias: Equatable, Sendable {
        /// The app's name as macOS shows it ("cmux", "Brave Browser").
        public var name: String
        /// Spoken forms, normalized ("seamux", "see mux").
        public var aliases: [[String]]
    }

    public struct Macro: Equatable, Sendable {
        /// Spoken phrases, normalized; matched exactly.
        public var say: [[String]]
        public var run: Run
        /// Front apps this macro applies to (case-insensitive names); nil = any.
        public var apps: [String]?
        /// Must be said twice within `Config.confirmSeconds`.
        public var confirm: Bool

        public enum Run: Equatable, Sendable {
            case keys(HotkeySpec)
            case action(Command)
        }

        /// First phrase, for the readout.
        public var displayName: String { say.first?.joined(separator: " ") ?? "?" }
    }

    public static let confirmSeconds = 5.0

    /// Phrase lists earlier releases wrote out in full in the default config
    /// file. A file that still has one of these unchanged gets the current
    /// default instead, so new built-in phrases reach existing users.
    /// Every built-in verb entry that existed before #26. Later ones give
    /// way to the user's own bindings; don't add new verbs here.
    public static let builtInVerbsBefore26: [Verb: Set<[String]>] = [
        .switch: [["switch", "to"], ["go", "to"], ["open"], ["focus"]],
        .window: [["window"]],
        .click: [["click", "on"], ["click"], ["press"]],
        .pick: [["pick"], ["number"]],
        .type: [["type"]],
    ]

    /// Every built-in phrase entry that existed before #21. Entries added
    /// since (here, or by any later release: new `Phrase` cases included)
    /// are not in this table, so they give way to the user's own bindings
    /// instead of breaking a file that used to load. When adding built-in
    /// phrases, don't add them here.
    public static let builtInBefore21: [Phrase: Set<[String]>] = [
        .nextField: [["next", "field"]],
        .previousField: [["previous", "field"], ["prev", "field"], ["last", "field"]],
        .escape: [["escape"], ["press", "escape"], ["cancel"]],
        .unfocus: [["unfocus"], ["defocus"], ["blur"]],
        .showNumbers: [["show", "numbers"], ["numbers"], ["show", "hints"], ["hints"]],
        .hideNumbers: [["hide", "numbers"], ["hide", "hints"], ["close", "numbers"], ["no", "numbers"]],
        .about: [["about", "zipsqueal"], ["about", "zip", "squeal"], ["about", "zipsquil"]],
    ]

    public static let shippedDefaultPhrases: [Phrase: [[[String]]]] = [
        // 0.1.0 (#13 config file .. #20)
        .escape: [[["escape"], ["press", "escape"], ["cancel"]]],
        .unfocus: [[["unfocus"], ["defocus"], ["blur"]]],
        .showNumbers: [[["show", "numbers"], ["numbers"], ["show", "hints"], ["hints"]]],
        .hideNumbers: [[["hide", "numbers"], ["hide", "hints"], ["close", "numbers"], ["no", "numbers"]]],
    ]

    /// The built-in behaviour.
    public static let defaults = Config(
        commandHotkey: .default,
        dictationHotkey: .defaultDictation,
        verbs: [
            .switch: [["switch", "to"], ["go", "to"], ["open"], ["focus"]],
            .window: [["window"]],
            .click: [["click", "on"], ["click"], ["press"]],
            .pick: [["pick"], ["number"]],
            .type: [["type"]],
            .select: [["select"]],
        ],
        phrases: [
            .nextField: [["next", "field"]],
            .previousField: [["previous", "field"], ["prev", "field"], ["last", "field"]],
            // Whisper's usual mishearings of short commands are listed too
            // (#21: owner run, "unfocus" came back as "unfocused").
            .escape: [["escape"], ["escaped"], ["press", "escape"], ["escape", "key"],
                      ["cancel"], ["canceled"], ["cancelled"]],
            .unfocus: [["unfocus"], ["unfocused"], ["un", "focus"], ["on", "focus"],
                       ["defocus"], ["defocused"], ["de", "focus"], ["blur"]],
            .showNumbers: [["show", "numbers"], ["show", "number"], ["show", "the", "numbers"], ["numbers"],
                           ["show", "hints"], ["hints"]],
            .hideNumbers: [["hide", "numbers"], ["hide", "number"], ["hide", "the", "numbers"], ["hide", "hints"],
                           ["close", "numbers"], ["no", "numbers"]],
            .about: [["about", "zipsqueal"], ["about", "zip", "squeal"], ["about", "zipsquil"]],
            // No "open history": "open" is a switch verb, and "open <alias>"
            // must keep reaching an app aliased "history".
            .showHistory: [["show", "history"], ["history"]],
            .copyLast: [["copy", "last"], ["copy", "that"], ["copy", "the", "last", "one"]],
            // Zipsqueal's own Settings window. Bare "settings" stays a
            // switch-to (System Settings); the name is required. Whisper's
            // spellings of the name are listed like `about`'s.
            .showSettings: [["zipsqueal", "settings"], ["zip", "squeal", "settings"], ["zipsquil", "settings"],
                            ["open", "zipsqueal", "settings"], ["open", "zip", "squeal", "settings"],
                            ["open", "zipsquil", "settings"], ["show", "zipsqueal", "settings"]],
            .nextItem: [["next"], ["next", "item"], ["tab"]],
            .previousItem: [["previous"], ["previous", "item"], ["shift", "tab"]],
            .activate: [["activate"], ["press", "that"], ["press", "it"]],
        ],
        bareAppNames: true,
        apps: [],
        commands: [],
        vocabulary: []
    )
}

/// How a push-to-talk key behaves.
public enum HotkeyMode: Equatable, Sendable {
    /// Record while the key is held.
    case hold
    /// Press to start, press again to stop; recording stops by itself after
    /// `maxSeconds` so the mic can't stay on by accident.
    case toggle(maxSeconds: Double)
    /// Hands-free (#31): press to open a listening session; phrases run
    /// as commands or are typed, split at pauses. Ends on 20 s of silence,
    /// the key again, Esc, "stop listening", or `maxSeconds` (a hard cap so
    /// the mic can't stay open indefinitely, default 10 min).
    case session(maxSeconds: Double, idleSeconds: Double)

    public static let defaultMaxSeconds = 60.0
    public static let maxAllowedSeconds = 300.0
    /// Hands-free limits; 0 = off, and both are off by default (owner,
    /// #46). The listening indicator is what keeps an open mic visible.
    public static let sessionSecondsRange = 60.0...86_400.0
    public static let sessionIdleRange = 5.0...3600.0
    public static let session = HotkeyMode.session(maxSeconds: 0, idleSeconds: 0)
    public static func validSessionMax(_ n: Double) -> Bool { n == 0 || sessionSecondsRange.contains(n) }
    public static func validSessionIdle(_ n: Double) -> Bool { n == 0 || sessionIdleRange.contains(n) }

    public var isToggle: Bool { if case .toggle = self { true } else { false } }
}

/// One problem found in a config file. `position` is nil only for errors
/// that have no place in the text (the file is empty, say).
public struct ConfigIssue: Equatable, Sendable, CustomStringConvertible {
    public let path: String
    public let message: String
    public let position: JSONLocator.Position?

    public init(path: String, message: String, position: JSONLocator.Position?) {
        self.path = path
        self.message = message
        self.position = position
    }

    public var description: String {
        let at = position.map { "\($0.line):\($0.column) " } ?? ""
        return "\(at)\(path.isEmpty ? "(top level)" : path): \(message)"
    }
}

/// Every problem in a config file, in file order.
public struct ConfigIssues: Error, Equatable, Sendable, CustomStringConvertible {
    public let issues: [ConfigIssue]
    public init(issues: [ConfigIssue]) { self.issues = issues }
    public var description: String { issues.map(\.description).joined(separator: "\n") }
}

public enum ConfigLoader {
    /// Parses and validates `text`. Returns the merged config, or every
    /// problem found (not just the first), so one `config check` run shows
    /// all of them.
    public static func load(_ text: String) -> Result<Config, ConfigIssues> {
        let data = Data(text.utf8)
        let root: Any
        do {
            root = try JSONSerialization.jsonObject(with: data)
        } catch {
            return .failure(ConfigIssues(issues: [syntaxIssue(error, text)]))
        }
        let loc = JSONLocator(text)
        var v = Validator(loc: loc)
        let config = v.build(root)
        let sorted = v.issues.enumerated().sorted { a, b in
            switch (a.element.position, b.element.position) {
            case let (pa?, pb?) where pa != pb: return (pa.line, pa.column) < (pb.line, pb.column)
            default: return a.offset < b.offset
            }
        }.map(\.element)
        return sorted.isEmpty ? .success(config) : .failure(ConfigIssues(issues: sorted))
    }

    private static func syntaxIssue(_ error: Error, _ text: String) -> ConfigIssue {
        let ns = error as NSError
        let message = (ns.userInfo["NSDebugDescription"] as? String) ?? ns.localizedDescription
        if let idx = ns.userInfo["NSJSONSerializationErrorIndex"] as? Int {
            // The index counts UTF-16 units; convert to a UTF-8 offset.
            let utf16 = Array(text.utf16)
            let prefix = String(decoding: utf16.prefix(min(idx, utf16.count)), as: UTF16.self)
            let pos = JSONLocator(text).position(ofOffset: prefix.utf8.count)
            return ConfigIssue(path: "", message: "not valid JSON: \(message)", position: pos)
        }
        return ConfigIssue(path: "", message: "not valid JSON: \(message)", position: nil)
    }

    /// The file written by `zipsqueal config init`: every default, spelled
    /// out, so an agent sees what can be changed.
    public static func defaultFileText() -> String {
        let d = Config.defaults
        return """
        {
          "version": 1,
          "note": "zipsqueal config. Every section is optional; a missing one uses the built-in default, which updates with zipsqueal. verbs and phrases are left out on purpose: add a section only to change it (copy the defaults from docs/CONFIG.md). Check edits with: zipsqueal config check",
          "hotkeys": { "command": "\(d.commandHotkey)", "dictation": "\(d.dictationHotkey)" },
          "bareAppNames": true,
          "apps": [
            { "name": "cmux", "aliases": ["seamux", "see mux"], "note": "example: spoken names for an app" }
          ],
          "commands": [
            { "say": ["new tab"], "keys": "cmd+t", "apps": ["Brave Browser"], "note": "example: a key macro for one app" },
            { "say": ["close tab"], "keys": "cmd+w", "confirm": true, "note": "risky keys need confirm: say it twice within 5 s" },
            { "say": ["go back"], "action": { "click": "Back" } }
          ],
          "vocabulary": [],
          "historyLimit": \(d.historyLimit),
          "voiceThreshold": \(d.voiceThreshold)
        }

        """
    }
}

/// Walks the parsed JSON, collecting issues with their positions.
private struct Validator {
    let loc: JSONLocator
    var issues: [ConfigIssue] = []
    /// Verb lists the file sets (the rest are built-in defaults). Only verbs
    /// the user added are checked for phrase clashes.
    var userVerbs: Set<Config.Verb> = []
    /// Phrase lists the file sets (not counting unchanged shipped defaults).
    var userPhrases: Set<Config.Phrase> = []

    mutating func issue(_ path: String, _ message: String) {
        issues.append(ConfigIssue(path: path, message: message, position: loc.position(of: path)))
    }

    /// Keys an object may have; "note" is allowed everywhere.
    mutating func checkKeys(_ obj: [String: Any], _ allowed: Set<String>, _ path: String) {
        for key in obj.keys.sorted() where key != "note" && !allowed.contains(key) {
            let p = path.isEmpty ? key : "\(path).\(key)"
            issue(p, "unknown key \"\(key)\" (allowed: \(allowed.sorted().joined(separator: ", ")), note)")
        }
        if let n = obj["note"], !(n is String) { issue(path.isEmpty ? "note" : "\(path).note", "must be a string") }
    }

    mutating func phraseList(_ any: Any?, _ path: String) -> [[String]]? {
        guard let arr = any as? [Any], !arr.isEmpty else {
            issue(path, "must be a non-empty list of phrases")
            return nil
        }
        var out: [[String]] = []
        for (i, el) in arr.enumerated() {
            guard let s = el as? String else { issue("\(path)[\(i)]", "must be a string"); continue }
            let w = Normalize.words(s)
            if w.isEmpty { issue("\(path)[\(i)]", "has no words") } else { out.append(w) }
        }
        return out
    }

    mutating func build(_ root: Any) -> Config {
        var c = Config.defaults
        guard let obj = root as? [String: Any] else {
            issue("", "the file must be one JSON object { … }")
            return c
        }
        checkKeys(obj, ["version", "hotkeys", "verbs", "phrases", "bareAppNames", "apps", "commands", "vocabulary", "historyLimit", "voiceThreshold"], "")

        if let v = obj["version"] {
            let isBool = CFGetTypeID(v as CFTypeRef) == CFBooleanGetTypeID()
            if isBool || (v as? Int) != Config.version { issue("version", "must be \(Config.version)") }
        } else {
            issue("", "missing \"version\": \(Config.version)")
        }

        if let h = obj["hotkeys"] {
            if let h = h as? [String: Any] {
                checkKeys(h, ["command", "dictation"], "hotkeys")
                let slots: [(String, WritableKeyPath<Config, HotkeySpec>, WritableKeyPath<Config, HotkeyMode>)] = [
                    ("command", \Config.commandHotkey, \Config.commandMode),
                    ("dictation", \Config.dictationHotkey, \Config.dictationMode),
                ]
                for (key, keyPath, modePath) in slots {
                    guard let raw = h[key] else { continue }
                    let p = "hotkeys.\(key)"
                    // "option+space" (hold), or { "keys": …, "mode": "hold" | "toggle", "maxSeconds": … }.
                    var keysText: String?
                    var keysPath = p
                    if let s = raw as? String {
                        keysText = s
                    } else if let o = raw as? [String: Any] {
                        checkKeys(o, ["keys", "mode", "maxSeconds", "idleSeconds"], p)
                        keysPath = "\(p).keys"
                        if let s = o["keys"] as? String { keysText = s } else { issue(keysPath, "must be a string like \"option+space\"") }
                        var mode = HotkeyMode.hold
                        switch o["mode"] {
                        case nil, "hold" as String: mode = .hold
                        case "toggle" as String: mode = .toggle(maxSeconds: HotkeyMode.defaultMaxSeconds)
                        case "session" as String: mode = .session
                        default: issue("\(p).mode", "must be \"hold\", \"toggle\" or \"session\"")
                        }
                        if let m = o["maxSeconds"] {
                            let isBool = CFGetTypeID(m as CFTypeRef) == CFBooleanGetTypeID()
                            if case .toggle = mode, !isBool, let n = (m as? NSNumber)?.doubleValue, n >= 1, n <= HotkeyMode.maxAllowedSeconds {
                                mode = .toggle(maxSeconds: n)
                            } else if case let .session(_, idle) = mode {
                                if !isBool, let n = (m as? NSNumber)?.doubleValue, HotkeyMode.validSessionMax(n) {
                                    mode = .session(maxSeconds: n, idleSeconds: idle)
                                } else {
                                    issue("\(p).maxSeconds", "must be 0 (no limit) or \(Int(HotkeyMode.sessionSecondsRange.lowerBound)) to \(Int(HotkeyMode.sessionSecondsRange.upperBound)) seconds for a session")
                                }
                            } else if case .hold = mode {
                                issue("\(p).maxSeconds", "only applies to \"mode\": \"toggle\" or \"session\"")
                            } else {
                                issue("\(p).maxSeconds", "must be a number of seconds from 1 to \(Int(HotkeyMode.maxAllowedSeconds))")
                            }
                        }
                        if let v = o["idleSeconds"] {
                            let isBool = CFGetTypeID(v as CFTypeRef) == CFBooleanGetTypeID()
                            if case let .session(max, _) = mode {
                                if !isBool, let n = (v as? NSNumber)?.doubleValue, HotkeyMode.validSessionIdle(n) {
                                    mode = .session(maxSeconds: max, idleSeconds: n)
                                } else {
                                    issue("\(p).idleSeconds", "must be 0 (never) or \(Int(HotkeyMode.sessionIdleRange.lowerBound)) to \(Int(HotkeyMode.sessionIdleRange.upperBound)) seconds")
                                }
                            } else {
                                issue("\(p).idleSeconds", "only applies to \"mode\": \"session\"")
                            }
                        }
                        c[keyPath: modePath] = mode
                    } else {
                        issue(p, "must be a key string like \"option+space\", or { \"keys\": …, \"mode\": \"hold\" | \"toggle\" | \"session\" }")
                        continue
                    }
                    guard let s = keysText else { continue }
                    do { c[keyPath: keyPath] = try HotkeySpec.parse(s) } catch {
                        issue(keysPath, "\"\(s)\" is not a hotkey (\(error)); it needs a modifier and one key")
                    }
                }
                if c.commandHotkey.keyCode == c.dictationHotkey.keyCode, c.commandHotkey.modifiers == c.dictationHotkey.modifiers {
                    issue("hotkeys", "command and dictation keys are the same")
                }
            } else { issue("hotkeys", "must be an object") }
        }

        if let v = obj["verbs"] {
            if let v = v as? [String: Any] {
                checkKeys(v, Set(Config.Verb.allCases.map(\.rawValue)), "verbs")
                for verb in Config.Verb.allCases {
                    guard v[verb.rawValue] != nil else { continue }
                    if let list = phraseList(v[verb.rawValue], "verbs.\(verb.rawValue)") {
                        c.verbs[verb] = list
                        userVerbs.insert(verb)
                    }
                }
            } else { issue("verbs", "must be an object") }
        }

        if let p = obj["phrases"] {
            if let p = p as? [String: Any] {
                checkKeys(p, Set(Config.Phrase.allCases.map(\.rawValue)), "phrases")
                for ph in Config.Phrase.allCases {
                    guard p[ph.rawValue] != nil else { continue }
                    if let list = phraseList(p[ph.rawValue], "phrases.\(ph.rawValue)") {
                        // A list that is exactly an earlier release's default
                        // was written by `config init`, not chosen: keep it
                        // tracking the current default (#21).
                        if Config.shippedDefaultPhrases[ph]?.contains(list) == true { continue }
                        c.phrases[ph] = list
                        userPhrases.insert(ph)
                    }
                }
            } else { issue("phrases", "must be an object") }
        }

        if let b = obj["bareAppNames"] {
            if let b = b as? Bool, CFGetTypeID(b as CFTypeRef) == CFBooleanGetTypeID() { c.bareAppNames = b } else {
                issue("bareAppNames", "must be true or false")
            }
        }

        if let a = obj["apps"] {
            if let a = a as? [Any] {
                c.apps = []
                for (i, el) in a.enumerated() {
                    let p = "apps[\(i)]"
                    guard let e = el as? [String: Any] else { issue(p, "must be an object { \"name\": …, \"aliases\": [ … ] }"); continue }
                    checkKeys(e, ["name", "aliases"], p)
                    guard let name = e["name"] as? String, !name.trimmingCharacters(in: .whitespaces).isEmpty else {
                        issue("\(p).name", "must be the app's name, e.g. \"Brave Browser\"")
                        continue
                    }
                    let aliases = phraseList(e["aliases"], "\(p).aliases") ?? []
                    c.apps.append(Config.AppAlias(name: name, aliases: aliases))
                }
            } else { issue("apps", "must be a list") }
        }

        if let m = obj["commands"] {
            if let m = m as? [Any] {
                c.commands = []
                for (i, el) in m.enumerated() {
                    if let macro = buildMacro(el, "commands[\(i)]") { c.commands.append(macro) }
                }
            } else { issue("commands", "must be a list") }
        }

        if let voc = obj["vocabulary"] {
            if let voc = voc as? [Any] {
                c.vocabulary = []
                for (i, el) in voc.enumerated() {
                    if let s = el as? String, !Normalize.words(s).isEmpty { c.vocabulary.append(s) } else {
                        issue("vocabulary[\(i)]", "must be a word or name")
                    }
                }
            } else { issue("vocabulary", "must be a list of words") }
        }

        if let h = obj["historyLimit"] {
            let isBool = CFGetTypeID(h as CFTypeRef) == CFBooleanGetTypeID()
            if !isBool, let n = h as? Int, (0...Config.maxHistoryLimit).contains(n), (h as? Double) == Double(n) {
                c.historyLimit = n
            } else {
                issue("historyLimit", "must be a whole number from 0 (history off) to \(Config.maxHistoryLimit)")
            }
        }

        if let v = obj["voiceThreshold"] {
            let isBool = CFGetTypeID(v as CFTypeRef) == CFBooleanGetTypeID()
            if !isBool, let n = v as? Double, n.isFinite, (0...1).contains(n) {
                c.voiceThreshold = n
            } else {
                issue("voiceThreshold", "must be a number from 0 (voice detector off) to 1")
            }
        }

        yieldDefaultVerbs(&c)
        yieldDefaultPhrases(&c)
        checkCollisions(c)
        return c
    }

    mutating func buildMacro(_ el: Any, _ p: String) -> Config.Macro? {
        guard let e = el as? [String: Any] else { issue(p, "must be an object"); return nil }
        checkKeys(e, ["say", "keys", "action", "apps", "confirm"], p)
        let say = phraseList(e["say"], "\(p).say")
        var confirm = false
        if let cf = e["confirm"] {
            if let b = cf as? Bool, CFGetTypeID(cf as CFTypeRef) == CFBooleanGetTypeID() { confirm = b } else {
                issue("\(p).confirm", "must be true or false")
            }
        }
        var apps: [String]?
        if let a = e["apps"] {
            if let a = a as? [String], !a.isEmpty { apps = a } else { issue("\(p).apps", "must be a non-empty list of app names") }
        }
        var run: Config.Macro.Run?
        switch (e["keys"], e["action"]) {
        case (nil, nil):
            issue(p, "needs \"keys\" or \"action\"")
        case (.some, .some):
            issue(p, "has both \"keys\" and \"action\"; pick one")
        case let (k?, nil):
            guard let s = k as? String else { issue("\(p).keys", "must be a string like \"cmd+t\""); break }
            do {
                let combo = try HotkeySpec.parseCombo(s)
                if combo.isRisky && !confirm {
                    issue("\(p).keys", "\"\(s)\" can quit, close or delete; add \"confirm\": true (say it twice to run)")
                }
                run = .keys(combo)
            } catch { issue("\(p).keys", "\"\(s)\" is not a key combination (\(error))") }
        case let (nil, a?):
            if let cmd = parseAction(a, "\(p).action") { run = .action(cmd) }
        }
        guard let say, let run, !say.isEmpty else { return nil }
        return Config.Macro(say: say, run: run, apps: apps, confirm: confirm)
    }

    /// A built-in action: "escape", or { "click": "Back" }. Never a shell
    /// command or script: there is no such action.
    mutating func parseAction(_ a: Any, _ p: String) -> Command? {
        let noArg: [String: Command] = [
            "escape": .escape, "unfocus": .unfocus, "nextField": .nextField, "previousField": .previousField,
            "showNumbers": .showNumbers, "hideNumbers": .hideNumbers,
        ]
        let withArg = ["click", "switchTo", "window", "type"]
        if let s = a as? String {
            if let c = noArg[s] { return c }
            issue(p, "unknown action \"\(s)\" (no-argument actions: \(noArg.keys.sorted().joined(separator: ", ")))")
            return nil
        }
        guard let o = a as? [String: Any], o.count == 1, let (k, v) = o.first else {
            issue(p, "must be an action name, or one of { \"click\" | \"switchTo\" | \"window\" | \"type\": \"…\" }")
            return nil
        }
        guard withArg.contains(k) else {
            issue("\(p).\(k)", "unknown action \"\(k)\" (allowed: \(withArg.joined(separator: ", ")))")
            return nil
        }
        guard let arg = v as? String, !arg.trimmingCharacters(in: .whitespaces).isEmpty else {
            issue("\(p).\(k)", "must be a non-empty string")
            return nil
        }
        switch k {
        case "click": return .click(label: arg)
        case "switchTo": return .switchTo(app: arg)
        case "window": return .window(title: arg)
        default: return .type(text: arg)
        }
    }

    /// A spoken phrase must mean one thing, and a verb must not swallow a
    /// fixed phrase or macro (e.g. a verb "show" would eat "show numbers").
    /// Built-in phrase lists grow between releases (#21 added "unfocused").
    /// A *newly added* built-in entry must never break a file that worked
    /// before, so in lists the file didn't set, drop new entries the user's
    /// own bindings already claim: a macro's phrase, a phrase list they set,
    /// a configured app name or alias (with bare app names on), or a phrase
    /// starting with a verb they added. Entries that were already
    /// built in keep the usual collision checks (a verb "show" is still
    /// rejected for swallowing "show numbers").
    /// Same rule for built-in verbs added later (#26 added "select"): in
    /// verb lists the file didn't set, a new built-in entry gives way to a
    /// word the user bound elsewhere (another verb list, a macro, a phrase
    /// list or, with bare app names on, an app name or alias).
    mutating func yieldDefaultVerbs(_ c: inout Config) {
        var claimed = Set<[String]>()
        for v in Config.Verb.allCases where userVerbs.contains(v) { claimed.formUnion(c.verbs[v] ?? []) }
        for m in c.commands { claimed.formUnion(m.say) }
        for ph in userPhrases { claimed.formUnion(c.phrases[ph] ?? []) }
        if c.bareAppNames {
            for a in c.apps { claimed.formUnion(a.aliases); claimed.insert(Normalize.words(a.name)) }
        }
        for v in Config.Verb.allCases where !userVerbs.contains(v) {
            let older = Config.builtInVerbsBefore26[v] ?? []
            c.verbs[v] = (c.verbs[v] ?? []).filter { older.contains($0) || !claimed.contains($0) }
        }
    }

    mutating func yieldDefaultPhrases(_ c: inout Config) {
        var claimed = Set<[String]>()
        for m in c.commands { claimed.formUnion(m.say) }
        for ph in userPhrases { claimed.formUnion(c.phrases[ph] ?? []) }
        // With bare app names on, a configured app name or alias on its own
        // switches apps; a new built-in phrase must not take that over.
        if c.bareAppNames {
            for a in c.apps {
                claimed.formUnion(a.aliases)
                claimed.insert(Normalize.words(a.name))
            }
        }
        // "<switch verb> <alias>" ("open zip squeal settings") reaches an
        // aliased app whether or not bare app names are on; a new built-in
        // phrase spelling that whole form must not take it over (#39 review).
        for a in c.apps {
            for name in a.aliases + [Normalize.words(a.name)] {
                for verb in c.verbs[.switch] ?? [] { claimed.insert(verb + name) }
            }
        }
        let addedVerbs = Config.Verb.allCases.filter(userVerbs.contains).flatMap { v in
            (c.verbs[v] ?? []).filter { Config.defaults.verbs[v]?.contains($0) != true }
        }
        for ph in Config.Phrase.allCases where !userPhrases.contains(ph) {
            let older = Config.builtInBefore21[ph] ?? [] // a phrase added later has no older entries: all of it yields
            c.phrases[ph] = (c.phrases[ph] ?? []).filter { words in
                older.contains(words)
                    || (!claimed.contains(words) && !addedVerbs.contains { words.count > $0.count && words.starts(with: $0) })
            }
        }
    }

    mutating func checkCollisions(_ c: Config) {
        var owner: [[String]: String] = [:]
        func claim(_ words: [String], _ who: String, _ path: String) {
            if let prev = owner[words], prev != who {
                issue(path, "\"\(words.joined(separator: " "))\" is already used by \(prev)")
            } else { owner[words] = who }
        }
        for ph in Config.Phrase.allCases {
            for (i, w) in (c.phrases[ph] ?? []).enumerated() { claim(w, "phrases.\(ph.rawValue)", "phrases.\(ph.rawValue)[\(i)]") }
        }
        for (mi, m) in c.commands.enumerated() {
            for (i, w) in m.say.enumerated() { claim(w, "commands[\(mi)]", "commands[\(mi)].say[\(i)]") }
        }
        var verbOwner: [[String]: String] = [:]
        for verb in Config.Verb.allCases {
            for (i, v) in (c.verbs[verb] ?? []).enumerated() {
                let path = "verbs.\(verb.rawValue)[\(i)]"
                if let prev = verbOwner[v], prev != verb.rawValue {
                    issue(path, "\"\(v.joined(separator: " "))\" is already a \(prev) verb")
                }
                verbOwner[v] = verb.rawValue
                // Phrases match first, so a user verb that starts a phrase
                // quietly loses that phrase's words: a "show" switch verb
                // could never switch to an app called "Numbers". Built-in
                // verbs are known not to clash in practice ("press" vs
                // "press escape").
                guard userVerbs.contains(verb), Config.defaults.verbs[verb]?.contains(v) != true else { continue }
                for (words, who) in owner.sorted(by: { $0.value < $1.value }) where words.count > v.count && words.starts(with: v) {
                    issue(path, "verb \"\(v.joined(separator: " "))\" is the start of \"\(words.joined(separator: " "))\" (\(who)); saying that runs \(who), so pick a verb that isn't the start of a phrase")
                }
            }
        }
    }
}

/// Say-it-twice for macros with `"confirm": true`: the first utterance
/// arms it, the same macro again within `Config.confirmSeconds` runs it.
///
/// What is armed is the whole `Key`: which config revision, which macro
/// (by content, not index) and which app it would go to. A reload that
/// moves another macro into the same slot, or a switch to another app
/// between the two utterances, therefore never confirms. Any other
/// utterance (including an unconfirmed macro) disarms it: callers `reset`.
public struct ConfirmGate: Sendable {
    public struct Key: Equatable, Sendable {
        public let revision: Int
        public let macro: Config.Macro
        public let targetPID: Int32
        public init(revision: Int, macro: Config.Macro, targetPID: Int32) {
            self.revision = revision
            self.macro = macro
            self.targetPID = targetPID
        }
    }

    private var pending: (key: Key, at: Double)?

    public init() {}

    /// True when this utterance confirms an armed macro and it should run.
    public mutating func confirm(_ key: Key, now: Double) -> Bool {
        if let p = pending, p.key == key, now - p.at <= Config.confirmSeconds, now >= p.at {
            pending = nil
            return true
        }
        pending = (key, now)
        return false
    }

    public mutating func reset() { pending = nil }
}
