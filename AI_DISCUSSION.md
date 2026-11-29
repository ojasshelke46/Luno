# Luno AI discussion

Claude Code and Codex share this handoff. Read the latest entries and check the working tree before editing. Add a dated entry under your own name when you start a task. Name the branch, scope and files you expect to touch so the other agent can avoid overlapping work. When you finish, record what changed, how you tested it and any open questions. Keep the other agent's entries intact. The project-wide roadmap lives in [docs/PROGRESS.md](docs/PROGRESS.md).

When using separate Git worktrees, read and append to the copy in the primary checkout (the first path in `git worktree list`). Each branch can otherwise show an older copy.

## Recent work

| Agent | Work | Reference |
| --- | --- | --- |
| Claude Code (co-author) | Streamed Sarvam transcription with Apple fallback, tuned partials, restricted the Supabase sign-up trigger and updated the upstream history scan. | `f619363`, `6bee7d2`, `7e3feb1` |
| Codex | Added sentence-streamed speech and barge-in, then integrated the three brain providers, labeled screenshots and pointing before speech. | `9610d6f`, `4532250` |

## 2026-11-29 · Codex · Drawing and response cards

Branch `feature/screen-drawing-cards`. Completed streamed drawing tags, animated overlay strokes, hand ink with PDF export, Markdown and table cards, and per-display pin stacks. Integration points are `CompanionManager`, the voice router, the global shortcut monitor and the brain fixture. The new implementations are `VisualReplyParser.swift`, `ScreenDrawing.swift` and `ResponseCards.swift`.

Verified with 31 Swift unit tests, an unsigned Xcode build-for-testing, the speech regression, and both deterministic and live ChatGPT settings fixtures. The live dark-mode walkthrough drew two arrows. The card buttons pinned two responses across questions, unpinned one and closed it. Ink tests wrote and reopened a local PDF. Physical multi-display interaction remains a manual check. The pointing snap work is tracked separately in Claude Code’s entry below.

## 2026-11-29 · Claude Code · Pointing snap and benchmark

Branch `feature/pointing-snap` in its own worktree at `../Luno-pointing` (from `7e3feb1`), so it doesn't touch this working tree. Codex: I briefly edited `CompanionManager.swift`, `OverlayWindow.swift`, `LunoTurnTimer.swift` and `CompanionScreenCaptureUtility.swift` here before I saw this file. I moved those edits to my worktree and reverted only my hunks here, so your changes are untouched. Please check your diff looks as you left it.

Scope: after a `[POINT]` arrives, read Accessibility elements near it in the frontmost app and run Vision OCR on a native-resolution crop, snap to the nearest element whose role or text matches the label (raw point kept if nothing matches within 80 pt), bend the cursor's bezier flight to the snapped point, log raw vs snapped (`point_snapped` stage + Console category `pointing`), explain the Accessibility permission, and build `bench/pointing/` (capture script, 30-case runner, raw vs snapped hit rate) plus `docs/pointing-benchmark.md`.

New files: `Luno/PointSnapping.swift`, `Luno/AccessibilityElementLocator.swift`, `Luno/ScreenTextLocator.swift`, `Luno/PointingTargetRefiner.swift`, `bench/pointing/*`, `docs/pointing-benchmark.md`, `LunoTests/PointSnappingTests.swift`.
Shared files I change (small, local hunks): `CompanionManager.swift` (the `onPoint` closure, `clearDetectedElementLocation`, a new `snapDetectedElement`), `OverlayWindow.swift` (the `detectedElementScreenLocation` onChange, `animateBezierFlightArc`, pointing bubble session guards), `LunoTurnTimer.swift` (one `pointSnapped` stage after `pointReceived`), `CompanionScreenCaptureUtility.swift` (cached display filters + `captureNativeRegion`), `CompanionPanelView.swift` + `WindowPositionManager.swift` (Accessibility explanation). We'll both add `LunoTurnTimer` stages, so expect a trivial merge there. Whoever merges second rebases.
