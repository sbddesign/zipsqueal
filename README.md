# zipsqueal

Open-source, local-only voice control for macOS.

This branch is the **spike** for [issue #1](https://github.com/sbddesign/zipsqueal/issues/1). It answers one question: how much of daily Mac use can the macOS Accessibility (AX) tree drive, and how much will need fallbacks (number hints, a mouse grid, on-screen text recognition)? It is not the product.

## What it does

A menu bar app (`zsq` in the menu bar, no Dock icon) with two push-to-talk keys. whisper.cpp transcribes the audio on this Mac.

- **Hold Option+Space, say a command, let go.** zipsqueal acts on the app that was in front when you pressed the key. Speech that isn't a command does nothing: it is never typed. The readout says `no-match`.
- **Hold Ctrl+Option+D to dictate.** What you say is typed into the field that had focus when you pressed the key.

Commands (Option+Space):

| Say | Does |
|---|---|
| `<app>` on its own, e.g. "Signal" | brings that running app to the front |
| `switch to <app>` (or `go to`, `open`, `focus`) | the same |
| `window <title>` | raises one of the front app's windows |
| `click <label>` (or `press`) | presses the best-matching button, link, tab or menu item in the front window |
| `next field` / `previous field` | moves focus to the next / previous text input |
| `escape` (or `cancel`) | sends the Esc key to the front app |
| `unfocus` (or `defocus`) | takes focus out of the current text field, if the app allows it through AX; otherwise logs `unsupported`, so try `escape` |
| `show numbers` (or `numbers`) | draws a numbered badge on every button, link and text field in the front window |
| `pick <N>` ("pick 12", "pick twelve") | presses that numbered element, or focuses it if it's a text field, then hides the numbers |
| `hide numbers` | hides them; so do the Esc key and saying "escape" while they're shown |
| `type <text>` | types the text |
| anything else | nothing; the readout says `no-match` and suggests the command that would have worked |

A lone app name needs a close match (score 0.8) to a running app and must not be ambiguous. Saying "cancel" sends Esc, so to press a button named Cancel, say "click cancel".

Names are matched loosely against what is on screen right now: running app names, the front app's window titles, and the labels in the front window's AX tree. A floating readout in the top right corner shows the transcript, the action and how long it took. It never takes focus. Every utterance is logged to `~/Library/Logs/zipsqueal/actions.jsonl`, with timings.

## Local only

- The app contains no network code. `NoNetworkTests` scans the Swift sources, and `scripts/check-no-network.sh` checks the linked app and whisper framework for networking symbols.
- Only two steps use the network: building (SwiftPM downloads the pinned whisper.cpp release, checked by sha256 in `Package.swift`) and `scripts/fetch-model.sh` (downloads the model once from a pinned Hugging Face revision, checked by sha256).
- The mic runs only while one of the two keys is held.

## Build

Needs macOS 14+, and Xcode 16+ or its command line tools (built with Swift 6.2 / Xcode 26.2).

```sh
scripts/fetch-model.sh      # 148 MB ggml-base.en model -> ~/Library/Application Support/zipsqueal/models/
swift test                  # unit tests: grammar, matcher, hotkey parsing, no-network scan
scripts/bundle.sh           # builds build/Zipsqueal.app (release, ad-hoc signed)
scripts/check-no-network.sh
open build/Zipsqueal.app
```

On first launch macOS asks for **Accessibility** and **Microphone**. Grant both, then quit and reopen Zipsqueal (Accessibility only takes effect on relaunch). The bundle is ad-hoc signed, so **each rebuild needs Accessibility granted again**: remove Zipsqueal from the list under System Settings › Privacy & Security › Accessibility, then add it back.

**Hotkey conflict:** Handy also uses Option+Space by default. Quit Handy or change its key before you start zipsqueal. Otherwise both apps react to the key. The dictation key, Ctrl+Option+D, avoids Handy's keys (Option+Space, Option+Shift+Space) and macOS's input-source keys (Ctrl+Space, Ctrl+Option+Space). To change either key:

```sh
build/Zipsqueal.app/Contents/MacOS/zipsqueal --hotkey cmd+shift+f5 --dictation-hotkey cmd+shift+f6
# or permanently:
defaults write zipsqueal hotkey cmd+shift+f5
defaults write zipsqueal dictationHotkey cmd+shift+f6
```

## Other commands

```sh
Z=build/Zipsqueal.app/Contents/MacOS/zipsqueal
$Z axdump                 # Markdown dump of each test app's AX tree, before/after the Electron flag
$Z axdump --app Signal    # one app, by name or bundle ID
$Z transcribe clip.wav    # transcribe a file and time it (no mic, no AX)
$Z parse "click send"     # how a transcript parses
scripts/summarize-log.py  # per-app, per-command success and latency from the action log
```

For a real before/after, run `axdump` while the menu app is **not** running and after reopening the target apps. The menu app turns the Chromium/Electron flag on, and it stays on until each app quits. `axdump` needs Accessibility for whatever runs it. Run it from Terminal and grant Terminal, or run the binary inside the bundle.

## Layout

- `Sources/ZipsquealCore`: pure logic with unit tests (command grammar, fuzzy matcher, hotkey parsing, log record).
- `Sources/zipsqueal`: the app (Carbon hotkey, AVAudioEngine capture, whisper.cpp, AX actions, readout panel, `axdump`).
- `docs/OWNER_CHECKLIST.md`: the live test script.
- `docs/SPIKE_AX_COVERAGE.md`: the coverage report. Only real runs fill it in (owner run 1 is in).

## Known spike limits

- Commands act on the front window only. Menus, sheets and popovers that open in a separate AX window are not walked.
- The tree walk stops at 4,000 elements.
- `click`, `window` and `switch to` do nothing when two targets tie or come within the matcher's margin (for example two "Remove" buttons). They log `ambiguous` instead. Number hints are the planned answer.
- Typing and dictation are cancelled if keyboard focus moved between key press and posting the text. They are also skipped, and logged as `unsupported`, in apps that expose no focused element, because the destination can't be verified there.
- While one command is being transcribed and run, a new press is refused (the readout says "Busy"). That way the focus captured at the press is always current.
- `switch to` only reaches apps that are already running.
- Electron apps (Signal, Obsidian, Hermes) build their accessibility tree a while after the flag is set. zipsqueal sets the flag on each launch and activation, and if a key press finds only the bare window shell (under 40 elements), it sets the flag again and waits up to 1.5 s for the tree while you talk. The log records that wait as `refillMs`.
- Number hints come from the AX tree, so elements AX doesn't expose get no number (a mouse grid or OCR is the fallback for those). While numbers are shown, the Esc key closes them and doesn't reach the app. They also close when another app comes to the front. A number that doesn't exist leaves them up so you can try again. Before pressing, `pick` checks that the same app and the same window are still in front and the element hasn't moved (say, after a scroll), and that the numbers weren't dismissed while it was transcribing. If any check fails, it presses nothing and hides the numbers.
- zipsqueal sets the Chromium/Electron accessibility flags (`AXManualAccessibility`, `AXEnhancedUserInterface`) on each Chromium-family app the first time it comes to the front. `AXEnhancedUserInterface` is known to turn off window animations in that app until it restarts.
