# Config file

zipsqueal reads one JSON file. It holds your keys, how you phrase commands, spoken names for your apps, and your own commands.

```sh
zipsqueal config path     # where it is (default ~/Library/Application Support/zipsqueal/config.json)
zipsqueal config init     # write the default file (never overwrites)
zipsqueal config check    # validate it; exit 0 when valid
```

The app writes the default file on first launch. That file leaves `verbs` and `phrases` out, so they follow the built-in defaults as those improve. Add a section only to change it. A phrase list that still matches an earlier release's default exactly (written by 0.1.0's `config init`) is treated the same way. Edits apply right away: the app watches the file. If the file is invalid, the app keeps the last good config and the readout shows the first error. Set `ZSQ_CONFIG=/some/other.json` to use a different file.

Here `zipsqueal` is the binary inside the bundle: `build/Zipsqueal.app/Contents/MacOS/zipsqueal`.

## Settings window

**Settings…** (menu bar, ⌘,) changes the two keys and hold/toggle without editing the file. It rewrites config.json with sorted keys and pretty-printing, keeping every other section and every `note`. It won't save over a file that currently has errors; fix those first. If the file changed while the window was open (say your agent edited it), Save writes nothing and offers to load the current file. Zipsqueal's own hotkeys are paused while the window is open, so it can record any combination. They come back when you close the window, using whatever the file now says.

## Format

JSON has no comments, so every object can carry a `"note"` string, which zipsqueal ignores. Every section except `version` is optional. A missing section uses the built-in default, which is exactly how zipsqueal behaves with no file. The machine-readable schema is [`schema/config.schema.json`](../schema/config.schema.json). `config check` is the final word, though: it also catches things a schema can't, such as bad key names, risky keys and clashing phrases.

```json
{
  "version": 1,
  "hotkeys": { "command": "option+space", "dictation": "ctrl+option+d" },
  "verbs": {
    "switch": ["switch to", "go to", "open", "focus"],
    "window": ["window"],
    "click":  ["click on", "click", "press"],
    "pick":   ["pick", "number"],
    "type":   ["type"],
    "select": ["select"]
  },
  "phrases": {
    "nextField": ["next field"],
    "previousField": ["previous field", "prev field", "last field"],
    "escape": ["escape", "escaped", "press escape", "escape key", "cancel", "canceled", "cancelled"],
    "unfocus": ["unfocus", "unfocused", "un focus", "on focus", "defocus", "defocused", "de focus", "blur"],
    "showNumbers": ["show numbers", "show number", "show the numbers", "numbers", "show hints", "hints"],
    "hideNumbers": ["hide numbers", "hide number", "hide the numbers", "hide hints", "close numbers", "no numbers"],
    "about": ["about zipsqueal", "about zip squeal", "about zipsquil"],
    "nextItem": ["next", "next item", "tab"],
    "previousItem": ["previous", "previous item", "shift tab"],
    "activate": ["activate", "press that", "press it"],
    "showHistory": ["show history", "history"],
    "copyLast": ["copy last", "copy that", "copy the last one"],
    "showSettings": ["zipsqueal settings", "zip squeal settings", "zipsquil settings", "open zipsqueal settings", "open zip squeal settings", "open zipsquil settings", "show zipsqueal settings"]
  },
  "bareAppNames": true,
  "apps": [
    { "name": "cmux", "aliases": ["seamux", "see mux"] }
  ],
  "commands": [
    { "say": ["new tab"], "keys": "cmd+t", "apps": ["Brave Browser"] },
    { "say": ["close tab"], "keys": "cmd+w", "confirm": true },
    { "say": ["go back"], "action": { "click": "Back" } }
  ],
  "vocabulary": ["zipsqueal"],
  "historyLimit": 200,
  "voiceThreshold": 0.5
}
```

| Section | What it does |
|---|---|
| `hotkeys` | `command`: hold to say a command. `dictation`: hold to type what you say. Each is a key string (modifiers plus one key: `option+space`, `cmd+shift+f5`), which means hold to talk, or an object `{ "keys": "ctrl+option+d", "mode": "toggle", "maxSeconds": 60 }`. In **session** mode (hands-free, `"mode": "session"`) one press opens a listening session: see the README's Hands-free section. It takes two optional limits, both 0 (off) by default: `idleSeconds` (5–3600) ends the session after that much silence, and `maxSeconds` (60–86400) after that long in total. In **toggle** mode you press once to start and once more to stop. Esc (or a recording that is just "cancel") throws the recording away, and it stops by itself after `maxSeconds` (1–300, default 60). The two keys must differ. Changing them re-registers the keys; if the new keys can't be registered, the old ones stay and the readout says why. **Settings…** in the menu edits this section for you. `--hotkey` / `--dictation-hotkey` on the command line override the file for one run. |
| `verbs` | The words that start a command. `switch to <app>`, `window <title>`, `click <label>`, `pick <number>`, `type <text>`. A list here **replaces** the default for that verb, so include everything you want to keep. |
| `phrases` | Whole phrases for fixed commands, matched exactly. A list here replaces the default. Phrases are checked before verbs: `focus` (a switch verb) never swallows `unfocus` or `unfocused`, and `number` (pick) never swallows `numbers`. The defaults include whisper's usual mishearings of short commands ("unfocused", "escaped", "show number"); add your own the same way. |
| `bareAppNames` | `true`: saying a running app's name on its own ("Signal") switches to it. |
| `apps` | Spoken names for apps. `name` is the app's name as macOS shows it ("Brave Browser", "cmux"). An alias works after a switch verb ("go to seamux") and, when `bareAppNames` is on and the app is running, on its own. |
| `commands` | Your own commands. `say` lists the phrases, matched exactly (case and punctuation don't matter). Each command does **one** of two things. `keys` sends a key combination (`cmd+t`, `escape`, `cmd+shift+]`) to the app in front. `action` runs a built-in: `"escape"`, `"unfocus"`, `"nextField"`, `"previousField"`, `"showNumbers"`, `"hideNumbers"`, or `{ "click" \| "switchTo" \| "window" \| "type": "…" }`. `apps` limits a command to those front apps. Built-in phrases win over commands, and commands win over verbs. |
| `historyLimit` | How many recent transcripts **History…** keeps, 0 to 5000 (default 200). They are stored only on this Mac, in `~/Library/Application Support/zipsqueal/history.json`, readable only by you. `0` turns history off and deletes the file, and new action log lines then leave out the transcript text (see the README's History section). Lowering it trims the oldest at once. |
| `voiceThreshold` | How sure the voice detector must be (0 to 1, default 0.5) that a recording holds speech before its text is used. Below it the readout says **No speech heard** with the score. Lower it if your quiet speech gets dropped, and raise it if typing or background sound gets through. `zipsqueal vad-calibrate` measures both. `0` turns the detector off. It needs `scripts/fetch-model.sh silero`. |
| `vocabulary` | Extra words to steer recognition toward, such as project names. They go into whisper's prompt together with running app names. The prompt is kept short on purpose. |

### Safety

- **No shell, no scripts.** A command can only send keys or run a built-in action. There's no field that runs a program, and `config check` rejects unknown actions.
- **Risky keys need `"confirm": true`.** That covers keys that quit, close or delete: cmd+q, cmd+w, delete and forward delete with any modifier, and cmd+option+esc. With `confirm`, the first time you say the phrase nothing is sent, and the readout says "say “close tab” again within 5 s". Saying it again within 5 s runs it. Saying anything else cancels it.
- Keys go only to the app that was in front when you pressed the hotkey. If you switched apps since, nothing is sent.
- A phrase can belong to only one command. A verb you add can't be the start of a phrase (a switch verb `show` would collide with `show numbers`). `config check` reports both.

### Errors

`config check` lists every problem, each with a line, a column, the JSON path and a fix:

```
config.json:3:14 comands: unknown key "comands" (allowed: apps, bareAppNames, commands, historyLimit, hotkeys, phrases, verbs, version, vocabulary, note)
config.json:4:49 commands[0].keys: "cmd+w" can quit, close or delete; add "confirm": true (say it twice to run)
```

The JSON reader tolerates a trailing comma, but other tools may not, so avoid them.

## For your agent

These instructions are for an AI agent maintaining this file for its user.

1. **Find the file:** `zipsqueal config path`. If it doesn't exist, run `zipsqueal config init`.
2. **Edit it as JSON.** Keep `"version": 1`. Change only the sections you need. Leaving a section out restores its default, so to remove a customization, delete the section. Put the reason for a change in a `"note"` on the object you touched (for example `"note": "user says 'take me to' — 2026-12-01"`).
3. **Check it:** `zipsqueal config check`. Exit 0 means valid. Otherwise every line is `file:line:column path: message`. Fix each one and check again. Don't stop on a non-zero exit.
4. **Reload:** nothing to do. The running app picks up the saved file within about a second. To confirm, `zipsqueal parse "<phrase>"` shows how a phrase now parses, using the file. Example: `zipsqueal parse "seamux"` → `switch-to: cmux`.
5. **Learn from the log.** `~/Library/Logs/zipsqueal/actions.jsonl` has one JSON line per utterance: what was heard (`transcript`), how it parsed (`command`), and what happened (`result`). Repeated `no-match` lines are what the user tried to say, and they're good candidates for an alias, a verb or a command. A `transcript` that is consistently misheard ("sea mux" for "cmux") belongs in `apps[].aliases`.

Rules for the agent:
- Never add a command that could do something destructive without `"confirm": true`. `config check` enforces this for known risky keys, but use judgement for app-specific shortcuts too.
- Don't replace a whole `verbs` or `phrases` list to add one word. Copy the current list (the defaults are in `zipsqueal config init`'s file) and append to it.
- Prefer aliases over new verbs. A new verb applies everywhere, while an alias only adds a name.
