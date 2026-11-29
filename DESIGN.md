# Luno design

The visual authority for Luno. Tokens and components live in code in
`Luno/LunoDS/`; this file records the decisions behind them. Review everything
in the **Luno Gallery** (Option + Shift + click the menu bar icon).

## World

Neo brutalism, playful and friendly, for students and creators (Prompt 12B;
references in `docs/design/references/`).

- Thick ink outlines on everything: 2.5 pt for small items, 3 pt for cards and panels.
- Hard offset shadows: solid ink, no blur, 4 pt right and 5 pt down (6/7 on big panels). No soft shadows anywhere.
- Corners: 12 pt buttons and chips, 18 pt cards, 24 pt panels.
- Flat, bright fills. No gradients, glass or blur materials.
- Cream ground, ink text; colour is for fills and accents.
- Decoration (sparkles, stars, squiggles, dots) sparingly.
- Luno is **always light cream** for now. The dark variant (ground #151515, cards #232323, cream outlines and shadows) exists for review and a later theme setting.

## Colour

| Role | Value | Use |
|---|---|---|
| Cream | #FBF6EE | Window and panel ground |
| Ink | #121212 | Text, outlines, shadows, and text on every accent fill |
| White | #FFFFFF | Cards, inputs, secondary buttons |
| Secondary text | #57524A (dark: #C9C2B6) | Second lines; passes 4.5:1 on both grounds |
| Luno yellow | #FFD22E | The one main action, selection, focus of attention |
| Research green | #5BF29B | Research helper, success, "on" |
| Browser purple | #9B5CF6 | Browser helper (semibold labels only: 4.3:1 with ink) |
| Writer pink | #FF4FA3 | Writer helper, "NEW" |
| Coder cyan | #19DAF5 | Coder helper |
| Workflow orange | #FF7A1A | Workflow helper |
| Lime | #D4F53C | Highlights, "thinking" |
| Error red | #FF5A5F | Errors, destructive actions, "needs you" |
| Muted gray | #9A968F | Decoration and disabled marks only (fails text contrast) |

## Type

Space Grotesk Bold for headings, Inter for everything else (both OFL,
bundled). Six sizes: display 34, title 22, headline 16, body 14, callout 13,
caption 11.5. Headings track tight (-1.0 / -0.5 / -0.2 pt). Sentence case;
no small uppercase labels above headings.

## Motion

- Press: slides down and right by the shadow offset while the shadow goes to zero (80 ms ease-out), springs back on release. Used on every clickable thing.
- Hover: up and left 1 pt, shadow 2 pt bigger.
- Popups open from 0.92 scale and 2° rotation with a springy overshoot (about 280 ms); close to 0.95 with a fade in 160 ms. Popovers scale from their trigger.
- Lists stagger 40 ms apart. Numbers count to new values.
- Reduce Motion: fades only; no travel, scale or rotation.
- Nothing animates on keyboard-only actions that repeat all day.

## Rules enforced in code

- `scripts/check-design-tokens.sh` fails on hardcoded colours or fonts outside `Luno/LunoDS/`. Files that still have the old look are listed in `scripts/design-lint-legacy.txt`; the list only shrinks.
- `scripts/test-design.sh` renders the gallery, toasts and panel in light and dark and compares them with `docs/design/snapshots/` (`--record` after an intended change).
- `LunoTests/LunoDSTests.swift` checks contrast and the token values above.
