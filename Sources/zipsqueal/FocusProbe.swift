import AppKit
import ApplicationServices
import ZipsquealCore

/// `zipsqueal focusprobe`: why "next" / "previous" does what it does on an
/// element, without sending a key. Labels can be private: read the output
/// before you paste it anywhere.
enum FocusProbe {
    static func run(app name: String, label: String?, script: String?) -> Int32 {
        guard AXIsProcessTrusted() else {
            FileHandle.standardError.write(Data("focusprobe: no Accessibility permission (run it from Zipsqueal.app)\n".utf8))
            return 2
        }
        AXUIElementSetMessagingTimeout(AXElement.systemWide.ref, 2.0)
        let running = NSWorkspace.shared.runningApplications
        guard let app = running.first(where: { $0.bundleIdentifier == name })
            ?? running.first(where: { $0.localizedName?.caseInsensitiveCompare(name) == .orderedSame }) else {
            FileHandle.standardError.write(Data("focusprobe: \(name) is not running\n".utf8))
            return 1
        }
        let axApp = AXElement.app(app.processIdentifier)
        pid = app.processIdentifier
        webKit = AXFlags.isWebKitFamily(app) && FocusMovePlan.webKitUsesOptionTab(bundleID: app.bundleIdentifier)
        print("app: \(app.localizedName ?? "?") (\(app.bundleIdentifier ?? "?")), front: \(Actions.focusedApp()?.processIdentifier == app.processIdentifier)")
        switch axApp.focusRead() {
        case let .element(e): report("focused", e)
        case .none: print("focused: nothing")
        case let .failed(why): print("focused: unreadable (\(why))")
        }
        if let label {
            let s = AXSnapshot.take(app: app)
            let hits = s.nodes.filter { ($0.label ?? "").localizedCaseInsensitiveContains(label) }
            print("\nelements labelled like \"\(label)\": \(hits.count) of \(s.nodes.count)")
            if let first = hits.first { report("first match", first.element) }
        }
        if let script { runScript(script, app) }
        return 0
    }

    /// Runs commands as the menu app would after transcription: a fresh
    /// press-time snapshot per command, then `Actions.run`.
    static func runScript(_ script: String, _ app: NSRunningApplication) {
        let previous = NSWorkspace.shared.frontmostApplication
        let axApp = AXElement.app(app.processIdentifier)
        axApp.set(kAXFrontmostAttribute, kCFBooleanTrue)
        Thread.sleep(forTimeInterval: 0.6)
        let grammar = CommandGrammar(config: (try? ConfigStore().load().get()) ?? Config.defaults)
        for line in script.split(separator: ";").map({ $0.trimmingCharacters(in: .whitespaces) }) where !line.isEmpty {
            let pressRead = axApp.focusRead(pressTime: true)
            let pressFocus: AXElement? = if case let .element(e) = pressRead { e } else { nil }
            let pressWindow = axApp.element(kAXFocusedWindowAttribute)
            var snap = AXSnapshot.take(app: app, focusedAtPress: pressFocus)
            snap.windowAtPress = pressWindow
            snap.focusReadAtPress = pressRead
            let cmd = grammar.parse(line, appNames: [], frontApp: app.localizedName)
            var r = ActionRecord(time: Date(), transcript: line, command: cmd.logName, result: "")
            Actions.run(cmd, snapshot: snap, record: &r)
            print("\n> \(line)  [\(cmd.logName)] method=\(r.method ?? "-")\n  result: \(r.result)")
            if case let .element(e) = axApp.focusRead() {
                let plan = Actions.AXFocusEnv(pid: pid, app: axApp, webKit: webKit).plan(for: e).plan
                print("  focus now: \(Actions.describe(e)), next plan: \(plan), web: \(Actions.isOnWebPage(e))")
            } else {
                print("  focus now: none")
            }
            Thread.sleep(forTimeInterval: 0.3)
        }
        if let previous, previous.processIdentifier != app.processIdentifier { previous.activate() }
    }

    static var pid: pid_t = 0
    static var webKit = false

    static func report(_ title: String, _ e: AXElement) {
        print("\n\(title): \(Actions.describe(e)) subrole=\(e.subrole ?? "-") actions=\(e.actions)")
        var cur = e.element(kAXParentAttribute)
        var i = 0
        while let c = cur, i < 64 {
            let n = c.children.count
            print("  ^\(i) \(c.role) \(c.subrole ?? "") kids=\(n) \(c.label.map { "“\($0.prefix(30))”" } ?? "")")
            if c.role == "AXWindow" { break }
            cur = c.element(kAXParentAttribute)
            i += 1
        }
        let (raw, list) = Actions.planFor(e)
        let env = Actions.AXFocusEnv(pid: pid, app: AXElement.app(pid), webKit: webKit)
        print("plan: \(env.plan(for: e).plan) (role plan \(raw))\(list.map { ", list: \(Actions.describe($0))" } ?? ""), on web page: \(Actions.isOnWebPage(e)), WebKit app: \(webKit)")
        if let list {
            let sel = list.elements(kAXSelectedRowsAttribute).first ?? list.elements(kAXSelectedChildrenAttribute).first
            print("list selection: \(sel.map(Actions.describe) ?? "none reported")")
        }
    }
}
