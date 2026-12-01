import AppKit
import AVFoundation
import ZipsquealCore

let usage = """
usage:
  zipsqueal [--hotkey option+space] [--dictation-hotkey ctrl+option+d] [--no-prompt]
      Menu bar app. Hold the command key, say a command, release. Hold the
      dictation key to type what you say instead.
      Keys, verbs, app aliases and macros come from the config file (see
      `zipsqueal config path`); --hotkey / --dictation-hotkey override it for
      this run.
      --no-prompt    don't bias whisper toward running app names
  zipsqueal axdump [--app <name|bundle-id>]... [--no-flag] [--no-activate] [--max-labels N]
                   [--poll-ms 250] [--poll-timeout-ms 3000]
      Markdown dump of each test app's front-window AX tree, before and after
      the Chromium/Electron accessibility flag.
  zipsqueal focusprobe --app <name|bundle-id> [--label <text>] [--run "select x; next; previous"]
      For the focused element (and the first element whose label contains
      <text>), print its ancestors and what "next" / "previous" would send
      there. Read-only without --run. With --run it brings the app to the
      front, runs each ;-separated command as if spoken (same code as the
      menu app, keys included), prints each result, then gives the front
      back to the app that had it.
  zipsqueal vad-calibrate [--minutes 10] [--threshold 0.5] [--file <audio-file>] [--verbose]
      Guided mic run for the voice detector: prompts you through speaking,
      typing, dictating, silence and your usual background, scores every
      second, and summarizes how voiceThreshold would treat each part.
      Saves only the scores (~/Library/Logs/zipsqueal/vad-calibration-*.jsonl),
      never audio. --file scores a recording instead of the mic. --verbose
      prints every second's scores instead of one live status line.
  zipsqueal session-sim <audio-file> [--chunk-ms 100]
      Run a recording through the hands-free pipeline as if it were the mic
      (voice detector, pauses, whisper, hold-and-merge) and print what each
      phrase would do. Runs nothing.
  zipsqueal transcribe <audio-file> [--no-prompt]
      Transcribe a file with the local model and time it (no mic, no AX).
  zipsqueal parse <text>
      Show how a transcript parses, with the config file.
  zipsqueal icon-check
      Draw the menu bar icon and count its opaque pixels. Exit 1 if blank.
  zipsqueal config path | init | check [file]
      path:  print the config file's location
      init:  write the default config file (never overwrites)
      check: validate (default: the config file); errors as line:column path: message.
             Exit 0 when valid, 1 when not.

"""

func fail(_ msg: String) -> Never {
    FileHandle.standardError.write(Data((msg + "\n").utf8))
    exit(64)
}

var args = Array(CommandLine.arguments.dropFirst())

func takeValue(_ flag: String) -> String? {
    guard let i = args.firstIndex(of: flag) else { return nil }
    guard i + 1 < args.count else { fail("\(flag) needs a value") }
    let v = args[i + 1]
    args.removeSubrange(i...(i + 1))
    return v
}

func takeFlag(_ flag: String) -> Bool {
    guard let i = args.firstIndex(of: flag) else { return false }
    args.remove(at: i)
    return true
}

if takeFlag("--help") || takeFlag("-h") {
    print(usage)
    exit(0)
}

switch args.first {
case "axdump":
    args.removeFirst()
    var o = AXDump.Options()
    while let a = takeValue("--app") { o.apps.append(a) }
    o.setFlag = !takeFlag("--no-flag")
    o.activate = !takeFlag("--no-activate")
    if let n = takeValue("--max-labels") { o.maxLabels = Int(n) ?? o.maxLabels }
    if let n = takeValue("--poll-ms") { o.poll.intervalMs = max(1, Int(n) ?? o.poll.intervalMs) }
    if let n = takeValue("--poll-timeout-ms") { o.poll.timeoutMs = max(0, Int(n) ?? o.poll.timeoutMs) }
    guard args.isEmpty else { fail("unknown arguments: \(args)\n\n\(usage)") }
    exit(AXDump.run(o))

case "focusprobe":
    args.removeFirst()
    guard let appName = takeValue("--app") else { fail(usage) }
    let label = takeValue("--label")
    let script = takeValue("--run")
    guard args.isEmpty else { fail("unknown arguments: \(args)\n\n\(usage)") }
    exit(FocusProbe.run(app: appName, label: label, script: script))

case "vad-calibrate":
    args.removeFirst()
    var o = Calibrate.Options()
    if let m = takeValue("--minutes") { guard let v = Double(m), v > 0, v <= 60 else { fail("--minutes must be 0-60") }; o.minutes = v }
    if let t = takeValue("--threshold") { guard let v = Double(t), (0...1).contains(v) else { fail("--threshold must be 0-1") }; o.threshold = v }
    o.file = takeValue("--file")
    o.verbose = takeFlag("--verbose")
    guard args.isEmpty else { fail("unknown arguments: \(args)\n\n\(usage)") }
    exit(Calibrate.run(o))

case "session-sim":
    args.removeFirst()
    let chunk = takeValue("--chunk-ms").flatMap(Int.init) ?? 100
    guard args.count == 1 else { fail(usage) }
    exit(SessionSim.run(path: args[0], chunkMs: chunk))

case "transcribe":
    args.removeFirst()
    let usePrompt = !takeFlag("--no-prompt")
    guard args.count == 1 else { fail(usage) }
    exit(TranscribeFile.run(path: args[0], usePrompt: usePrompt))

case "config":
    args.removeFirst()
    exit(ConfigCLI.run(args))

case "icon-check":
    let n = MenuBarIcon.image().map(MenuBarIcon.opaquePixels) ?? 0
    print("menu bar icon: \(n) opaque pixels of 1296 at 2x\(n == 0 ? " (BLANK: the menu bar would show zsq text)" : "")")
    exit(n > 0 ? 0 : 1)
case "parse":
    args.removeFirst()
    let cfg: Config
    switch ConfigStore().load() {
    case let .success(c): cfg = c
    case let .failure(e): fail("config.json is invalid (run `zipsqueal config check`):\n\(e)")
    }
    let cmd = CommandGrammar(config: cfg).parse(args.joined(separator: " "),
                                                 appNames: Actions.runningApps().compactMap(\.localizedName),
                                                 frontApp: NSWorkspace.shared.frontmostApplication?.localizedName)
    print("\(cmd.logName)\(cmd.target.map { ": \($0)" } ?? "")")
    exit(0)

default:
    let usePrompt = !takeFlag("--no-prompt")
    let spec = takeValue("--hotkey")
    let dspec = takeValue("--dictation-hotkey")
    guard args.isEmpty else { fail("unknown arguments: \(args)\n\n\(usage)") }
    var hotkey: HotkeySpec?, dictationHotkey: HotkeySpec?
    if let spec { do { hotkey = try HotkeySpec.parse(spec) } catch { fail("bad hotkey \"\(spec)\": \(error)") } }
    if let dspec { do { dictationHotkey = try HotkeySpec.parse(dspec) } catch { fail("bad dictation hotkey \"\(dspec)\": \(error)") } }

    let store = ConfigStore()
    var startupConfigError: String?
    do {
        if try store.ensureFile() { FileHandle.standardError.write(Data("wrote the default config to \(store.url.path)\n".utf8)) }
    } catch {
        startupConfigError = "couldn't write \(store.url.path): \(error)"
    }
    var config = Config.defaults
    switch store.load() {
    case let .success(c): config = c
    case let .failure(e):
        // Start with the defaults rather than not at all; the readout says why.
        startupConfigError = "config.json: \(e.issues.first?.description ?? "invalid") (using the defaults; run `zipsqueal config check`)"
        FileHandle.standardError.write(Data("config.json is invalid, using the defaults:\n\(e)\n".utf8))
    }
    let cmdKey = hotkey ?? config.commandHotkey, dictKey = dictationHotkey ?? config.dictationHotkey
    guard (cmdKey.keyCode, cmdKey.modifiers) != (dictKey.keyCode, dictKey.modifiers) else {
        fail("command and dictation hotkeys are both \(cmdKey)")
    }

    let app = NSApplication.shared
    app.setActivationPolicy(.accessory) // menu bar only, no Dock icon, never steals focus
    let controller = AppController(config: config, store: store, hotkeyOverride: hotkey,
                                   dictationOverride: dictationHotkey, usePrompt: usePrompt)
    controller.startupConfigError = startupConfigError
    app.delegate = controller
    app.run()
}

enum TranscribeFile {
    static func run(path: String, usePrompt: Bool) -> Int32 {
        do {
            let samples = try load(path)
            let t0 = DispatchTime.now()
            let tr = try Transcriber()
            let loadMs = ms(since: t0)
            let prompt = usePrompt ? vocabularyPrompt(appNames: AXDump.testApps.map(\.name)) : nil
            // First call warms up Metal; time the second.
            _ = tr.transcribe(samples, prompt: prompt)
            let t1 = DispatchTime.now()
            let text = tr.transcribe(samples, prompt: prompt)
            let runMs = ms(since: t1)
            let cmd = CommandParser.parse(text, appNames: AXDump.testApps.map(\.name))
            let detector = try? VoiceDetector()
            let voice = detector?.score(samples)
            let threshold = (try? ConfigStore().load().get())?.voiceThreshold ?? Config.defaultVoiceThreshold
            print("""
            model: \(tr.modelPath)
            audio: \(round1(Double(samples.count) / Recorder.sampleRate * 1000)) ms, peak RMS \(AudioGate.peakRMS(samples, sampleRate: Recorder.sampleRate)), voice: \(voice.map { String(format: "%.3f", $0.maxProb) } ?? "detector off"), gate: \(AudioGate.check(samples, sampleRate: Recorder.sampleRate, voice: voice, threshold: threshold))
            load: \(Int(loadMs)) ms, transcribe (warm): \(Int(runMs)) ms
            transcript: \(text)
            parsed: \(cmd.logName)\(cmd.target.map { ": \($0)" } ?? "")
            """)
            return 0
        } catch {
            FileHandle.standardError.write(Data("transcribe: \(error)\n".utf8))
            return 1
        }
    }

    /// Any file AVAudioFile reads, resampled to 16 kHz mono Float32.
    static func load(_ path: String) throws -> [Float] {
        let file = try AVAudioFile(forReading: URL(fileURLWithPath: path))
        let out = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Recorder.sampleRate, channels: 1, interleaved: false)!
        guard let conv = AVAudioConverter(from: file.processingFormat, to: out),
              let inBuf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))
        else { throw NSError(domain: "zipsqueal", code: 1, userInfo: [NSLocalizedDescriptionKey: "unsupported audio format"]) }
        try file.read(into: inBuf)
        let cap = AVAudioFrameCount(Double(inBuf.frameLength) * out.sampleRate / file.processingFormat.sampleRate) + 1024
        let outBuf = AVAudioPCMBuffer(pcmFormat: out, frameCapacity: cap)!
        var fed = false
        var err: NSError?
        conv.convert(to: outBuf, error: &err) { _, status in
            if fed { status.pointee = .endOfStream; return nil }
            fed = true
            status.pointee = .haveData
            return inBuf
        }
        if let err { throw err }
        return Array(UnsafeBufferPointer(start: outBuf.floatChannelData![0], count: Int(outBuf.frameLength)))
    }
}

enum ConfigCLI {
    static func run(_ args: [String]) -> Int32 {
        let store = ConfigStore()
        switch args.first {
        case "path":
            print(store.url.path)
            return 0
        case "init":
            do {
                if try store.ensureFile() { print("wrote \(store.url.path)") } else { print("exists, left as is: \(store.url.path)") }
                return 0
            } catch {
                FileHandle.standardError.write(Data("config init: \(error)\n".utf8))
                return 1
            }
        case "check":
            let url = args.count > 1 ? URL(fileURLWithPath: args[1]) : store.url
            guard let data = try? Data(contentsOf: url) else {
                FileHandle.standardError.write(Data("can't read \(url.path)\n".utf8))
                return 1
            }
            switch ConfigLoader.load(String(decoding: data, as: UTF8.self)) {
            case let .success(c):
                print("ok: \(url.path) (\(c.apps.count) apps, \(c.commands.count) commands, hotkeys \(c.commandHotkey) / \(c.dictationHotkey))")
                return 0
            case let .failure(e):
                for i in e.issues { print("\(url.lastPathComponent):\(i)") }
                return 1
            }
        default:
            FileHandle.standardError.write(Data("usage: zipsqueal config path | init | check [file]\n".utf8))
            return 64
        }
    }
}
