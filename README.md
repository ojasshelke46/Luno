# Luno

A macOS menu bar AI buddy that lives next to your cursor. Hold **Control + Option**, ask out loud, and Luno answers by voice and can point at things on your screen.

> Early development. The AI calls are stubbed. Luno currently listens with Apple Speech, replies with a canned "brain", and speaks with the macOS system voice. See [docs/PROGRESS.md](docs/PROGRESS.md).

## Run it

Requirements: macOS 14.2 or later, Xcode 26 or later.

1. `open Luno.xcodeproj`
2. Pick the **Luno** scheme and **My Mac**.
3. Under target **Luno** → **Signing & Capabilities**, choose your Team. A free Personal Team works.
4. Press ⌘R.

## Project layout

```
Luno/              Swift app source (menu bar panel, cursor overlay, voice pipeline)
LunoTests/         Unit tests (⌘U)
LunoUITests/       UI tests
worker/            Cloudflare Worker, the only place API keys live
supabase/          Database schema (migrations) and row-level-security tests
scripts/           check-secrets, backend smoke test, schema test
docs/PROGRESS.md   What's done, what's next, blockers
docs/backend-setup.md  Account sign-up steps and how keys are added
CLAUDE.md          Rules and architecture for contributors and AI agents
```

## Credits

Luno started from the MIT-licensed open-source Clicky codebase. See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). Luno is not affiliated with Clicky or HeyClicky.
