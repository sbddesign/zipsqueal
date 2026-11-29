# Owner checklist: zipsqueal spike live test

About 30–40 minutes at the Mac. You need to grant permissions and do the speaking, so nobody else can run this. Write down what you see. Don't tidy it up: a failure is as useful as a success.

## 0. Before you start

- [ ] **Quit Handy**, or move its Transcribe key off Option+Space (Handy › Settings). Both apps react to the same key otherwise.
- [ ] Open all seven test apps, each on a typical screen: Brave (a normal web page), Buzz (a channel), Signal (a chat), Hermes, Obsidian (a note), cmux, Terminal.

## 1. Build and launch (5 min)

```sh
cd zipsqueal
scripts/fetch-model.sh
swift test
scripts/bundle.sh
scripts/check-no-network.sh
open build/Zipsqueal.app
```

- [ ] `swift test` passes and `check-no-network.sh` prints "no network symbols" twice.
- [ ] macOS asks for Accessibility. Grant it under System Settings › Privacy & Security › Accessibility.
- [ ] Quit Zipsqueal (menu bar `zsq` › Quit) and open it again.
- [ ] Hold Option+Space and say anything. macOS asks for Microphone. Allow it.
- [ ] The readout in the top right corner says "zipsqueal ready". The `zsq` menu says "Ready: hold option+space".

If the readout says the hotkey failed, or Handy also reacts when you hold Option+Space, Handy still has the key. Quit Handy and relaunch Zipsqueal.

## 2. AX dump (5 min)

The agents could not run this: they have no Accessibility permission. Run it from Terminal after you grant Terminal Accessibility (or use `--app` one app at a time):

```sh
build/Zipsqueal.app/Contents/MacOS/zipsqueal axdump > /tmp/axdump.md
```

It brings each app to the front in turn. Don't touch anything until it finishes (about 20 s). Then:

- [ ] **Read /tmp/axdump.md for private text** (contact names, chat titles, page titles). Redact anything you don't want in the repo.
- [ ] Paste it into the "AX dump" section of `docs/SPIKE_AX_COVERAGE.md`, or send it to the PM in Buzz.

Note: the dump turns on the Electron/Chromium accessibility flag in each app. It stays on until that app quits. So for an untouched "before" number, quit and reopen an app before you dump it.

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
| 9 | in a text field, say a normal sentence | the sentence is typed |

Suggested buttons. Use whatever is really on screen:

- **Brave:** "click reload", "click new tab", "click back"
- **Buzz:** a channel name in the sidebar, "click send"
- **Signal:** a chat name, "click new chat" or the compose button
- **Hermes:** any sidebar or toolbar button
- **Obsidian:** "click new note", "click search", a file name in the sidebar
- **cmux:** a tab or workspace name
- **Terminal:** expect little to press. "type ls" is the real test here.

Then fill in the numbers:

```sh
scripts/summarize-log.py --since <the time you noted>
```

- [ ] Paste the summary table into the "Measured latency" section of the report.
- [ ] Fill in one row per app in the coverage table, using your ✓/✗/~ marks and the log's `result` column.
- [ ] Note anything odd: the readout taking focus, typing landing in the wrong place, the first word cut off, the wrong app, etc.

## 4. Hand back

- [ ] Commit the filled-in `docs/SPIKE_AX_COVERAGE.md` to the branch, or send the files (`/tmp/axdump.md`, the summary output and your marks) in the Buzz thread and the PM will fill it in.
- [ ] Turn Handy's hotkey back on.
