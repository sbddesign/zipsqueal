import AppKit
import ApplicationServices
import ZipsquealCore

/// Thin wrapper over AXUIElement. Every call can fail (app busy, element gone,
/// no permission); failures read as nil.
struct AXElement: Equatable, @unchecked Sendable {
    let ref: AXUIElement

    static func app(_ pid: pid_t) -> AXElement { AXElement(ref: AXUIElementCreateApplication(pid)) }
    static var systemWide: AXElement { AXElement(ref: AXUIElementCreateSystemWide()) }

    func attr(_ name: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(ref, name as CFString, &v) == .success ? v : nil
    }

    func string(_ name: String) -> String? {
        guard let s = attr(name) as? String else { return nil }
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    func bool(_ name: String) -> Bool? { (attr(name) as? NSNumber)?.boolValue }

    /// Like `element`, but keeps the difference between "no value" and a
    /// failed read.
    /// `pressTime`: an unsupported attribute is unknown, not "nothing
    /// focused" (see ZipsquealCore `focusRead`).
    func focusRead(_ name: String = kAXFocusedUIElementAttribute, pressTime: Bool = false) -> FocusRead<AXElement> {
        var v: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(ref, name as CFString, &v)
        let status: FocusReadStatus = switch err {
        case .success: .element
        case .noValue: .noValue
        case .attributeUnsupported: .attributeUnsupported
        default: .error(err.name)
        }
        let el: AXElement? = if let v, CFGetTypeID(v) == AXUIElementGetTypeID() { AXElement(ref: v as! AXUIElement) } else { nil }
        return ZipsquealCore.focusRead(status, el, pressTime: pressTime)
    }

    func element(_ name: String) -> AXElement? {
        guard let v = attr(name), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return AXElement(ref: v as! AXUIElement)
    }

    func elements(_ name: String) -> [AXElement] {
        guard let arr = attr(name) as? [AnyObject] else { return [] }
        return arr.compactMap {
            CFGetTypeID($0) == AXUIElementGetTypeID() ? AXElement(ref: $0 as! AXUIElement) : nil
        }
    }

    var role: String { string(kAXRoleAttribute) ?? "?" }
    /// The role, or nil when it can't be read (where "?" would be a guess).
    var readableRole: String? { string(kAXRoleAttribute) }
    var subrole: String? { string(kAXSubroleAttribute) }
    var children: [AXElement] { elements(kAXChildrenAttribute) }

    var actions: [String] {
        var names: CFArray?
        guard AXUIElementCopyActionNames(ref, &names) == .success else { return [] }
        return (names as? [String]) ?? []
    }

    @discardableResult
    func set(_ name: String, _ value: CFTypeRef) -> AXError {
        AXUIElementSetAttributeValue(ref, name as CFString, value)
    }

    @discardableResult
    func perform(_ action: String) -> AXError {
        AXUIElementPerformAction(ref, action as CFString)
    }

    /// The text a person would call this element by. AX apps put it in
    /// different places: title, description, a linked title element, help,
    /// placeholder, or (for links and static text) the value.
    var label: String? {
        if let t = string(kAXTitleAttribute) { return t }
        if let d = string(kAXDescriptionAttribute) { return d }
        if let te = element(kAXTitleUIElementAttribute), let t = te.string(kAXValueAttribute) ?? te.string(kAXTitleAttribute) {
            return t
        }
        if let p = string(kAXPlaceholderValueAttribute) { return p }
        if let h = string(kAXHelpAttribute) { return h }
        if ["AXLink", "AXStaticText", "AXMenuButton", "AXPopUpButton"].contains(role),
           let v = string(kAXValueAttribute), v.count <= 80 {
            return v
        }
        // Electron/Chromium: an unlabeled button often wraps one static text child.
        if role == "AXButton", let kid = children.first(where: { $0.role == "AXStaticText" }),
           let v = kid.string(kAXValueAttribute), v.count <= 80 {
            return v
        }
        return nil
    }

    static func == (a: AXElement, b: AXElement) -> Bool { CFEqual(a.ref, b.ref) }
}

/// Roles a person edits text in. Web content uses AXTextArea/AXTextField for
/// inputs and contenteditable; AXComboBox is the URL bar in Chromium.
let textInputRoles: Set<String> = unfocusTextRoles

struct AXNode: @unchecked Sendable {
    let element: AXElement
    let role: String
    let subrole: String?
    let label: String?
    let actions: [String]
    let depth: Int
    /// Index of the parent in `AXSnapshot.nodes`; nil for the window.
    let parent: Int?

    var pressable: Bool { actions.contains(kAXPressAction) }
    /// A form: native AXForm, or a web <form> (WebKit: AXGroup, AXLandmarkForm).
    var isForm: Bool { role == "AXForm" || subrole == "AXLandmarkForm" }
    var isTextInput: Bool {
        textInputRoles.contains(role) || subrole == "AXSearchField"
    }
}

/// Everything a command needs from the front app, taken once per utterance
/// while the key is held.
struct AXSnapshot: @unchecked Sendable {
    let app: NSRunningApplication?
    let window: AXElement?
    let windowTitles: [(title: String, element: AXElement)]
    let nodes: [AXNode]
    let truncated: Bool
    let elapsedMs: Double
    /// Set when the press-time walk found a bare Chromium/Electron shell
    /// and re-set the flag: how long the refill wait took.
    var refillMs: Double? = nil
    /// The element with keyboard focus at key press: where dictation is meant to go.
    let focused: AXElement?
    /// The focused window read in the hotkey press handler, separate from
    /// `window` (which may fall back to the main/first window to have
    /// something to walk, and may be re-read during the Electron refill).
    /// Commands that send keys check against this one; nil = unknown.
    var windowAtPress: AXElement? = nil
    /// The press-time focus read, keeping "nothing focused" apart from "the
    /// read failed" (which `focused` collapses into nil). nil = not recorded.
    var focusReadAtPress: FocusRead<AXElement>? = nil

    var pressables: [AXNode] { nodes.filter { $0.pressable && $0.label != nil } }

    /// Labeled pressables for `click`, minus wrappers: when a pressable
    /// group and the button inside it share a label (common in Electron and
    /// web trees), they are one control, so keep only the innermost.
    var clickTargets: [AXNode] { clickTargetIndices.map { nodes[$0] } }

    /// Node indices of `clickTargets`, in the same order.
    var clickTargetIndices: [Int] {
        ZipsquealCore.clickTargetIndices(labels: nodes.map(\.label), pressable: nodes.map(\.pressable), parent: nodes.map(\.parent))
    }

    var textInputs: [AXNode] { nodes.filter(\.isTextInput) }

    /// Index of the press-time focused element in `nodes`, if walked.
    var focusedIndex: Int? { focused.flatMap { f in nodes.firstIndex { $0.element == f } } }

    static let maxNodes = 4000
    static let maxDepth = 60

    /// Snapshot of `app`'s front window. `focusedAtPress` is the focused
    /// element read in the hotkey press handler; the walk itself may run
    /// later on the work queue, by which time focus may have moved.
    static func take(app: NSRunningApplication?, focusedAtPress: AXElement?) -> AXSnapshot {
        let start = DispatchTime.now()
        guard let app else {
            return AXSnapshot(app: nil, window: nil, windowTitles: [], nodes: [], truncated: false, elapsedMs: 0, focused: nil)
        }
        let axApp = AXElement.app(app.processIdentifier)
        let windows = axApp.elements(kAXWindowsAttribute)
        let titles = windows.compactMap { w in w.string(kAXTitleAttribute).map { (title: $0, element: w) } }
        let focused = focusedAtPress
        let window = axApp.element(kAXFocusedWindowAttribute) ?? axApp.element(kAXMainWindowAttribute) ?? windows.first
        var nodes: [AXNode] = []
        var truncated = false
        if let window {
            // On-screen subtrees first, so a long scrolled-off list can't use
            // up the budget before a later pane (TreeWalk).
            let w = TreeWalk.walk(root: window, children: { $0.children }, frame: { $0.frame },
                                  window: window.frame, maxNodes: maxNodes, maxDepth: maxDepth)
            nodes = w.visits.map { v in
                AXNode(element: v.element, role: v.element.role, subrole: v.element.subrole, label: v.element.label,
                       actions: v.element.actions, depth: v.depth, parent: v.parent)
            }
            truncated = w.truncated
        }
        let ms = Double(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1e6
        return AXSnapshot(app: app, window: window, windowTitles: titles, nodes: nodes, truncated: truncated, elapsedMs: ms,
                          focused: focused)
    }

    /// For callers with no press moment (axdump): focus as of now.
    static func take(app: NSRunningApplication?) -> AXSnapshot {
        take(app: app, focusedAtPress: app.flatMap { AXElement.app($0.processIdentifier).element(kAXFocusedUIElementAttribute) })
    }

}

enum AXFlags {
    /// Ask Chromium/Electron to build its full accessibility tree. Electron
    /// reads AXManualAccessibility; Chromium reads AXEnhancedUserInterface
    /// (which also disables window animations, a known side effect window
    /// managers complain about). Returns each attribute's AXError.
    static func enable(pid: pid_t) -> (manual: AXError, enhanced: AXError) {
        let app = AXElement.app(pid)
        let m = app.set("AXManualAccessibility", kCFBooleanTrue)
        let e = app.set("AXEnhancedUserInterface", kCFBooleanTrue)
        return (m, e)
    }

    /// Electron version from the bundle's Electron Framework, if any
    /// ("45.4.1"). Chromium browsers return nil.
    static func electronVersion(_ app: NSRunningApplication) -> String? {
        guard let url = app.bundleURL?.appendingPathComponent(
            "Contents/Frameworks/Electron Framework.framework/Resources/Info.plist"),
              let plist = NSDictionary(contentsOf: url) else { return nil }
        return plist["CFBundleVersion"] as? String
    }

    /// Chromium and Electron apps ship a "<Name> Framework.framework"
    /// ("Electron Framework", "Brave Browser Framework"). Native apps don't.
    static func isChromiumFamily(_ app: NSRunningApplication) -> Bool {
        guard let url = app.bundleURL?.appendingPathComponent("Contents/Frameworks"),
              let names = try? FileManager.default.contentsOfDirectory(atPath: url.path) else { return false }
        return names.contains { $0.hasSuffix(" Framework.framework") }
    }

    /// Apps whose web pages are WebKit: Safari and WKWebView apps (Buzz is
    /// Tauri). Not Chromium/Electron, and not Firefox (its engine is
    /// Contents/MacOS/XUL). Only consulted when focus is in an AXWebArea,
    /// so native apps that also qualify never use it.
    static func isWebKitFamily(_ app: NSRunningApplication) -> Bool {
        guard !isChromiumFamily(app), let url = app.bundleURL else { return false }
        return !FileManager.default.fileExists(atPath: url.appendingPathComponent("Contents/MacOS/XUL").path)
    }
}

extension AXError {
    var name: String {
        switch self {
        case .success: "success"
        case .attributeUnsupported: "attributeUnsupported"
        case .actionUnsupported: "actionUnsupported"
        case .apiDisabled: "apiDisabled (no Accessibility permission)"
        case .cannotComplete: "cannotComplete"
        case .illegalArgument: "illegalArgument"
        case .invalidUIElement: "invalidUIElement"
        case .noValue: "noValue"
        case .notImplemented: "notImplemented"
        case .failure: "failure"
        default: "AXError(\(rawValue))"
        }
    }
}
