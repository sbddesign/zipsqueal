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
