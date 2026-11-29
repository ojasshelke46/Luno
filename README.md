# Luno

A macOS menu bar AI buddy that lives next to your cursor. Hold **Control + Option**, ask out loud, and Luno answers by voice and can point at things on your screen.

> Luno uses your signed-in ChatGPT plan through the local Codex helper. In the menu bar panel, open **Brain settings** and choose **Connect ChatGPT**. Use the arrows to change the order of ChatGPT, Claude on Bedrock and Gemini. Signed-in builds with a configured Worker can use Sarvam for listening and speaking. The menu bar panel offers a **Use Bulbul v3** switch and a voice picker. Bulbul v2 is selected by default and falls back to the macOS voice when rejected. Holding the shortcut captures labeled screenshots and prepares the first provider. Luno starts pointing as soon as the model identifies a target. Option-click the menu bar icon to see release-to-first-token and release-to-first-audio latency. [Project progress](docs/PROGRESS.md)

## Run it

Requirements: macOS 14.2 or later, Xcode 26 or later.

1. `open Luno.xcodeproj`
2. Pick the **Luno** scheme and **My Mac**.
3. Under target **Luno** → **Signing & Capabilities**, choose your Team. A free Personal Team works.
4. Press ⌘R.

## Dictation and privacy

Hold **Control + Shift + Space**, speak, then release to paste at the focused caret. **Clean up dictation grammar** optionally edits the transcript through the fast lane. Dictation uses the same Sarvam listener and Apple fallback as questions, with no screen capture. Luno restores the clipboard after pasting and preserves any newer copy you make.

For screen questions, Luno checks Accessibility secure fields and runs Vision OCR locally before resizing and sending each image. It blurs recognized OTPs, payment-card and Aadhaar-style numbers, password-like strings and credential fields. Only the matched words are blurred, so the rest of the screen stays useful, and a failed inspection produces a text-only question. **What Luno sent** in the menu bar panel shows the latest 20 brain requests on this Mac. You can inspect their images and text, delete one, or clear the log.

## Drawing and response cards

Ask “Show me how to get to dark mode settings” to see the route between visible controls. Press **Control + Shift + D** to draw by hand. **Save ink note…** exports the strokes as a PDF, one page per inked display. **Done** returns clicks to the underlying app. **Escape** or the next question clears the drawings.

Long answers and comparisons open beside the cursor. Use the **pin** to keep a card in the display’s stack while you ask another question. Cards support Markdown and scrollable tables. Pinned cards stay until you close them or quit Luno.

## Controlling the Mac

Luno can click, type, scroll, drag, open apps and links, and wait for windows. It works in any app through Accessibility, and falls back to real mouse and keyboard events. It types any script, Hindi and Marathi included, and never types into password fields.

Because it posts keyboard and mouse events to other apps, Luno **can't run in the App Sandbox**: `com.apple.security.app-sandbox` stays off. It needs Accessibility access, and Screen Recording for screenshots and on-screen text.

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
AI_DISCUSSION.md   Shared Claude Code and Codex handoff
CLAUDE.md          Rules and architecture for contributors and AI agents
```

## Credits

Luno started from the MIT-licensed open-source Clicky codebase. See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). Luno is not affiliated with Clicky or HeyClicky.
