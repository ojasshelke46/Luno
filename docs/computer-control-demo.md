# Computer control: manual demo list

Run the app from Xcode (signed with your team), grant Accessibility,
Microphone and Screen Recording, then hold Control + Option and say each line.
Tick it off and note anything odd. Steps marked *(step 3+)* need the agent
loop and are filled in as those steps land.

## System controls (step 2)

| Say | Expect | Done |
|-----|--------|------|
| "Brightness down 30%" | Screen dims by about a third; Luno says "Brightness N%." | ☐ |
| "Volume to 20%" | Volume changes (no on-screen volume indicator); "Volume 20%." | ☐ |
| "Dark mode on" | First time: macOS asks to let Luno control System Events. Then dark mode; "Dark mode on." | ☐ |
| "Set up the Luno helper" | Shortcuts opens an Add Shortcut dialog for "Luno Helper". Click Add. | ☐ |
| "Turn on Do Not Disturb" / "DND off" | Focus moon appears / disappears in the menu bar. | ☐ |
| "Bluetooth off" / "Bluetooth on" | Bluetooth icon changes in Control Center. | ☐ |
| "Next song on Spotify" | Spotify skips; Luno says the new track. | ☐ |
| "Pause" | Whatever is playing pauses. | ☐ |
| "Run my *name* shortcut" | That shortcut runs; "Ran “name”." | ☐ |
| "Take a screenshot" | Silent; file(s) in your screenshot folder; "Screenshot saved to the Desktop." | ☐ |
| "Open Bluetooth settings" | System Settings opens on Bluetooth. | ☐ |
| "Show the desktop" | Windows slide aside. | ☐ |
| "Brightness kam karo" | Brightness down one step. | ☐ |
| "How do I turn on dark mode?" | Not done instantly: Luno explains or points (brain). | ☐ |

## Agent tasks (step 3)

While Luno works: red border on every screen, the Operator cursor, and "Luno is driving" in the notch.

| Say | Expect | Done |
|-----|--------|------|
| "Scroll to the comments on this YouTube video" | Scrolls until the comments show; "Done" line. | ☐ |
| "Open Finder, make a folder called OJT on Desktop" | New folder "OJT" on the Desktop. | ☐ |
| "Export this Canva design as PDF" | Share → Download → PDF; asks before anything it marks risky. | ☐ |
| "Open WhatsApp and send Mom 'on my way'" | Asks before sending (step 4 shows a card). | ☐ |
| Any task, then move the mouse | Stops at once; "Stopped because you moved the mouse. I … I didn't finish: …" | ☐ |
| Any task, then press Escape | Same, "you pressed Escape". | ☐ |
| Settings → Computer Control → 5 steps, then a long task | "I reached the 5-step limit…" | ☐ |
