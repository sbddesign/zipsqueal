# Product

<!-- impeccable:product-schema 1 -->

> Written 2026-11-30 by the Creative Synthesizer for #30. Inferred from issue #30, the owner's 11-30 message and the README; not yet confirmed by the owner. Lines marked (inferred) need a yes.

## Platform

macOS (native AppKit menu bar app). Not iOS/Android; Impeccable's `web` value does not apply.

## Users
One person driving their own Mac by voice: today the owner, testing daily in Hermes, Buzz, Brave/GitHub. (inferred) Later, open-source users who want local voice control.

## Product Purpose
Local-only voice control for macOS. Hold a key, say a command ("select issues", "next", "pick 12") or dictate text; whisper.cpp transcribes on the Mac and zipsqueal acts through the Accessibility tree.

## Positioning
Everything stays on the Mac: no network code, checked by `scripts/check-no-network.sh`. Commands act on what is on screen now, matched loosely by name.

## Operating Context
The user's attention is on another app. zipsqueal's surfaces are glanced at: the readout (top right, ~5 s, never takes focus), number badges drawn over another app's window, History (recover a transcript), Settings (rare: rebind keys), About.

## Capabilities and Constraints
- Native AppKit only, no web views, no network, no bundled remote fonts.
- Look and feel only in #30: behaviour does not change.
- Light and dark mode; readout and badges sit over arbitrary app content.

## Brand Commitments
- Name: zipsqueal (lowercase in prose, "Zipsqueal" in window titles today).
- Logo: a speech bubble holding a Z; app icon indigo-to-violet gradient (#4b6bff to #8a3dff); menu bar template glyph with the Z cut out. Owner: "expand the zip-squeal logo into a little brand identity".

## Evidence on Hand
- assets/icon.svg, assets/menubar.svg, AppIcon.icns.
- Owner screenshots 2026-11-30: Settings clipping, History low contrast.

## Product Principles
1. Never steal focus or attention from the app being driven.
2. Say plainly what happened (done / nothing done / problem) at a glance.
3. Local and private is visible, not just claimed.

## Accessibility & Inclusion
WCAG 4.5:1 for text including History's meta line (issue #30 acceptance); Settings must survive larger text sizes without clipping. Voice users may also have motor constraints: large targets.
