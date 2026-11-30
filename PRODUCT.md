# Product

<!-- impeccable:product-schema 1 -->

> Product truth for the app and the marketing site (#34). Look and feel live in DESIGN.md. Drafted for #30 from the issue, the owner's 2026-11-30 notes and the README; the owner picked direction A on 2026-11-30. Lines marked (inferred) have not been confirmed separately.

## Platform

- App: macOS, native AppKit menu bar app.
- Marketing site (#34): web, a `website/` package in this repo, deployed on Vercel.

## Users
One person driving their own Mac by voice: today the owner, testing daily in Hermes, Buzz, Brave/GitHub. (inferred) Later, open-source users who want local voice control; the marketing site (#34) speaks to them.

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
