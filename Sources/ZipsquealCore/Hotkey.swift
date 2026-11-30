import Foundation

/// A hotkey spec such as "option+space" or "ctrl+shift+f5", resolved to the
/// Carbon virtual key code and modifier mask `RegisterEventHotKey` takes.
/// Values come from Carbon's Events.h; kept here so parsing stays testable
/// without Carbon.
public struct HotkeySpec: Equatable, Sendable, CustomStringConvertible {
    public let keyCode: UInt32
    public let modifiers: UInt32
    public let description: String

    public static let `default` = try! HotkeySpec.parse("option+space")
    /// Dictation. Picked to avoid what is taken on the owner's Mac (checked
    /// 2026-11-29): Handy's option+space and option+shift+space, and macOS's
    /// input-source switching on ctrl+space and ctrl+option+space.
    public static let defaultDictation = try! HotkeySpec.parse("ctrl+option+d")

    // Carbon modifier bits (Events.h).
    public static let cmdKey: UInt32 = 0x0100
    public static let shiftKey: UInt32 = 0x0200
    public static let optionKey: UInt32 = 0x0800
    public static let controlKey: UInt32 = 0x1000

    public enum ParseError: Error, Equatable {
        case unknownToken(String)
        case noKey
        case twoKeys
        case noModifier
    }

    /// Bare Esc, registered only while the hint overlay is up so that the
    /// Esc key closes it. Bypasses `parse`, which demands a modifier.
    public static let escapeKey = HotkeySpec(keyCode: 53, modifiers: 0, description: "esc")

    /// A key combination for a config macro ("cmd+t", "escape", "cmd+shift+]").
    /// Unlike `parse`, a bare key is allowed: a macro sends keys, it doesn't
    /// listen for them.
    public static func parseCombo(_ spec: String) throws -> HotkeySpec {
        do { return try parse(spec) } catch ParseError.noModifier {
            let t = spec.lowercased().trimmingCharacters(in: .whitespaces)
            guard let code = keyCodes[t] else { throw ParseError.unknownToken(t) }
            return HotkeySpec(keyCode: code, modifiers: 0, description: t)
        }
    }

    /// Keys a macro may only send with `"confirm": true`: quitting,
    /// closing, deleting, force-quit, logging out.
    public var isRisky: Bool {
        let cmd = modifiers & Self.cmdKey != 0
        switch keyCode {
        case 12, 13: return cmd                       // cmd+q, cmd+w (and with shift/option)
        case 51, 117: return true                     // delete, forward delete, with anything
        case 53: return cmd && modifiers & Self.optionKey != 0 // cmd+option+esc
        default: return false
        }
    }

    /// The spec for a key press seen by the Settings key recorder. Nil for
    /// keys zipsqueal can't name, or without a modifier (a bare key would
    /// swallow normal typing).
    public static func recorded(keyCode: UInt32, command: Bool, shift: Bool, option: Bool, control: Bool) -> HotkeySpec? {
        guard let name = keyName[keyCode] else { return nil }
        var mods: UInt32 = 0
        var parts: [String] = []
        if control { mods |= controlKey; parts.append("ctrl") }
        if option { mods |= optionKey; parts.append("option") }
        if shift { mods |= shiftKey; parts.append("shift") }
        if command { mods |= cmdKey; parts.append("cmd") }
        guard mods != 0 else { return nil }
        return HotkeySpec(keyCode: keyCode, modifiers: mods, description: (parts + [name]).joined(separator: "+"))
    }

    /// One canonical name per key code, for writing specs back out.
    static let keyName: [UInt32: String] = {
        var m: [UInt32: String] = [:]
        let preferred = ["space", "return", "tab", "escape", "delete", "forwarddelete", "grave"]
        for (name, code) in keyCodes where m[code] == nil || preferred.contains(name) { m[code] = name }
        return m
    }()

    /// Requires at least one modifier: a bare key would swallow normal typing.
    public static func parse(_ spec: String) throws -> HotkeySpec {
        var mods: UInt32 = 0
        var key: UInt32?
        let tokens = spec.lowercased().split(separator: "+").map { $0.trimmingCharacters(in: .whitespaces) }
        for t in tokens {
            switch t {
            case "cmd", "command": mods |= cmdKey
            case "shift": mods |= shiftKey
            case "opt", "option", "alt": mods |= optionKey
            case "ctrl", "control": mods |= controlKey
            default:
                guard let code = keyCodes[t] else { throw ParseError.unknownToken(t) }
                if key != nil { throw ParseError.twoKeys }
                key = code
            }
        }
        guard let key else { throw ParseError.noKey }
        guard mods != 0 else { throw ParseError.noModifier }
        return HotkeySpec(keyCode: key, modifiers: mods, description: tokens.joined(separator: "+"))
    }

    // ANSI virtual key codes (Events.h kVK_*).
    static let keyCodes: [String: UInt32] = {
        var m: [String: UInt32] = [
            "space": 49, "return": 36, "enter": 36, "tab": 48, "escape": 53, "esc": 53,
            "`": 50, "grave": 50,
            "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97,
            "f7": 98, "f8": 100, "f9": 101, "f10": 109, "f11": 103, "f12": 111,
            "0": 29, "1": 18, "2": 19, "3": 20, "4": 21, "5": 23, "6": 22, "7": 26, "8": 28, "9": 25,
            "delete": 51, "backspace": 51, "forwarddelete": 117,
            "left": 123, "right": 124, "down": 125, "up": 126,
            "home": 115, "end": 119, "pageup": 116, "pagedown": 121,
            "[": 33, "]": 30, ",": 43, ".": 47, "/": 44, ";": 41, "'": 39, "-": 27, "=": 24, "\\": 42,
        ]
        let letters: [(String, UInt32)] = [
            ("a", 0), ("s", 1), ("d", 2), ("f", 3), ("h", 4), ("g", 5), ("z", 6), ("x", 7),
            ("c", 8), ("v", 9), ("b", 11), ("q", 12), ("w", 13), ("e", 14), ("r", 15),
            ("y", 16), ("t", 17), ("o", 31), ("u", 32), ("i", 34), ("p", 35), ("l", 37),
            ("j", 38), ("k", 40), ("n", 45), ("m", 46),
        ]
        for (k, v) in letters { m[k] = v }
        return m
    }()
}

/// Which hotkey pair should be registered, across config reloads that may
/// arrive while a key is held (a held Carbon hotkey can't be swapped).
/// Every reload replaces any pending pair with the latest config's, so the
/// pair applied on release is always what the file says now.
public struct HotkeyBindings: Equatable, Sendable {
    public struct Pair: Equatable, Sendable {
        public let command: HotkeySpec
        public let dictation: HotkeySpec
        public init(command: HotkeySpec, dictation: HotkeySpec) {
            self.command = command
            self.dictation = dictation
        }
    }

    public enum Step: Equatable, Sendable {
        /// Nothing to change.
        case keep
        /// Register this pair now.
        case apply(Pair)
        /// A key is held; this pair is pending until release.
        case deferred(Pair)
    }

    /// What is registered with Carbon right now; nil when nothing is (a new
    /// pair and the rollback both failed), so any valid pair is worth trying.
    public private(set) var registered: Pair?
    public private(set) var pending: Pair?

    public init(registered: Pair?) { self.registered = registered }

    /// A config reload asked for `desired`.
    public mutating func reload(desired: Pair, keyHeld: Bool) -> Step {
        if keyHeld {
            pending = desired == registered ? nil : desired
            return pending.map(Step.deferred) ?? .keep
        }
        pending = nil
        return desired == registered ? .keep : .apply(desired)
    }

    /// The held key was released: the pending pair to apply, if any.
    public mutating func released() -> Pair? {
        defer { pending = nil }
        guard let p = pending, p != registered else { return nil }
        return p
    }

    /// Record what is actually registered after an apply: the new pair, the
    /// old one after a rollback, or nil when neither could be registered.
    public mutating func didRegister(_ pair: Pair?) { registered = pair }
}
