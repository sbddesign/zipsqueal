# zipsqueal

Open-source, local-only voice control for macOS.

This branch is the **spike** for [issue #1](https://github.com/sbddesign/zipsqueal/issues/1). It answers one question: how much of daily Mac use can the macOS Accessibility (AX) tree drive, and how much will need fallbacks (number hints, a mouse grid, on-screen text recognition)? It is not the product.

## What it does

A menu bar app (a speech bubble with a Z in the menu bar, no Dock icon; `zsq` when run unbundled) with two push-to-talk keys. whisper.cpp transcribes the audio on this Mac.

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
| `unfocus` (or `defocus`) | takes focus out of the current text field. It tries, in order, clearing the field's focus, focusing the window, focusing the page (web and Electron apps), and Shift-Tab (web fields only), and checks after each one. The log's `method` shows what worked in each app. If nothing does, it says `unsupported`. If focus is already off text (a button, the page), it does nothing and says `already unfocused`. You never need it just to switch apps: say the app name |
| `select <label>` | puts focus on that element (and selects it in lists and tables) without pressing it |
| `next` / `previous` (or `tab` / `shift tab`), optionally with a count: `next 3` | moves focus like the keyboard would: the arrow keys inside lists, menus and tab bars, Tab / Shift-Tab elsewhere. On a web page, if the arrows move nothing (pages often label a toolbar as a list), the same step uses Tab instead, and so does the rest of that run. In apps built on WebKit, like Buzz, it's Option-Tab, because there plain Tab skips buttons and links. Safari keeps plain Tab: its "Press Tab to highlight each item" setting flips which of the two visits everything, and zipsqueal can't read it. It stops early if focus stops moving or you switch apps, and says "moved 2 of 3". In multi-line text and terminals it refuses (Tab would type a tab): say `unfocus` or `next field` first |
| `activate` (or `press that`) | presses whatever has focus. `select …` then `activate` is a two-step `click` |
| `show numbers` (or `numbers`) | draws a numbered badge on every button, link and text field in the front window |
| `pick <N>` ("pick 12", "pick twelve") | presses that numbered element, or focuses it if it's a text field, then hides the numbers. `pick <label>` with no number in it ("pick Infinite Video") is the same as `click <label>` |
| `show history` (or `history`) | opens **History…**: your recent transcripts, newest first, each with Copy, plus Copy all and Clear. Also in the menu |
| `zipsqueal settings` (or `open zipsqueal settings`) | opens zipsqueal's **Settings…**, the same as the menu. Plain "settings" still switches to System Settings. Useful when a full menu bar has pushed the Z behind the camera notch: zipsqueal says so once, until you dismiss it, and the fix is to make room on the right of the menu bar |
| `copy last` (or `copy that`) | puts your most recent transcript on the clipboard, e.g. dictation that missed its text box |
| `about zipsqueal` | opens About Zipsqueal (version, licence). So does opening the app again while it runs, if the menu bar icon is hidden |
| `hide numbers` | hides them; so do the Esc key and saying "escape" while they're shown |
| `type <text>` | types the text |
| anything else | nothing; the readout says `no-match` and suggests the command that would have worked |

A lone app name needs a close match (score 0.8) to a running app and must not be ambiguous. Saying "cancel" sends Esc, so to press a button named Cancel, say "click cancel".

Names are matched loosely against what is on screen right now: running app names, the front app's window titles, and the labels in the front window's AX tree. A floating readout in the top right corner shows the transcript, the action and how long it took. It never takes focus. Every utterance is logged to `~/Library/Logs/zipsqueal/actions.jsonl`, with timings.

## Hands-free

Set either key's mode to **Hands-free** in **Settings…** (or `"mode": "session"` in the config file). One press then opens a listening session: the mic stays on and you just talk, pausing between things.

- **Each stretch between pauses is one phrase.** If the *whole* phrase is a command, it runs: "select issues ⏸ next ⏸ next ⏸ activate". Anything else is typed into the focused field, so "next week we ship the build" types normally. A pause is about two-thirds of a second; shorter hesitations stay inside the phrase.
- **A lone command right after typed text waits a moment.** If you keep talking, it's treated as part of the sentence and typed; if you stop, it runs.
- **To type a lone command word**, say "type the word next".
- **The session stays on until you end it:** press the key again or Esc, or say "stop listening". The mic stops at once, and anything still being worked on is dropped. If you'd rather it end by itself, Settings has two optional limits, both off (0) by default: **Silence** ends it after that many seconds without speech (`idleSeconds`, 5–3600), and **Stop after** ends it after that long in total (`maxSeconds`, 60–86400).
- **You can always see it's listening:** the readout keeps a small "◉ Hands-free: listening" line on screen for the whole session, also under every result (the menu bar Z can be hidden behind the notch). The bare Esc key belongs to zipsqueal while it's open.
- **Each phrase goes where focus was when you said it.** If zipsqueal couldn't read that, it does nothing rather than guess.
- It needs the voice detector (`scripts/fetch-model.sh silero`): only phrases it hears as speech reach whisper, so typing and room noise are never typed.
- `zipsqueal session-sim recording.wav` runs a recording through the same steps and prints what each phrase would do, without doing it.

## Voice detector

Before a recording's text is used, it has to sound like speech. First a volume check drops taps that are too short or silent. Then the Silero voice activity detector, built into whisper.cpp and run on this Mac, scores it from 0 to 1. Below `voiceThreshold` (default 0.5) nothing happens and the readout says **No speech heard** with the score and threshold (`voice 0.12 · threshold 0.5`). Typing, a breath, a fan or hum are loud enough to pass the volume check, and whisper turns them into "you" or "and the next field." The detector stops them. The score is logged as `voiceScore` with each utterance. If it drops something you said, the readout shows the score: lower `voiceThreshold` in the config file, or set it to 0 to turn the detector off. `scripts/setup.sh` fetches its model (or run `scripts/fetch-model.sh silero`); without it, only the volume check runs (the log says so at launch).

**Calibrating to your voice and room:** run `build/Zipsqueal.app/Contents/MacOS/zipsqueal vad-calibrate` in Terminal (macOS asks Terminal for the microphone once). It walks you through 10 minutes in five 2-minute parts: commands, typing, dictation, silence, your usual background. Each part opens with a banner saying what to do, a 3-2-1 countdown and a beep; a single status line then shows the time left (and, for commands, a phrase to say). `--verbose`, or piping the output (`| tee`), prints every second's scores instead. It scores every second, then prints a summary saying whether your speech clears the threshold and whether anything else would. It keeps only the scores (`~/Library/Logs/zipsqueal/vad-calibration-*.jsonl`), never the audio. `--minutes 2` makes a shorter run.

## History

What you dictate and say as commands is kept for **History…**, so text that didn't land in a field can be copied again. It stays on this Mac in `~/Library/Application Support/zipsqueal/history.json`, readable only by you. Noise whisper made up (skipped audio) is not kept. The action log (`~/Library/Logs/zipsqueal/actions.jsonl`, for debugging and latency numbers) records every utterance too:

- With history on, it includes the transcript text.
- With `"historyLimit": 0`, new lines say `"transcript": "(redacted: history off)"` with only its length. The spoken words, what they matched and the detail of no-match hints are left out. Command, app, result and timings stay, so `scripts/summarize-log.py` still works.
- Lines already in the log are **not** rewritten when you turn history off, and **Clear** in the History window doesn't touch the log. To remove old transcripts, delete `~/Library/Logs/zipsqueal/actions.jsonl` (zipsqueal starts a new one). It keeps the last 200 by default; set `historyLimit` in the config file (0 turns history off and deletes the file). **Clear** in the window deletes it too.

## Local only

- The app contains no network code. `NoNetworkTests` scans the Swift sources, and `scripts/check-no-network.sh` checks the linked app and whisper framework for networking symbols.
- Only two steps use the network: building (SwiftPM downloads the pinned whisper.cpp release, checked by sha256 in `Package.swift`) and `scripts/fetch-model.sh` (downloads each model once from a pinned Hugging Face revision, checked by sha256).
- The mic runs only while one of the two keys is held.

## Build

Needs macOS 14+, and Xcode 16+ or its command line tools (built with Swift 6.2 / Xcode 26.2).

```sh
scripts/setup.sh            # everything below that isn't done yet, then builds build/Zipsqueal.app
open build/Zipsqueal.app
```

To update later, pull and run it again: `scripts/setup.sh --restart` quits the running Zipsqueal and opens the new build, and `--install` also copies it to /Applications. Each step skips what's already done, so a rerun only rebuilds. It runs, in order:

```sh
scripts/signing-identity.sh # once: a local signing identity so permission grants survive rebuilds
scripts/fetch-model.sh      # 148 MB ggml-base.en model -> ~/Library/Application Support/zipsqueal/models/
scripts/fetch-model.sh silero  # 885 KB voice detector; without it the volume check alone gates recordings
scripts/bundle.sh           # builds build/Zipsqueal.app (release, signed with the local identity)
```

For development, also:

```sh
swift test                  # unit tests: grammar, matcher, hotkey parsing, no-network scan
scripts/check-no-network.sh
```

On first launch macOS asks for **Accessibility** and **Microphone**. Grant both.

**Why `signing-identity.sh`:** macOS ties those grants to the app's code signature. Without the script, `bundle.sh` signs ad hoc. An ad-hoc signature changes on every build, so each rebuild silently loses the grants (owner run 2 ran with every accessibility call refused for this reason). The script makes a self-signed code-signing certificate in its own keychain under `~/Library/Application Support/zipsqueal/signing`, and `bundle.sh` signs with it. The grant then survives rebuilds. It doesn't touch your login keychain, and `scripts/signing-identity.sh --remove` undoes it. If you set it up after granting with an ad-hoc build, remove Zipsqueal from System Settings › Privacy & Security › Accessibility and add it again once.

**If Accessibility is missing,** the menu bar icon shows ⚠ next to it, and the menu has **Grant Accessibility…**, which opens the right Settings pane. Commands that need it say `needs Accessibility (not granted)` instead of failing in confusing ways. `switch to` still works without it. The grant is re-checked every 2 seconds, so you don't need to relaunch.

**Hotkey conflict:** Handy also uses Option+Space by default. Quit Handy or change its key before you start zipsqueal. Otherwise both apps react to the key. The dictation key, Ctrl+Option+D, avoids Handy's keys (Option+Space, Option+Shift+Space) and macOS's input-source keys (Ctrl+Space, Ctrl+Option+Space). To change either key:

use **Settings…** in the menu (you can also choose hold to talk or press to start / press again to stop for each key), set `"hotkeys"` in the config file, or override them for one run:

```sh
build/Zipsqueal.app/Contents/MacOS/zipsqueal --hotkey cmd+shift+f5 --dictation-hotkey cmd+shift+f6
```

(The old `defaults write zipsqueal hotkey …` setting is no longer read. Use the config file.)

## Config file

`~/Library/Application Support/zipsqueal/config.json` holds your keys, how you phrase commands ("go to", "open", "take me to"…), spoken names for your apps ("seamux" → cmux), your own commands (say "new tab" → cmd+t in Brave), and extra vocabulary. It's written with the defaults on first launch, and edits apply right away. `zipsqueal config check` validates it and reports a line:column for each problem, so your AI agent can maintain it safely. See [docs/CONFIG.md](docs/CONFIG.md), which includes a section for your agent.

## Other commands

```sh
Z=build/Zipsqueal.app/Contents/MacOS/zipsqueal
$Z axdump                 # Markdown dump of each test app's AX tree, before/after the Electron flag
$Z axdump --app Signal    # one app, by name or bundle ID
$Z focusprobe --app Buzz --label general   # why next/previous does what it does there; read-only
$Z focusprobe --app Buzz --run "select general; next; previous"  # runs them for real (brings Buzz forward)
$Z transcribe clip.wav    # transcribe a file and time it (no mic, no AX)
$Z parse "click send"     # how a transcript parses (with your config)
$Z config check           # validate the config file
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
