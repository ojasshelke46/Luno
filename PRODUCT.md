# Luno

## What it is

A native macOS menu bar buddy that lives next to the cursor. Hold a hotkey,
speak, and Luno answers out loud, points at things on screen, draws on it,
dictates into any app, and hands longer jobs to background helpers (research,
browser, writer, coder, workflow) that report back with results.

## Who it's for

Students and creators first, in India: people who talk in English, Hindi or
both, learn new tools, and want things done without leaving what they're doing.
Started as a college OJT project and being built as a startup.

## Voice

Playful and friendly, short and clear. Hinglish-friendly. Controls name their
action; errors say what went wrong and what Luno will do about it.

## Platform

macOS 14.2+, native Swift 6 / SwiftUI + AppKit. Menu bar only (no Dock icon).

## Constraints

- Clean room: HeyClicky's behaviour may be studied; its code, copy, sounds and images are never used.
- No secrets in the app; every key lives on Luno's Cloudflare Worker.
- Latency matters most.
