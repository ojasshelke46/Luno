# Bug: "WhatsApp" goes to the browser instead of the app

## Symptom

Asking Luno to message someone on WhatsApp, or to open WhatsApp, ended up in Chrome: WhatsApp Web, or a search for "WhatsApp".

## Root causes (reproduced in code; the original request has rotated out of the 20-entry Sent requests log)

1. **The planner preferred the web.** `EnginePlanner.plan` sent every WhatsApp goal to WhatsApp Web whenever Chrome was connected, and used the desktop app only without Chrome. The unit test even asserted that.
2. **Messages without a marker weren't understood.** `WhatsAppRequest.parse` needed "saying", "that", a colon or quotes to find the message. "WhatsApp Rahul good morning", "Rahul ko WhatsApp pe bolo good morning" and every Telegram or iMessage request became a vague task. The browser agent was then free to search for "WhatsApp".
3. **App names could become web searches.** The voice lane's `[DO:search:…]` searched whatever it was given, including an app's name. `[DO:open_app:…]` found apps only through a short fixed list (`AppLocator`).
4. **Contacts were matched word for word.** "राहुल" never matched a chat saved as "Rahul", and Luno never asked for Contacts access.

## Fix

- **`Apps/AppResolver`:** indexes installed apps at launch and on install, remove, launch or quit, with bundle ids, localized names and aliases ("wa", "vs code", Devanagari names).
  - "open X" and "X kholo" open the installed app.
  - A search for an installed app's name opens the app instead.
- **`Apps/MessageSlots`:** app, contact and text from natural speech in English, Hinglish and Devanagari. Only the missing piece is asked for, in one short question.
- **`Apps/MessagingPreferences`:** desktop app, then web in a background tab, then ask, per service (WhatsApp, Telegram, Messages, Slack, Mail).
  - Editable in Settings → Apps.
  - The planner follows it, so WhatsApp uses the app even with Chrome connected.
- **`Apps/ContactMatcher`:** Devanagari transliteration and spelling-tolerant matching against Contacts (asked for in Settings → Apps; never read by test harnesses) and people messaged before.
  - Two people who fit equally give a "Which Rahul?" picker.
  - The WhatsApp flow's chat search uses the same matching.

## Tests

`scripts/test-messaging.sh` (20 phrasings through the real router, the picker, app opening) and `LunoTests/MessagingTests.swift` (53 checks).
