# Luno progress

_Last updated: 2026-11-29_

Build order and prompt numbers: [feature-matrix.md](feature-matrix.md).

## Done

### Prompt 1 — Base, rebrand, offline stubs

- **Base imported.** Cloned the MIT open-source Clicky repo (commit `e71105c`). The remote is renamed to `upstream` so nothing can be pushed to it.
- **Renamed to Luno everywhere.** Folder, Xcode project, target, shared scheme, test targets, product name, bundle id `in.luno.app`, URL scheme `luno://`, and all user-facing text.
- **Removed from the base:**
  - all Clicky/HeyClicky branding
  - PostHog analytics and its key, plus Sparkle auto-update and its feed URL and signing key
  - an email form that posted users' emails to the original author's FormSpark account
  - the hosted onboarding video, the music and sound effects, and third-party screenshots and photos
  - the original authors' Apple team IDs, the release script, and the old worker routes
- **Placeholder icons.** A crescent-moon app icon and menu bar icon, drawn by us. To be replaced with the real logo (see Next).
- **MIT notice kept** in `THIRD_PARTY_NOTICES.md`.
- **Swift 6 language mode.** The app and tests compile with no errors.
- **Pipeline interfaces with offline stubs:** `LunoBrainRouter` with its priority-order fallback (today `StubBrainProvider`), `LunoSpeechOutput` (today the macOS system voice), and Apple Speech for listening.
- **Per-turn latency log** (`LunoTurnTimer`).
- **Worker skeleton** (`luno-worker`).
- **Unit tests added** for point-tag parsing and brain fallback. They compile but have not been run yet: run them with ⌘U.

### Prompt 2 — HeyClicky behaviour spec

- **Spec written:** [heyclicky-spec.md](heyclicky-spec.md) covers HeyClicky 1.1.7's behaviour only. Every item is tagged observed, inferred or unknown, with REA Evidence IDs or reproducible `strings` evidence. Static analysis only: no decompilation, no app code changes.
- **Feature matrix written:** [feature-matrix.md](feature-matrix.md).
- **REA tooling installed (user-level only):**
  - Node 24.22.3 in `~/.local/share/rea-node`, checksum-verified
  - `rea-agents` 6.10.1 installed there
  - a `rea` MCP server added to `~/.claude.json` (backup at `~/.claude.json.rea.backup`)
  - the skill copied to `~/.claude/skills/reverse-engineer-anything`
  - no disassembler engine
- **Logo received:** stored at [brand/luno-logo.png](brand/luno-logo.png). It's a white cursor arrow with a four-point sparkle, the "Luno" wordmark, and a blue-violet gradient background.

## Next

1. **Run on a real Mac from Xcode.** Confirm the menu bar icon, panel, permissions, hotkey and stub reply, and record the baseline latency numbers here.
2. **Brand:** rebuild the app icon and the menu bar template icon from the pointer + sparkle mark. This needs the mark on its own, ideally as SVG, because the PNG has a textured background and no transparency. Pick panel accent colours from the logo's gradient.
3. **Prompt 3:** backend. Create the Cloudflare and Supabase accounts (needs your OK), deploy the worker with auth on every route except `/health`, add `luno://` sign-in and Keychain token storage.
4. **Prompts 4–7:** Sarvam STT → Bulbul TTS → brain providers and Luno's own prompt → always-on voice.
5. **Before the first public build:** decide Luno's own license, ship `THIRD_PARTY_NOTICES.md` inside the app bundle, and set up our own update channel.

## Blockers / open questions

- **Accounts:** no Cloudflare, Supabase, Sarvam, AWS or Gemini accounts or keys yet. These need your go-ahead to create.
- **Codex app-server integration:** needs a design decision on how Luno finds and launches the user's Codex install and signs them in. HeyClicky's thread/turn/item method set is listed in spec §8.
- **Luno's own license:** proprietary or open source. Not yet decided.
- **HeyClicky's licence terms:** check its EULA on reverse engineering before you rely on the spec commercially. The spec is static, behaviour-only and contains no HeyClicky code, prompts or assets.
- **The spec's open questions** (spec, end of document) need runtime observation of HeyClicky. Not done.
- **REA MCP tools load only after a Claude Code restart.** This session used the REA CLI instead.
