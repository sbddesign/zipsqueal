# Design

zipsqueal's look, for the app and the marketing site (#34). Chosen by the owner on 2026-11-30 as direction **A, "Transcript"** (#30). Product truth lives in PRODUCT.md. The app's tokens are code in `Sources/zipsqueal/Theme.swift`; keep the two in step.

## Idea

Every surface reads as a two-voice record: **YOU** is what whisper heard, **ZSQ** is what zipsqueal did. It borrows from a stenographer's transcript: speaker tags, a line-number gutter, and plain type. Every pop-up answers "what did it hear, and what did it do?" at a glance.

## Logo

| Mark | File | Use |
|---|---|---|
| Speech bubble holding a Z (indigo-to-violet square) | `assets/icon.svg` → `assets/AppIcon.icns` | **Canonical.** App icon, About, Settings header, favicons, social avatars, anything small. |
| Template bubble with the Z cut out | `assets/menubar.svg` (drawn in code: `MenuBarIcon`) | Menu bar only. Black on transparent; macOS tints it. |
| "Course" mark: the Z drawn as an orienteering course (start triangle, two controls, finish ring) | `assets/marketing/course-mark.svg` | **Marketing only, large only** (≥ 96 px, hero or poster scale). Never as the app icon, menu bar icon, favicon or anywhere small. From the #30 direction C board. |

Wordmark: "zipsqueal", lowercase, SF Pro Bold, tracking −0.035 em, ink colour. Window titles keep "Zipsqueal …" (macOS title case).

The three #30 direction boards are in `docs/design/directions-30.html` (open with `?d=A`, `?d=B` or `?d=C`). The site can reuse C's course drawing at large scale.

## Colour

Strategy: restrained. Neutral grounds plus the icon's indigo. State colours do real work, and none of them carries meaning alone.

| Token | Hex | Use |
|---|---|---|
| indigo | `#5a52ff` | Primary buttons, number badges (white text 5.1:1) |
| indigoText | `#4a42e8` light / `#a9a6ff` dark | Small indigo text on light (6.5:1) / dark |
| lilac | `#a9a6ff` | YOU tag, listening state on dark (7.9:1 on graphite) |
| graphite | `#1b1a22` | Readout and History ground. **Solid, never glass**, so contrast doesn't depend on the desktop |
| rule | `#2a2833` | Hairlines and quiet fills on graphite |
| ink | `#ffffff` | Spoken text on graphite (16.9:1) |
| body | `#d9d7e6` | Secondary text on graphite (12.5:1) |
| meta | `#9b97b8` | Meta lines, ZSQ tag, footers (6.2:1) |
| gutter | `#6f6b86` | History line numbers only (ornament, 3.4:1) |
| done | `#7ee0a0` | 10.7:1 on graphite |
| nothing done | `#ffb35c` | 9.7:1 |
| problem | `#ff7a7a` | 6.8:1 |
| working | `#f2d675` | 12.0:1 |
| groupFill | white / `#2a2833` | Settings group boxes, light / dark |

On light grounds the state words use `#1d6b3a`, `#8a4b00` and `#b3261e` (all ≥ 5.3:1 on white).

Rule: every text pair is at least 4.5:1, computed against the real (blended) ground. The only exception is the decorative gutter numbers.

## Type

- **SF Pro** for words people said and for UI. Readout headline 15 pt (medium for speech, semibold for status). History text 13 pt (medium for commands, regular for dictation).
- **SF Mono** only for things that are measured or machine-made: speaker tags (9.5 pt semibold), state captions (10 pt semibold, +0.4 kern), times, results, line numbers, key recorders.
- Shortcuts are written the macOS way: `⌃ ⌥ D`, `⌥ Space`. config.json keeps the words.

## State

State is always shown three ways: a **mark**, a **colour** and a **word**.

| State | Mark | Word |
|---|---|---|
| done | filled square | DONE |
| nothing done (refused) | open square | NOTHING DONE |
| problem | struck square | PROBLEM |
| listening / working | dot | LISTENING / WORKING |
| info | filled square, meta colour | ZIPSQUEAL |

## Surfaces

- **Readout** (top right, never takes focus): 420 pt graphite card, 12 pt radius, 0.5 pt white 10 % border, 14 pt padding. Caption row (mark + word), then for a transcript `YOU` + what was heard and `ZSQ` + the result in mono, in a 34 pt tag column. Other readouts show their text untagged.
- **History**: 460 pt graphite window, transparent title bar. Rows are full-width lines with 1 pt rule separators, not cards. Each row has a gutter number (oldest = 1), a meta line (mark, WORD · time · app, Copy at the right), then `YOU`/`DICT` + the text. Footer: count + "on this Mac only", Clear, Copy all (indigo).
- **Settings**: system window, light or dark. 28 pt margins. A header, then one rounded group per key (10 pt radius, groupFill, 0.5 pt line) with a right-aligned 84 pt label column: Shortcut, Mode, and Stop after (only in press-to-start mode). Then the hint, the message (only when there is one), and Close / Save (indigo) at the right. Auto Layout throughout: the window grows with its content and never clips.
- **Number badges**: white SF Mono-digit bold 11 pt on indigo, 3 pt radius, soft shadow. Each sits just above and left of its element's top-left corner (−9, −11), clamped inside the window, so the label stays readable.
- **About**: the standard macOS About panel with the canonical icon.

## Motion

None added. The readout appears and hides as before. Hands-free mode (#31) may want a listening pulse later; it should be one dot, not a glow.

## Website (#34)

The site carries the same world at a larger scale: graphite and white grounds, indigo for actions, YOU/ZSQ transcript lines as the main demo device (real commands, labelled as examples), and SF-like system type with a mono for measured things. It can use the course mark large in the hero. Never add network claims the app can't back up: "nothing leaves this Mac" is true because of `check-no-network.sh`.
