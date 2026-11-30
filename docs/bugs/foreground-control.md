# Bug: the Mac is unusable while Luno controls the screen

## Symptom

While Luno works, the user's cursor jumps, their app loses focus, and typing goes to the wrong window.

## Evidence

- `scripts/diagnose.sh`:
  - `events posted to the system HID tap (moves the real cursor): true`
  - `apps activated (steals focus): true`
  - `per-process posting: false`
- `ComputerController` posts every synthetic click, key and scroll with `event.post(tap: .cghidEventTap)`, which is the same path as the physical mouse and keyboard.
- `ComputerSession.openApp` calls `NSRunningApplication.activate()`, which brings the target app to the front.

## Root cause

**(g)** Computer control was built as foreground automation: one real cursor shared by the user and Luno. Every action moves the real pointer, sends keys to whatever has focus, and activates the target app.

## Fix (Part D)

- **Least intrusive engine first:** direct API, then code, then browser (CDP in a background tab), then native background (AX actions and `CGEvent.postToPid` to the target process, ScreenCaptureKit capture of one window). Borrow mode only after the user says yes.
- Each task gets a ghost cursor on a click-through overlay. The real cursor, keyboard focus and clipboard are never touched.
