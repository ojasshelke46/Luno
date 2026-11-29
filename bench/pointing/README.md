# Pointing benchmark

This benchmark measures how often the cursor lands on the right control, comparing the brain's raw `[POINT]` with Luno's snapped point. The results and the method are in [docs/pointing-benchmark.md](../../docs/pointing-benchmark.md).

## Before you start

Your terminal app captures the screenshots, so it needs two permissions: **Screen Recording** and **Accessibility**. The terminal app is Terminal, iTerm, or Visual Studio Code if you use its terminal.

1. Open System Settings → Privacy & Security.
2. Turn on your terminal app under **Screen & System Audio Recording**.
3. Turn it on under **Accessibility** too.
4. Quit the terminal app and reopen it.

## 1. Capture the 30 cases (about 15 minutes)

```bash
bench/pointing/capture.sh
```

The tool works through `cases.tsv` and skips any case already saved. For each case:

1. Read the target and the question, then press Enter.
2. Within 5 seconds, switch to that app and rest the mouse on the target. Don't click. Open a menu first if the target is inside one.
3. The tool captures that display at full resolution. It proposes the Accessibility element under the mouse as the true box and writes `cases/<id>/preview.png` with the box drawn in red.
4. Press Enter to keep the box, or press one of these keys:
   - **o** to open the preview
   - **m** to mark the box by hand: hover the top-left corner, then the bottom-right corner
   - **r** to retake the screenshot

   Mark by hand when the proposed box is a whole row or toolbar rather than the control, or when the app has no Accessibility element there (web pages, canvases).

To redo one case: `bench/pointing/capture.sh --retake 07-safari-share`. To change the targets, edit `cases.tsv`. The columns are separated by tabs: `id`, `app`, `target`, `question`.

Each case is saved as `cases/<id>/screenshot.png` plus `case.json`. `case.json` holds the target box in points, the display size and scale, and the frontmost app's Accessibility elements. The benchmark replays those saved elements instead of querying the live screen.

**Check the screenshots before you commit them.** They show whatever was on your screen.

## 2. Run the benchmark

```bash
bench/pointing/run.sh                # asks the brain once per new case, then uses the cache
bench/pointing/run.sh --refresh-raw  # ask the brain again for every case
bench/pointing/run.sh --radius 60    # try another snap radius
bench/pointing/run.sh --self-test    # generated screens only: checks the runner itself
```

The brain is the installed Codex app-server on your ChatGPT plan, the app's primary brain. It gets the same scaled JPEG and labels that the app sends. Raw points are cached in `results/raw-points.json`, so later runs are free and deterministic. Per-case results go to `results/latest.json`. The tables in `docs/pointing-benchmark.md` are rewritten on every run.
