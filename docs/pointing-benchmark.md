# Pointing benchmark

How often Luno's cursor lands inside the control it means, before and after snapping.

## What is measured

The brain answers with `[POINT:x,y:label:screenN]`. It works from a screenshot scaled down to 1280 px, so the point is often a few dozen points off a small control. Luno then snaps the point (`PointSnapper`):

1. It reads the Accessibility elements of the frontmost app near the point: role, title, description, value and frame.
2. It runs Vision OCR on a native-resolution crop around the point.
3. It moves the point to the centre of the nearest element whose text or role matches the brain's label, within **80 pt**. Accessibility gets a small edge over OCR because its frame covers the whole control.
4. If nothing matches, it keeps the raw point.

The cursor starts flying to the raw point straight away. When the snapped point arrives (deadline 500 ms), the bezier arc bends to it, so snapping adds no delay before movement. Every turn logs both points as the `point_snapped` stage (Option-click the menu bar icon) and in Console (subsystem `in.luno.app`, category `pointing`).

A case is a **hit** when the final point is inside the hand-labelled target box. The variants come from the same raw point:

- raw
- Accessibility only
- OCR only
- both, which is what ships

## How to run it

1. Capture the 30 cases in `bench/pointing/cases.tsv`: `bench/pointing/capture.sh`. See [bench/pointing/README.md](../bench/pointing/README.md).
2. Run `bench/pointing/run.sh`. It asks the brain for each case once, using Codex on your ChatGPT plan, the app's primary brain. It caches the raw points in `bench/pointing/results/raw-points.json`, then rewrites the table below.
3. Use `--refresh-raw` to ask the brain again, or `--radius 60` to try another snap radius.
4. `bench/pointing/run.sh --self-test` checks the runner and the snapper on generated screens, with no captures or brain needed.

## Results

<!-- results:start -->
_Not run yet: waiting for the 30 captured screenshots (`bench/pointing/capture.sh`)._
<!-- results:end -->

## Self-test (synthetic, for checking the pipeline only)

These screens are generated, and their raw points are scripted to miss the way real ones do. Two cases must stay misses: a wrong label, and a target beyond the radius. These numbers say nothing about real-world accuracy.

<!-- selftest:start -->
### Synthetic self-test (12 generated cases, scripted raw points)

Snap radius 80 pt. Run 2026-11-29T07:03:29Z.

| Variant | Hits | Hit rate |
| --- | --- | --- |
| Raw brain point | 2 | 2/12 (17%) |
| Snapped: Accessibility only | 8 | 8/12 (67%) |
| Snapped: OCR only | 10 | 10/12 (83%) |
| **Snapped: Accessibility + OCR (shipped)** | **10** | **10/12 (83%)** |

Snapping fixed 8 misses and broke 0 hits. Median OCR time per crop: 38 ms.

| Case | App | Brain label | Raw | Snapped | Snapped to | Δ pt |
| --- | --- | --- | --- | --- | --- | --- |
| 01-toolbar-share | Synthetic | Share button | ❌ | ✅ | AXButton 'Share' | 46 |
| 02-toolbar-new-folder | Synthetic | New Folder | ❌ | ✅ | AXButton 'New Folder' | 36 |
| 03-sidebar-downloads | Synthetic | Downloads folder | ✅ | ✅ | AXRow 'Downloads' | 60 |
| 04-menu-view | Synthetic | View menu | ❌ | ✅ | AXMenuBarItem 'View' | 24 |
| 05-web-pricing | Synthetic | Pricing link | ❌ | ✅ | ocr 'Pricing' | 48 |
| 06-web-contact-sales | Synthetic | Contact sales | ❌ | ✅ | ocr 'Contact sales' | 41 |
| 07-dialog-save | Synthetic | Save | ❌ | ✅ | AXButton 'Save' | 62 |
| 08-search-field | Synthetic | search field | ❌ | ✅ | ocr 'Search' | 88 |
| 09-toolbar-tags-exact | Synthetic | Tags | ✅ | ✅ | AXButton 'Tags' | 0 |
| 10-wrong-label | Synthetic | Send | ❌ | ❌ | kept raw | 0 |
| 11-far-miss | Synthetic | Downloads | ❌ | ❌ | kept raw | 0 |
| 12-typo-applications | Synthetic | Aplications | ❌ | ✅ | AXRow 'Applications' | 35 |
<!-- selftest:end -->
