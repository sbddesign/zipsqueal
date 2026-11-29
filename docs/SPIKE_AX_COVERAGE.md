# Spike report: AX coverage on the owner's apps

Issue: [#1](https://github.com/sbddesign/zipsqueal/issues/1). Test script: [OWNER_CHECKLIST.md](OWNER_CHECKLIST.md).

> **Status: owner run 1 (2026-11-29) is partial.** Only `switch to` and the axdump were exercised. `window`, `click`, `next/previous field` and the safety checks S1, S1b and S2 were **not run**, and their cells say so. Every number below comes from the owner's action log (`~/Library/Logs/zipsqueal/actions.jsonl`, 29 utterances between 20:44 and 20:57 UTC) or the owner's axdump, unless the section is marked bench. Window titles and on-screen labels are redacted: only counts and roles are kept.
>
> Run 1 used the spike's first command model: speech that wasn't a command was typed as dictation. [#3](https://github.com/sbddesign/zipsqueal/issues/3) replaced that with commands first, because of what this run showed.

## Setup

| | |
|---|---|
| Date | 2026-11-29, 20:40–20:57 UTC |
| macOS | 26.6.2 (25G83) |
| Mac | MacBookPro18,1 |
| Model | ggml-base.en (whisper.cpp b5907, Metal) |
| Hotkey | Option+Space (whether Handy was quit was not recorded) |
| Commit | not recorded; `main` was 9a1b9e0 (PR #2) at the time |

## Coverage

✓ works, ✗ fails, ~ works with caveats (see Notes), — not run.

| App | Engine | switch to (as target) | window | click | next/prev field | typing reached the field | Electron/Chromium flag changed the tree? | Notes |
|---|---|---|---|---|---|---|---|---|
| Brave | Chromium | ✓ 1/1 | — | — | — | — | no: 777 → 777. Baseline unavailable (flag already on); setting it returned attributeUnsupported / notImplemented | 130 labeled pressables, 2 text inputs. A rich tree. |
| Buzz | WKWebView | ✓ 1/1 | — | — | — | — | no: 267 → 267. Baseline unavailable; same errors as Brave | 140 labeled pressables (131 after merging wrappers), 1 text input. |
| Signal | Electron | ✓ 1/1 | — | — | — | — | barely: 12 → 13, although AXManualAccessibility returned success on a fresh launch | Near-empty tree at dump time: 1 labeled button, no text inputs. See [#4](https://github.com/sbddesign/zipsqueal/issues/4). |
| Hermes | Electron | ✓ 2/2 | — | — | — | ~ 3/3, but all unintended: bare app names and a garbled phrase were dictated into its focused input | baseline unavailable (flag already on): 816 → 817 | 198 labeled pressables, 2 text inputs. The owner could not get out of its focused input by voice. |
| Obsidian | Electron | ✓ 1/1 | — | — | — | — | barely in axdump: 12 → 13, after a success return. **But** the live snapshot at 20:55:45, after the menu app had flagged it, walked 607 elements | Points to the tree filling in some time after the flag is set. See [#4](https://github.com/sbddesign/zipsqueal/issues/4). |
| cmux (Seamux) | native | ✓ 1/1 | — | — | — | ~ 4/4, all unintended: "Open Terminal.", "Signal." etc. were typed at a terminal prompt | no: 71 → 71. Flag unsupported (native app) | 8 labeled pressables. The terminal is one AXTextArea, so number hints or OCR are the only way to target things inside it. |
| Terminal | native | — | — | — | — | — | — (not running at dump time) | |

Also seen, with Finder in front (not a test app):
- `switch to` from Finder worked 3/3.
- Two dictations were refused as `unsupported` because Finder exposed no focused element at key press. Three later ones were typed.

### Command-model findings (drove #3)

- `go to <app>` worked **7/7**, every time with match score 1, and every time via `NSRunningApplication.activate`. The `AXFrontmost` fallback was never needed. (The run-1 summary in Buzz said 9/9. The log has 7 switch-to records.)
- Bare app names ("Signal.", "Obsidian.", "Hermes.") and "Open Terminal." were not commands in that model. They were **typed**: 4 times into cmux, 3 times into Finder and 2 times into Hermes.
- Whisper invented text from short or silent audio: "Subs by www.zeoranger.co.uk", "and the other side." (5 times), "Go to www.beadaholique.com to purchase beading supplies", "...". None of them ran. The under-300 ms audio gate caught every one except "..." (audio 0–289 ms), and "..." (493 ms) was dropped because it has no words. #3 adds a text filter for these strings as a second defence.
- Four utterances recorded **0 ms of audio** (no mic buffer arrived; `pressToFirstAudioMs` is null). That suggests very quick taps or a mic start failure. Not investigated yet.

## Measured latency (owner run 1, live)

From the action log, n = 29 utterances:

| Stage | Range | Median |
|---|---|---|
| key press → first mic buffer | 180–310 ms | ~200 ms |
| key release → transcript | | 132 ms (p90 196 ms) |
| key release → action finished | 106–282 ms | ~150 ms |
| AX snapshot (runs while the key is held) | 13–566 ms | grows with tree size: 817 elements ≈ 210 ms |

Successful `switch to`, release → action: 127–263 ms.

The ~200 ms mic start means the first word can be clipped if you start speaking the instant you press. That didn't visibly hurt run 1: every "Go to …" was transcribed whole.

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

## AX dump (owner run 1)

Summary of the owner's `zipsqueal axdump` (macOS 26.6.2, 2026-11-29 20:40 UTC). Window titles and label lists are left out, because they contain private session, channel and document names. The raw dump stays with the PM.

| App | Elements before → after flag | Labeled pressable | Click targets | Unlabeled pressable | Text inputs | AXWebArea | Baseline |
|---|---|---|---|---|---|---|---|
| Brave | 777 → 777 | 130 | 130 | 14 | 2 | yes | unavailable |
| Buzz | 267 → 267 | 140 | 131 | 23 | 1 | yes | unavailable |
| Signal | 12 → 13 | 1 | 1 | 2 | 0 | no | fresh launch |
| Hermes | 816 → 817 | 198 | 198 | 80 | 2 | yes | unavailable |
| Obsidian | 12 → 13 | 1 | 1 | 2 | 0 | no | fresh launch |
| cmux | 71 → 71 | 8 | 8 | 6 | 1 | no | unavailable |
| Terminal | not running | | | | | | |

Top roles:
- Brave: AXStaticText 263, AXGroup 217, AXCell 90, AXLink 37, AXButton 34.
- Buzz: AXPopUpButton 87, AXGroup 72, AXStaticText 52, AXButton 33.
- Hermes: AXGroup 310, AXStaticText 227, AXButton 119, AXCell 52.
- cmux: AXStaticText 22, AXButton 14, AXUnknown 7.
- Signal and Obsidian (fresh): AXGroup 9, AXButton 3, AXWindow 1.

Flag results:
- `AXManualAccessibility` returned `success` on the Electron apps (Signal, Hermes, Obsidian) and `attributeUnsupported` elsewhere.
- `AXEnhancedUserInterface` returned `notImplemented` on every app. Yet it *read* `true` on Brave, Buzz and cmux, presumably from the menu app's earlier set.

## Recommendation (provisional, from run 1)

1. **Commands first** (#3, done in this PR). Run 1's biggest problem was typing, not targeting.
2. **Fix the Electron tree fill-in** (#4) before judging Signal and Obsidian. With 12 elements, any coverage verdict is premature. With the flag in effect, Obsidian showed 607 elements in the live log.
3. **Number hints first among the fallbacks** (#5). Brave, Buzz and Hermes have 130–200 labeled pressables, but they also have 14–80 unlabeled ones and many long or duplicate labels (session names, channel rows). Hints cover all of those without OCR.
4. **Terminals (cmux, Terminal) need more than AX.** Their content is one text area. `type …` and the dictation key cover input. Anything clickable inside needs OCR or a grid. That is low priority for a keyboard-driven app.

`click`, field navigation and S1, S1b and S2 still need a live run before these are final.

