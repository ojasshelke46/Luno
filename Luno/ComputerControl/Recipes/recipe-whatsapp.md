---
apps: WhatsApp, net.whatsapp.WhatsApp, desktop.WhatsApp
sites: web.whatsapp.com
words: whatsapp
---
# WhatsApp
- Fastest route to a chat with a number: open_url `whatsapp://send?phone=<country code + number>&text=<message>` (WhatsApp Web: `https://web.whatsapp.com/send?phone=…&text=…`). The message is filled in; you only press Enter.
- With a name: click the Search field at the top of the chat list (or cmd+f), type the name, read the results, and check the top result's name really matches before opening it. Several matches: ask_user which one.
- The message box is at the bottom ("Type a message"). Enter sends; shift+enter makes a new line. Sending is risk "sends" with the recipient and full message.
- After sending, the message shows in the chat with a tick (Sent, Delivered, Read). Report "Sent to <name> ✓".
- WhatsApp Web showing a QR code means it isn't logged in: fail and ask the user to log in.
