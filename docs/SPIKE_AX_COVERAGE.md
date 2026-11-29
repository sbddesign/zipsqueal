# Spike report: AX coverage on the owner's apps

Issue: [#1](https://github.com/sbddesign/zipsqueal/issues/1). Test script: [OWNER_CHECKLIST.md](OWNER_CHECKLIST.md).

> **Status: not yet run.** Every row below is empty on purpose. Only a live run on the owner's Mac fills them in. Nothing here is estimated or simulated, except the section that says so.

## Setup

| | |
|---|---|
| Date | |
| macOS | |
| Mac | |
| Model | ggml-base.en (whisper.cpp b5907, Metal) |
| Hotkey | Option+Space (Handy quit / moved: yes / no) |
| Commit | |

## Coverage

✓ works, ✗ fails, ~ works with caveats (say which in Notes).

| App | Engine | switch to | window | click (main buttons) | next/prev field | type / dictation | Electron/Chromium flag changed the tree? | Notes, what needs a fallback |
|---|---|---|---|---|---|---|---|---|
| Brave | Chromium | | | | | | | |
| Buzz | WKWebView (Tauri?) | | | | | | | |
| Signal | Electron | | | | | | | |
| Hermes | Electron | | | | | | | |
| Obsidian | Electron | | | | | | | |
| cmux (Seamux) | native | | | | | | | |
| Terminal | native | | | | | | | |

## Measured latency

From `scripts/summarize-log.py` on the live session: key release to action finished.

```
(paste summary here)
```

### Bench numbers only (not live)

Measured by the agent on 2026-11-29: `zipsqueal transcribe` on clips from `say` (synthesized voice, not a microphone). Same Mac, release build, Metal. These show transcription cost only, not the end-to-end live number above.

| Clip | Audio | Transcript | Warm transcribe |
|---|---|---|---|
| "Switch to Obsidian" | 1.2 s | Switch to Obsidian. | 76 ms |
| "Click send" | 0.7 s | click, send. | 64 ms |
| "Next field" | 0.8 s | next field. | 67 ms |
| "Type, hello there, see you at five." | 2.0 s | type. Hello there, see you at 5. | 87 ms |
| "Switch to see mux" | 1.2 s | Switch to sea mux. | 70 ms |
| "Window daily notes" | 1.3 s | window daily notes. | 71 ms |

Model load is ~140 ms per process. The first run after a build took 5–6.5 s, which is Metal compiling its shaders. The app loads the model once, at launch.

## AX dump

Output of `zipsqueal axdump` on the owner's Mac. The agents could not produce it: their process has no Accessibility permission (`AXIsProcessTrusted() == false`).

(paste /tmp/axdump.md here, after redacting private text)

## Recommendation

To write after the live run: which fallbacks (number hints, mouse grid, on-screen text recognition) are needed first, and for which apps.
