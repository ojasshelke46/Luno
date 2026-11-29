# Luno animation demo (OJT)

A 4-minute screen recording that shows every animation. Record with
**⇧⌘5 → Record Entire Screen**, on a light desktop wallpaper, with the
menu bar visible. Run Luno from Xcode (⌘R) first.

## 1. The gallery (60 s)

1. **Option + Shift + click** the mascot in the menu bar to open the Luno Gallery.
2. In **Luno**, click every state button in turn. Pause about 2 s on each so the blend shows: Idle, Listening, Thinking, Speaking, Flying, Drawing, Step done, Needs you, Offline, Sleeping.
3. In **Helpers**, switch the phase tabs: Launching, Working, Needs you, Done, Failed.
4. Press and hold a yellow button, then let go: it slides into its shadow and springs back.
5. Hover a card button: it lifts.
6. Open the **Voice** menu: it pops from the button.
7. Click **Job finished**, **Sarvam failed** and **Routine added**: the toasts pop in from the top right.
8. Click **Open a LunoPanel**: the panel pops in, and its close button fades it out.
9. Click **Use 10% more** twice: the number counts up and the bar springs.
10. Switch **Side by side** to show the dark variant.

## 2. The notch (45 s)

1. Hover the notch for a moment: the black pill morphs into the cream hub.
2. Click **Chats**, then **Home**; press ⌘1 / ⌘2.
3. Click the **window** button: the hub pops out; click it again to dock.
4. Drag the bottom-right corner to resize.
5. Move the pointer away and wait 8 s: it folds back into the notch.

## 3. Talking to Luno (60 s)

1. Hold **Control + Option**: the notch peeks down with your live words and mic bars. The cursor mascot bounces with your voice.
2. Ask "Settings mein jaake dark mode on karo". Let go. The mascot thinks (orbiting dots), speaks (squash and stretch), then flies like a comet to the control and lands with a squish.
3. Ask "Compare Light, Dark and Auto in a table". A card pops in. **Pin** it, ask another question, and pin that too: they stack like stickers.

## 4. Drawing and lessons (45 s)

1. Ask "Show me how to get to dark mode settings": yellow arrows with ink outlines draw on screen.
2. Press **Control + Shift + D** and draw by hand; click **Done**.
3. Open the menu bar panel and start a lesson: the step card shows Step 1 of N with a progress bar. Click **Next**; when a step completes, the mascot hops with ^ ^ eyes.

## 5. Helpers (30 s)

1. Say "Luno agent, compare 3 laptops under 80k". The menu bar mascot starts bouncing, the notch's Home mascot does a split squish, and a green Research helper appears in the HUD, its magnifier sweeping.
2. When it finishes, the helper hops with a Done chip and the notch flashes a green check.

## 6. Reduce Motion (15 s)

Turn on **System Settings → Accessibility → Display → Reduce motion** and repeat step 1.2: the mascot holds still poses, and popups fade instead of bouncing.

## Numbers to mention

- The idle cursor mascot uses about 0.01% CPU (`scripts/test-motion-perf.sh`): its loops run on Core Animation.
- Every surface uses LunoDS: `scripts/check-design-tokens.sh` reports 0 legacy files.
