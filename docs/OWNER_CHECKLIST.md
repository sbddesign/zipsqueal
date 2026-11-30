# Owner checklist: zipsqueal spike live test

About 30–40 minutes at the Mac. You need to grant permissions and do the speaking, so nobody else can run this. Write down what you see. Don't tidy it up: a failure is as useful as a success.

## 0. Before you start

- [ ] **Quit Handy**, or move its Transcribe key off Option+Space (Handy › Settings). Both apps react to the same key otherwise.
- [ ] Open all seven test apps, each on a typical screen: Brave (a normal web page), Buzz (a channel), Signal (a chat), Hermes, Obsidian (a note), cmux, Terminal.

## 1. Build (5 min)

Don't open Zipsqueal yet. The menu app turns on the Electron/Chromium accessibility flag in every such app it sees, and step 2 needs the apps without it.

```sh
cd zipsqueal
scripts/signing-identity.sh   # once; later rebuilds keep the permission grants
scripts/fetch-model.sh
scripts/fetch-model.sh silero  # voice detector (#33)
swift test
scripts/bundle.sh
scripts/check-no-network.sh
```

- [ ] `swift test` passes and `check-no-network.sh` prints "no network symbols" twice.

## 2. AX dump, before the menu app runs (5 min)

The agents could not run this: they have no Accessibility permission.

- [ ] Make sure Zipsqueal is not running (no Z bubble in the menu bar).
- [ ] **Open Terminal** too (it was missing from run 1), on a normal shell prompt.
- [ ] **Quit and reopen** Brave, Buzz, Signal, Hermes, Obsidian and cmux. The flag stays on in an app until it quits, so a fresh launch is the only clean "before". Open each on a typical screen again.
- [ ] Grant Terminal Accessibility (System Settings › Privacy & Security › Accessibility), then run:

```sh
build/Zipsqueal.app/Contents/MacOS/zipsqueal axdump > /tmp/axdump.md
```

It brings each app to the front in turn and, for Chromium/Electron apps, watches the tree fill in for up to 3 s after switching the accessibility flag on. Don't touch anything until it finishes (about 40 s). Then:

- [ ] Look at the **Element count after the flag** line for Signal and Obsidian. In run 1 both stayed at 12–13 elements. A line that grows (e.g. `0 ms 13 · 750 ms 480 …`) means the fix works. A **Still a bare window shell** note means it doesn't, and the Electron version printed next to the app name goes into the report.

- [ ] If any app section says **Baseline unavailable**, or the top says the menu app is running, quit and reopen that app and run `zipsqueal axdump --app <name>` for it again.
- [ ] **Read /tmp/axdump.md for private text** (contact names, chat titles, page titles). Redact anything you don't want in the repo.
- [ ] Paste it into the "AX dump" section of `docs/SPIKE_AX_COVERAGE.md`, or send it to the PM in Buzz.
- [ ] You can remove Terminal from the Accessibility list again afterwards.

## 2b. Launch the menu app (3 min)

```sh
open build/Zipsqueal.app
```

- [ ] If Zipsqueal is already in System Settings › Privacy & Security › Accessibility from an earlier ad-hoc build, remove it with `–` first. That old grant belongs to a signature that no longer exists.
- [ ] macOS asks for Accessibility for Zipsqueal. Grant it. Within 2 seconds the readout says "Accessibility granted. Ready.", and the ⚠ next to the menu bar icon goes away.
- [ ] **Rebuild check:** run `scripts/bundle.sh` again (it prints `signed with the local zipsqueal identity`), quit and reopen Zipsqueal. The menu bar icon has no ⚠ next to it, and the log's launch line says `ax_trusted=true`. That means the grant survived the rebuild.
- [ ] Hold Option+Space and say anything. macOS asks for Microphone. Allow it.
- [ ] Ctrl+Option+D is the dictation key. If something else on your Mac already uses it, the readout says the hotkey failed. In that case relaunch with `--dictation-hotkey <other>`.
- [ ] The readout in the top right corner says "zipsqueal ready". The menu bar menu says "Ready: hold option+space".

If the readout says the hotkey failed, or Handy also reacts when you hold Option+Space, Handy still has the key. Quit Handy and relaunch Zipsqueal.

## 3. Voice script (20–30 min)

Mark the log first, so the summary only counts this session:

```sh
date -u +%Y-%m-%dT%H:%M:%S    # note this time
```

Run every line below in each app. Bring the app to the front yourself (click it) before each block. For `click`, use the label of a button you can see. The suggestions are guesses. After each command, glance at the readout and mark ✓ (did the right thing), ✗ (wrong thing or nothing), or ~ (right thing, but slow or after a retry).

| # | Say | Expect |
|---|---|---|
| 1 | "switch to Terminal" (from inside the app) | Terminal comes to the front |
| 2 | "switch to *<this app>*" | back to the app |
| 3 | "window *<title of another window>*" (open a second window first, where the app has them) | that window raises |
| 4 | "click *<a visible button>*" | that button is pressed |
| 5 | "click *<a second button>*" | that button is pressed |
| 6 | click into a text field, then "next field" | focus moves to the next input |
| 7 | "previous field" | focus moves back |
| 8 | in a text field: "type hello from zipsqueal" | the text appears |
| 9 | in a text field, **hold Ctrl+Option+D** and say a normal sentence | the sentence is typed |
| 10 | in a text field, hold Option+Space and say a normal sentence | **nothing is typed**; the readout says `no-match` |
| 11 | in a text field, say just "Terminal" (no "go to") | Terminal comes to the front, and nothing is typed in the field |
| 12 | in a text field: "unfocus" (try it in Hermes, Brave and Buzz) | the cursor leaves the field, and the readout says which way worked (`ok (…)`). Otherwise it says `unsupported` |
| 13 | "escape" | the app reacts to Esc (closes a popup, clears a search, etc.) |

Suggested buttons. Use whatever is really on screen:

- **Brave:** "click reload", "click new tab", "click back"
- **Buzz:** a channel name in the sidebar, "click send"
- **Signal:** a chat name, "click new chat" or the compose button
- **Hermes:** any sidebar or toolbar button
- **Obsidian:** "click new note", "click search", a file name in the sidebar
- **cmux:** a tab or workspace name
- **Terminal:** expect little to press. "type ls" is the real test here.

Number hints, in Brave, Buzz and Hermes (about 5 min):

| # | Say | Expect |
|---|---|---|
| H1 | "show numbers" | yellow numbers appear on the buttons, links and fields of the front window. The app keeps focus: typing on the keyboard still goes to it |
| H2 | "pick *<a number on a button>*" | that button is pressed, and the numbers go away |
| H3 | "show numbers", then "pick *<a number on a text field>*" | the cursor goes into that field |
| H4 | "show numbers", then press the **Esc key** | the numbers go away |
| H5 | "show numbers", then click another app | the numbers go away |
| H6 | "show numbers", then "pick 999" | the readout says `no number 999`, and the numbers stay up |
| H7 | Open two Brave windows, A and B, both on a harmless page. In A: "show numbers". Click window B (same app), then "pick 1" | the readout says `cancelled: a different window is in front now`, and nothing is pressed in either window |
| H8 | "show numbers". Hold Option+Space, say "pick 1", release, and press the **Esc key** at once, before the readout shows the result | the readout says `cancelled: numbers were dismissed`, and nothing is pressed |
| H9 | "show numbers", scroll the page, then "pick *<a number>*" | the readout says `cancelled: the element moved …`, and nothing is pressed |

Mark whether the numbers sit on the right elements, and note any element you wanted that had no number.

Config file (about 5 min). The binary is `build/Zipsqueal.app/Contents/MacOS/zipsqueal`:

| # | Do | Expect |
|---|---|---|
| C1 | `zipsqueal config path`, then open that file | the default config, with example `apps` and `commands` |
| C2 | add `"take me to"` to `verbs.switch` (keep the other entries), save, run `zipsqueal config check` | `ok: …`. Within a second the readout says `config reloaded` |
| C3 | say "take me to Signal" | Signal comes to the front |
| C4 | in Brave, say "new tab" | a new tab opens (the example macro). In another app, "new tab" does nothing |
| C5 | say "close tab" once, then again within 5 s | the first time the readout says `say “close tab” again…` and nothing happens. The second time the tab closes |
| C6 | break the file (delete a `"`), save | the readout shows `config.json: <line>:<col> …` and commands keep working as before |
| C7 | fix it and save | `config reloaded` |

Settings and toggle mode (about 5 min):

| # | Do | Expect |
|---|---|---|
| T1 | menu bar › **Settings…** | a window with both keys. Holding Option+Space does nothing while it's open |
| T2 | click the dictation key field, press a new combination, set it to "Press to start, press again to stop", Save, close | `config check` passes, and config.json shows `"dictation": { "keys": …, "mode": "toggle", "maxSeconds": 60 }` with your other settings still there |
| T3 | press the dictation key once (don't hold), say a sentence, press it again | the sentence is typed. The readout said "Press … again to stop" while it listened |
| T4 | press the dictation key once, then press **Esc** | "Cancelled: recording discarded", and nothing is typed. Esc works normally in apps again afterwards |
| T5 | set "max" to 5 s, start a toggle recording and wait | after 5 s: "Stopped at the time limit", then it transcribes |
| T6 | open Settings, edit config.json in a text editor and save, then press Save in Settings | an alert says the file changed, and your editor's change is still in the file |

Focus navigation (about 5 min; no per-app setup):

| # | Do | Expect |
|---|---|---|
| F1 | in Brave on a page with a menu: "select notifications" (or any visible link/button) | the readout says `ok (focused …)` and the page shows a focus ring on it; nothing is clicked |
| F2 | "next", then "previous", then "next 3" | focus moves forward and back like Tab / Shift-Tab; the readout names each new element ("moved 3 of 3: now …") |
| F3 | "activate" | the focused element is pressed |
| F4 | in Buzz's activity list: select a conversation, then "next" / "previous" | the selection moves through the list (arrow keys). Note whether it does, and what the readout said |
| F5 | click into a multi-line message box (Buzz, Hermes) or a terminal (cmux), say "next" | refused: `focus is in a text area; say "unfocus" first, or "next field"`, and no tab character is typed |
| F6 | "next 5" in a spot where focus stops moving after a couple of steps | `moved N of 5 (focus didn't move)` |

Mark per app (Brave, Buzz, Signal, Obsidian, Hermes, cmux) whether next/previous moved focus, so the coverage report can record it.

Two safety checks. Run them once, in any app with text fields. Use something disposable, like two new TextEdit documents side by side:

| # | Do | Expect |
|---|---|---|
| S1 | Click into document A. Hold Ctrl+Option+D, say "focus test", and **while still holding**, click into document B. Then release. | The readout says `cancelled: focus moved …`. Nothing is typed in either document. |
| S1b | Hold Ctrl+Option+D, say a long sentence into document A, and release. **Right away**, before the readout shows the result, press Option+Space again. | The readout says `Busy: … Not listening`, and nothing from the second press is recorded or typed. The first sentence lands in A only. |
| S2 | Find a screen with two buttons of the same name (for example two "Remove" or "Delete" buttons in a list), and say "click remove". | The readout says `ambiguous: 2 matches …`. Nothing is pressed. |

Then fill in the numbers:

```sh
scripts/summarize-log.py --since <the time you noted>
```

- [ ] Paste the summary table into the "Measured latency" section of the report.
- [ ] Fill in one row per app in the coverage table, using your ✓/✗/~ marks and the log's `result` column.
- [ ] Note anything odd: the readout taking focus, typing landing in the wrong place, the first word cut off, the wrong app, etc.

## 3b. Look and feel (#11, 3 min)

- [ ] **P1** The menu bar shows the Z bubble icon, not `zsq`. Switch System Settings → Appearance between Light and Dark: the icon stays readable in both.
- [ ] **P2** Hold the command key: a ● appears next to the icon (✎ for dictation, … while transcribing).
- [ ] **P3** Menu → **About Zipsqueal**, saying **"about zipsqueal"**, and opening `build/Zipsqueal.app` again while it runs each open a window with the icon, "Version <commit or tag> (<build>)", the one-line description, "MIT License" and a repository link.
- [ ] **P4** The readout card shows a coloured label: LISTENING (indigo), WORKING (yellow), DONE (green), NOTHING DONE (orange), PROBLEM (red). Long messages wrap instead of being cut off.
- [ ] **P5** While the readout is up, keep typing in the app you were using: it never takes focus, and clicks pass through it.
- [ ] **P6** Finder shows the icon on `build/Zipsqueal.app`.

## 3c. History (#23, 3 min)

- [ ] **Y1** Dictate a sentence with nothing focused (so it doesn't land). Menu → **History…** shows it at the top as DICTATION with the time and app. **Copy** puts it on the clipboard; paste it somewhere.
- [ ] **Y2** Say **"copy last"**: the readout says DONE and the clipboard has your last transcript. Say **"show history"**: the window opens.
- [ ] **Y3** Close the window: focus goes back to the app you were using, and the next command acts on that app.
- [ ] **Y4** Set `"historyLimit": 0` in the config file and save: the window says history is off and `~/Library/Application Support/zipsqueal/history.json` is gone. Set it back.
- [ ] **Y5** Noise (a tap of the key with no speech) never shows up in History.

## 4. Hand back

- [ ] Commit the filled-in `docs/SPIKE_AX_COVERAGE.md` to the branch, or send the files (`/tmp/axdump.md`, the summary output and your marks) in the Buzz thread and the PM will fill it in.
- [ ] Turn Handy's hotkey back on.
