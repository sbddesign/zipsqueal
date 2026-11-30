import Foundation

/// Whether typed text may be posted: keyboard focus must still be where it
/// was at key press. Generic over the element type so it is testable without AX.
public enum FocusDecision: Equatable, Sendable {
    /// Same app, same focused element.
    case ok
    /// Same app, but it exposes no focused element, so the destination
    /// can't be verified. Callers must not type.
    case appLevelOnly
    case noAppAtPress
    case appChanged
    case elementChanged
}

public func focusDecision<E: Equatable>(pressApp: Int32?, nowApp: Int32?, pressElement: E?, nowElement: E?) -> FocusDecision {
    guard let pressApp else { return .noAppAtPress }
    guard nowApp == pressApp else { return .appChanged }
    guard let pressElement else { return .appLevelOnly }
    guard let nowElement, nowElement == pressElement else { return .elementChanged }
    return .ok
}

/// Indices of labeled pressable nodes that are click targets. When a
/// pressable node and a pressable ancestor carry the same label, they are
/// one control (an Electron group wrapping its button), so the ancestor is
/// dropped and only the innermost is kept. `parent` indexes into `nodes`.
public func clickTargetIndices(labels: [String?], pressable: [Bool], parent: [Int?]) -> [Int] {
    precondition(labels.count == pressable.count && labels.count == parent.count)
    let labeled = labels.indices.filter { pressable[$0] && labels[$0] != nil }
    var wrappers = Set<Int>()
    for i in labeled {
        let key = Normalize.words(labels[i]!)
        var p = parent[i]
        while let pi = p {
            if pressable[pi], let l = labels[pi], Normalize.words(l) == key { wrappers.insert(pi) }
            p = parent[pi]
        }
    }
    return labeled.filter { !wrappers.contains($0) }
}

/// Result of reading the focused element: AX can say "there is none"
/// (`noValue`), return one, or fail. A failed read must never count as
/// "focus moved".
public enum FocusRead<E: Equatable>: Equatable {
    case element(E)
    case none
    case failed(String)
}

/// Did focus leave `field`? nil means unknown (the read failed).
public func focusLeft<E: Equatable>(_ field: E, _ read: FocusRead<E>) -> Bool? {
    switch read {
    case let .element(e): e != field
    case .none: true
    case .failed: nil
    }
}

/// Roles a person types into: "unfocus" only has work to do when focus is
/// on one of these. Web inputs and contenteditable are AXTextField /
/// AXTextArea; AXComboBox is Chromium's URL bar.
public let unfocusTextRoles: Set<String> = ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"]

/// Whether the focused element at key press is one "unfocus" should leave.
/// Anything else (a button, the page, a list) is already out of the text.
public func unfocusNeeded(role: String, subrole: String?) -> Bool {
    unfocusTextRoles.contains(role) || subrole == "AXSearchField"
}

/// What an AX read of the focused element returned, without AX types.
public enum FocusReadStatus: Equatable, Sendable {
    case element
    case noValue
    case attributeUnsupported
    case error(String)
}

/// Maps an AX focus read. `noValue` is "nothing focused". `attributeUnsupported`
/// is too for live checks (some apps say it when nothing is focused), but
/// at key press, where it decides "already unfocused", it's unknown: the
/// app can't say what has focus (#32 review).
public func focusRead<E: Equatable>(_ status: FocusReadStatus, _ element: E?, pressTime: Bool = false) -> FocusRead<E> {
    switch status {
    case .element: return element.map { .element($0) } ?? .failed("not an element")
    case .noValue: return .none
    case .attributeUnsupported: return pressTime ? .failed("attributeUnsupported") : .none
    case let .error(name): return .failed(name)
    }
}

/// Where "unfocus" starts, from the press-time focus read.
public enum UnfocusStart<E: Equatable>: Equatable {
    /// Focus is in text: leave it.
    case leave(E)
    /// Focus is on something that isn't text: nothing to do.
    case alreadyOff(E)
    /// The app reported no focused element: nothing to do.
    case nothingFocused
    /// The read failed (or wasn't taken), or the element's role can't be
    /// read: unknown, so neither act nor claim success.
    case unknown(String)
}

/// `roles` gives the element's role (nil = unreadable) and subrole.
public func unfocusStart<E: Equatable>(_ read: FocusRead<E>?, roles: (E) -> (role: String?, subrole: String?)) -> UnfocusStart<E> {
    switch read {
    case nil: return .unknown("focus at key press wasn't recorded")
    case .none?: return .nothingFocused
    case let .failed(why)?: return .unknown(why)
    case let .element(e)?:
        let r = roles(e)
        guard let role = r.role else { return .unknown("the focused element's role is unreadable") }
        return unfocusNeeded(role: role, subrole: r.subrole) ? .leave(e) : .alreadyOff(e)
    }
}

/// Before each `unfocus` fallback: is the destination still the one from key
/// press? The user may have switched apps or windows while transcription
/// or an earlier fallback ran; a key event must never land elsewhere.
public enum UnfocusPrecheck: Equatable, Sendable {
    case proceed
    case appChanged
    case windowChanged
    case fieldChanged
    case unreadable
}

public func unfocusPrecheck<E: Equatable>(
    pid: Int32, livePID: Int32?, window: E?, liveWindow: E?, field: E, liveFocused: FocusRead<E>
) -> UnfocusPrecheck {
    guard livePID == pid else { return .appChanged }
    if let window { guard liveWindow == window else { return .windowChanged } }
    switch liveFocused {
    case let .element(e): return e == field ? .proceed : .fieldChanged
    case .none: return .fieldChanged
    case .failed: return .unreadable
    }
}
