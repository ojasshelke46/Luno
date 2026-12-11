# Demo Day rehearsal (harness)

- When: 2026-12-11T22:44:29Z
- Mode: rehearse (silent stand-ins of each phrase's length instead of Sarvam audio)
- Total: 4:28 (target 4:29)
- Frames: 32173. Hitches over 16.7 ms: 28, over 33 ms: 1, over 50 ms: 0

## Beats

| Beat | Length | Budget | Hitches >16.7 / >50 ms | Errors |
|---|---|---|---|---|
| wake | 23.9 s | 30.0 s | 2 / 0 |  |
| screen | 25.0 s | 34.0 s | 3 / 0 |  |
| inbox | 30.0 s | 47.0 s | 4 / 0 |  |
| calendar_github | 22.9 s | 35.0 s | 0 / 0 |  |
| roast | 21.1 s | 27.0 s | 0 / 0 |  |
| agents | 27.8 s | 39.0 s | 2 / 0 |  |
| diagram | 26.7 s | 49.0 s | 12 / 0 |  |
| students | 22.8 s | 30.0 s | 1 / 0 |  |
| report | 5.8 s | 12.0 s | 1 / 0 |  |
| ending | 53.3 s | 100.0 s | 3 / 0 |  |

## Lines that started before their visual settled

None.

## Lines cut off

None.

## Hitches

| Beat | >16.7 ms | >33 ms | >50 ms |
|---|---|---|---|
| wake | 2 | 0 | 0 |
| screen | 3 | 0 | 0 |
| inbox | 4 | 0 | 0 |
| calendar_github | 0 | 0 | 0 |
| roast | 0 | 0 | 0 |
| agents | 2 | 0 | 0 |
| diagram | 12 | 1 | 0 |
| students | 1 | 0 | 0 |
| report | 1 | 0 | 0 |
| ending | 3 | 0 | 0 |

**Worst 10**

| t (s) | ms | Beat | Steps running | Main-thread work |
|---|---|---|---|---|
| 157.0 | 43 | diagram |  |  |
| 184.7 | 29 | students | open_space |  |
| 243.7 | 29 | ending | await_merge |  |
| 139.8 | 28 | agents | agents_start |  |
| 63.9 | 26 | inbox |  |  |
| 0.1 | 26 | wake | blob_drop, coder_start_silently |  |
| 170.8 | 25 | diagram | diagram_node |  |
| 35.1 | 25 | screen | find_text |  |
| 139.2 | 22 | agents | blob_split |  |
| 29.3 | 22 | screen | find_text |  |

**Top causes**

| Cause | Hitches | Worst ms |
|---|---|---|
| SwiftUI/AppKit (unattributed) | 8 | 43 |
| during diagram_node | 4 | 25 |
| during find_text | 3 | 25 |
| during blob_drop+coder_start_silently | 2 | 26 |
| during await_merge | 2 | 29 |

## Timeline

### wake (budget 30.0 s)

| t (s) | What | Detail |
|---|---|---|
| 0.00 | pause | 1500 ms before line 0 |
| 0.00 | cueStart | music_fade_in |
| 0.01 | cueEnd | music_fade_in |
| 0.01 | cueStart | coder_start_silently |
| 0.01 | cueStart | blob_drop |
| 0.31 | cueEnd | coder_start_silently |
| 0.37 | cueEnd | blob_drop |
| 0.68 | cueStart | blob_blink |
| 0.68 | cueEnd | blob_blink |
| 0.98 | cueStart | blob_blink |
| 0.99 | cueEnd | blob_blink |
| 1.27 | cueStart | blob_look |
| 1.28 | cueEnd | blob_look |
| 1.50 | phraseStart | Oh. |
| 2.11 | phraseEnd | Oh. |
| 2.11 | pause | 950 ms after “Oh.” |
| 3.06 | phraseStart | An audience. |
| 3.81 | phraseEnd | An audience. |
| 3.81 | pause | 350 ms after “An audience.” |
| 4.16 | phraseStart | Hi everyone, I'm Luno. |
| 5.65 | phraseEnd | Hi everyone, I'm Luno. |
| 5.65 | pause | 1050 ms after “veryone, I'm Luno.” |
| 6.71 | phraseStart | I live on Ojas's Mac. |
| 8.56 | phraseEnd | I live on Ojas's Mac. |
| 8.56 | pause | 350 ms after “ive on Ojas's Mac.” |
| 8.91 | phraseStart | I can see his screen, hear him and use his apps. |
| 12.99 | phraseEnd | I can see his screen, hear him and use his apps. |
| 12.99 | pause | 350 ms after “ and use his apps.” |
| 13.34 | phraseStart | He just asked what I can do. |
| 15.95 | phraseEnd | He just asked what I can do. |
| 15.95 | pause | 350 ms after “ked what I can do.” |
| 16.30 | phraseStart | It's easier to show you, so Ojas, hands off the keyboard. |
| 19.71 | cueStart | blob_look |
| 19.71 | cueEnd | blob_look |
| 20.37 | phraseEnd | It's easier to show you, so Ojas, hands off the keyboard. |
| 23.88 | hold | 3511 ms (min 1800, max 3500) |

### screen (budget 34.0 s)

| t (s) | What | Detail |
|---|---|---|
| 0.00 | cueStart | open_space |
| 0.51 | cueEnd | open_space |
| 1.03 | gateWait | 1028 ms for open_space (line 0) |
| 1.03 | phraseStart | Let's start with what's already on screen. |
| 3.63 | phraseEnd | Let's start with what's already on screen. |
| 3.63 | pause | 350 ms after “already on screen.” |
| 3.98 | phraseStart | That red wall in the terminal is Ojas's backend crashing. |
| 4.30 | cueStart | find_text |
| 4.88 | cueEnd | find_text |
| 7.70 | phraseEnd | That red wall in the terminal is Ojas's backend crashing. |
| 7.70 | pause | 350 ms after “ backend crashing.” |
| 8.05 | phraseStart | It's a nil pointer, right here on line 28: |
| 10.08 | cueStart | find_text |
| 10.43 | cueStart | circle_found |
| 10.45 | cueEnd | circle_found |
| 10.67 | cueEnd | find_text |
| 11.38 | phraseEnd | It's a nil pointer, right here on line 28: |
| 11.38 | pause | 250 ms after “t here on line 28:” |
| 11.63 | phraseStart | he reads the user before checking it exists. |
| 14.61 | phraseEnd | he reads the user before checking it exists. |
| 14.61 | pause | 350 ms after “hecking it exists.” |
| 14.96 | phraseStart | The fix is in his clipboard. |
| 16.18 | cueStart | copy_fix |
| 16.18 | cueEnd | copy_fix |
| 17.19 | phraseEnd | The fix is in his clipboard. |
| 17.19 | pause | 750 ms after “ in his clipboard.” |
| 17.94 | phraseStart | That's the whole idea behind me. |
| 20.17 | phraseEnd | That's the whole idea behind me. |
| 20.17 | pause | 350 ms after “le idea behind me.” |
| 20.52 | phraseStart | You don't explain your screen to me, I just look at it. |
| 24.97 | phraseEnd | You don't explain your screen to me, I just look at it. |

### inbox (budget 47.0 s)

| t (s) | What | Detail |
|---|---|---|
| 0.00 | cueStart | open_space |
| 0.50 | cueEnd | open_space |
| 1.32 | gateWait | 1316 ms for open_space (line 0) |
| 1.32 | phraseStart | Now the boring stuff founders drown in. |
| 3.91 | phraseEnd | Now the boring stuff founders drown in. |
| 3.91 | pause | 350 ms after “founders drown in.” |
| 4.26 | phraseStart | I'm plugged into his Gmail, Calendar, GitHub, Notion and Slack through Composio. |
| 8.73 | phraseEnd | I'm plugged into his Gmail, Calendar, GitHub, Notion and Slack through Composio. |
| 8.73 | pause | 350 ms after “ through Composio.” |
| 9.08 | phraseStart | He has a lot of unread emails and three of them matter: |
| 12.93 | cueStart | email_card |
| 12.94 | cueEnd | email_card |
| 13.53 | phraseEnd | He has a lot of unread emails and three of them matter: |
| 13.53 | pause | 250 ms after “ee of them matter:” |
| 13.78 | phraseStart | someone asking for the deck, |
| 15.35 | cueStart | email_card |
| 15.36 | cueEnd | email_card |
| 15.63 | phraseEnd | someone asking for the deck, |
| 15.63 | pause | 200 ms after “king for the deck,” |
| 15.83 | phraseStart | a hackathon deadline on Sunday, |
| 17.33 | cueStart | email_card |
| 17.35 | cueEnd | email_card |
| 17.69 | phraseEnd | a hackathon deadline on Sunday, |
| 17.69 | pause | 200 ms after “eadline on Sunday,” |
| 17.89 | phraseStart | and his mom asking if he's eaten. |
| 19.93 | cueStart | open_space |
| 20.44 | cueEnd | open_space |
| 20.49 | phraseEnd | and his mom asking if he's eaten. |
| 20.49 | pause | 650 ms after “ing if he's eaten.” |
| 21.14 | phraseStart | I've drafted a reply with the deck attached, in Ojas's tone. |
| 21.75 | cueStart | clear_cards |
| 21.76 | cueEnd | clear_cards |
| 25.22 | phraseEnd | I've drafted a reply with the deck attached, in Ojas's tone. |
| 25.22 | pause | 350 ms after “d, in Ojas's tone.” |
| 25.57 | phraseStart | It's sitting in drafts, because I never send anything without his yes. |
| 30.01 | phraseEnd | It's sitting in drafts, because I never send anything without his yes. |

### calendar_github (budget 35.0 s)

| t (s) | What | Detail |
|---|---|---|
| 0.00 | phraseStart | The deadline's on Sunday, |
| 0.00 | cueStart | create_event |
| 0.31 | cueEnd | create_event |
| 1.00 | cueStart | open_space |
| 1.48 | phraseEnd | The deadline's on Sunday, |
| 1.48 | pause | 150 ms after “dline's on Sunday,” |
| 1.52 | cueEnd | open_space |
| 2.14 | gateWait | 499 ms for open_space (“so I've blocked Saturday”) |
| 2.14 | phraseStart | so I've blocked Saturday, ten to two, to work on it. |
| 6.22 | phraseEnd | so I've blocked Saturday, ten to two, to work on it. |
| 6.22 | pause | 350 ms after “wo, to work on it.” |
| 6.57 | phraseStart | Two PRs are waiting for his review. |
| 8.49 | cueStart | open_space |
| 8.99 | cueEnd | open_space |
| 9.17 | phraseEnd | Two PRs are waiting for his review. |
| 9.17 | pause | 350 ms after “ng for his review.” |
| 9.71 | gateWait | 193 ms for open_space (“One touches the auth mid”) |
| 9.71 | phraseStart | One touches the auth middleware and is missing a token expiry check, so I left a comment on the exact line. |
| 15.38 | cueStart | pr_comment |
| 15.69 | cueEnd | pr_comment |
| 16.97 | cueStart | open_space |
| 17.47 | cueEnd | open_space |
| 17.49 | phraseEnd | One touches the auth middleware and is missing a token expiry check, so I left a comment on the exact line. |
| 17.49 | pause | 550 ms after “on the exact line.” |
| 18.09 | gateWait | 43 ms for open_space (“The other one's clean, a”) |
| 18.09 | phraseStart | The other one's clean, and I've marked it ready for him to approve. |
| 20.30 | cueStart | pr_label |
| 20.61 | cueEnd | pr_label |
| 22.91 | phraseEnd | The other one's clean, and I've marked it ready for him to approve. |

### roast (budget 27.0 s)

| t (s) | What | Detail |
|---|---|---|
| 0.00 | cueStart | open_space |
| 0.00 | cueStart | music_duck |
| 0.00 | cueEnd | music_duck |
| 0.51 | cueEnd | open_space |
| 1.32 | gateWait | 1323 ms for open_space (line 0) |
| 1.32 | phraseStart | Quick side note. |
| 2.44 | phraseEnd | Quick side note. |
| 2.44 | pause | 350 ms after “Quick side note.” |
| 2.79 | phraseStart | While I was in GitHub I read Ojas's commit history. |
| 6.50 | phraseEnd | While I was in GitHub I read Ojas's commit history. |
| 6.50 | pause | 750 ms after “'s commit history.” |
| 7.25 | phraseStart | 'fix'. |
| 7.31 | cueStart | commit_drift |
| 7.82 | cueEnd | commit_drift |
| 7.85 | phraseEnd | 'fix'. |
| 7.85 | pause | 650 ms after “'fix'.” |
| 8.50 | phraseStart | 'fix again'. |
| 9.24 | phraseEnd | 'fix again'. |
| 9.24 | pause | 650 ms after “'fix again'.” |
| 9.89 | phraseStart | 'final fix'. |
| 10.64 | phraseEnd | 'final fix'. |
| 10.64 | pause | 850 ms after “'final fix'.” |
| 11.49 | phraseStart | 'please work'. |
| 12.01 | cueStart | blob_shake |
| 12.23 | phraseEnd | 'please work'. |
| 12.23 | pause | 1250 ms after “'please work'.” |
| 12.70 | cueEnd | blob_shake |
| 13.48 | phraseStart | And at 3 am, |
| 14.96 | phraseEnd | And at 3 am, |
| 14.96 | pause | 500 ms after “And at 3 am,” |
| 15.47 | phraseStart | just 'why'. |
| 15.99 | cueStart | rimshot |
| 16.01 | cueEnd | rimshot |
| 16.21 | phraseEnd | just 'why'. |
| 16.21 | pause | 1550 ms after “just 'why'.” |
| 16.65 | cueStart | music_restore |
| 16.65 | cueEnd | music_restore |
| 17.76 | phraseStart | Judges, this is what being a founder looks like. |
| 21.10 | phraseEnd | Judges, this is what being a founder looks like. |

### agents (budget 39.0 s)

| t (s) | What | Detail |
|---|---|---|
| 0.00 | phraseStart | Okay, something bigger. |
| 1.12 | phraseEnd | Okay, something bigger. |
| 1.12 | pause | 350 ms after “ something bigger.” |
| 1.47 | phraseStart | Ojas is building an AI hospital system, so he needs to understand the market. |
| 6.66 | phraseEnd | Ojas is building an AI hospital system, so he needs to understand the market. |
| 6.66 | pause | 350 ms after “rstand the market.” |
| 7.01 | phraseStart | That's too much for one of me, so I'm calling my team. |
| 10.73 | cueStart | blob_split |
| 11.36 | cueEnd | blob_split |
| 11.46 | phraseEnd | That's too much for one of me, so I'm calling my team. |
| 11.46 | pause | 350 ms after “m calling my team.” |
| 11.63 | cueStart | agents_start |
| 11.73 | cueStart | loop_start |
| 11.76 | cueEnd | loop_start |
| 11.87 | gateWait | 62 ms for blob_split (“Research is reading repo”) |
| 11.87 | phraseStart | Research is reading reports on hospital software in India right now. |
| 11.94 | cueEnd | agents_start |
| 12.23 | cueStart | coder_exit |
| 14.89 | cueEnd | coder_exit |
| 15.95 | phraseEnd | Research is reading reports on hospital software in India right now. |
| 15.95 | pause | 350 ms after “n India right now.” |
| 16.30 | phraseStart | Writer is turning it into notes in his Notion as it goes, with sources. |
| 21.49 | phraseEnd | Writer is turning it into notes in his Notion as it goes, with sources. |
| 21.49 | pause | 500 ms between lines |
| 21.99 | pause | 300 ms before line 1 |
| 21.99 | cueStart | blob_look |
| 21.99 | cueEnd | blob_look |
| 22.29 | phraseStart | And Coder... |
| 23.03 | phraseEnd | And Coder... |
| 23.03 | pause | 700 ms after “And Coder...” |
| 23.74 | phraseStart | I'll tell you what Coder is up to at the end. |
| 27.81 | phraseEnd | I'll tell you what Coder is up to at the end. |

### diagram (budget 49.0 s)

| t (s) | What | Detail |
|---|---|---|
| 0.00 | cueStart | diagram_show |
| 0.01 | cueEnd | diagram_show |
| 0.82 | gateWait | 818 ms for diagram_show (line 0) |
| 0.82 | phraseStart | While they work, here's something I'm proud of. |
| 3.78 | phraseEnd | While they work, here's something I'm proud of. |
| 3.78 | pause | 350 ms after “hing I'm proud of.” |
| 4.14 | phraseStart | Ask me how anything works and I'll build it for you in 3D. |
| 8.96 | phraseEnd | Ask me how anything works and I'll build it for you in 3D. |
| 8.96 | pause | 350 ms after “ it for you in 3D.” |
| 9.31 | phraseStart | This is me. |
| 10.43 | phraseEnd | This is me. |
| 10.43 | pause | 750 ms after “This is me.” |
| 11.18 | phraseStart | Your voice |
| 11.55 | cueStart | diagram_node |
| 11.93 | phraseEnd | Your voice |
| 11.93 | pause | 200 ms after “Your voice” |
| 11.94 | cueEnd | diagram_node |
| 12.19 | gateWait | 65 ms for diagram_node (“goes through Sarvam,”) |
| 12.19 | phraseStart | goes through Sarvam, |
| 12.85 | cueStart | diagram_node |
| 13.24 | cueEnd | diagram_node |
| 13.31 | phraseEnd | goes through Sarvam, |
| 13.31 | pause | 300 ms after “es through Sarvam,” |
| 13.61 | phraseStart | my brain makes a plan, |
| 13.84 | cueStart | diagram_node |
| 14.23 | cueEnd | diagram_node |
| 15.02 | cueStart | diagram_node |
| 15.41 | cueEnd | diagram_node |
| 15.46 | phraseEnd | my brain makes a plan, |
| 15.46 | pause | 300 ms after “rain makes a plan,” |
| 15.77 | phraseStart | the agents fan out to your apps, |
| 16.07 | cueStart | diagram_node |
| 16.46 | cueEnd | diagram_node |
| 18.36 | phraseEnd | the agents fan out to your apps, |
| 18.36 | pause | 300 ms after “ out to your apps,” |
| 18.67 | phraseStart | and everything comes back to your screen. |
| 20.59 | cueStart | diagram_node |
| 20.97 | cueEnd | diagram_node |
| 21.09 | cueStart | diagram_arrows |
| 21.26 | phraseEnd | and everything comes back to your screen. |
| 21.26 | pause | 350 ms after “ck to your screen.” |
| 22.21 | cueEnd | diagram_arrows |
| 22.62 | gateWait | 1010 ms for diagram_node, diagram_arrows (“You can grab it and turn”) |
| 22.62 | phraseStart | You can grab it and turn it around however you want. |
| 23.19 | cueStart | diagram_spin |
| 25.58 | cueEnd | diagram_spin |
| 26.70 | phraseEnd | You can grab it and turn it around however you want. |

### students (budget 30.0 s)

| t (s) | What | Detail |
|---|---|---|
| 0.00 | cueStart | diagram_hide |
| 0.01 | cueEnd | diagram_hide |
| 0.01 | cueStart | open_space |
| 0.51 | cueEnd | open_space |
| 1.33 | gateWait | 1326 ms for open_space (line 0) |
| 1.33 | phraseStart | I'm not just for founders. |
| 3.19 | phraseEnd | I'm not just for founders. |
| 3.19 | pause | 350 ms after “just for founders.” |
| 3.54 | phraseStart | If you're a student, open any lecture PDF and ask me. |
| 7.62 | phraseEnd | If you're a student, open any lecture PDF and ask me. |
| 7.62 | pause | 350 ms after “re PDF and ask me.” |
| 7.97 | phraseStart | I'll point at the exact line that matters, explain it in English, Hindi or Kannada. |
| 8.28 | cueStart | find_text |
| 8.86 | cueEnd | find_text |
| 10.03 | cueStart | underline_found |
| 10.04 | cueEnd | underline_found |
| 13.53 | phraseEnd | I'll point at the exact line that matters, explain it in English, Hindi or Kannada. |
| 13.53 | pause | 500 ms between lines |
| 14.03 | pause | 200 ms before line 1 |
| 14.24 | phraseStart | ನಮಸ್ಕಾರ, ಎಕ್ಸಾಮ್‌ಗೆ ನಾನು ಹೆಲ್ಪ್ ಮಾಡ್ತೀನಿ. |
| 16.09 | phraseEnd | ನಮಸ್ಕಾರ, ಎಕ್ಸಾಮ್‌ಗೆ ನಾನು ಹೆಲ್ಪ್ ಮಾಡ್ತೀನಿ. |
| 16.09 | pause | 200 ms after line 1 |
| 16.29 | pause | 500 ms between lines |
| 16.80 | cueStart | quiz_show |
| 18.31 | cueEnd | quiz_show |
| 18.72 | gateWait | 1922 ms for quiz_show (line 2) |
| 18.72 | phraseStart | Then I'll turn the chapter into a quiz the night before. |
| 22.80 | phraseEnd | Then I'll turn the chapter into a quiz the night before. |

### report (budget 12.0 s)

| t (s) | What | Detail |
|---|---|---|
| 0.00 | cueStart | quiz_hide |
| 0.00 | cueEnd | quiz_hide |
| 0.00 | cueStart | writer_return |
| 0.31 | cueStart | loop_stop |
| 0.32 | cueEnd | loop_stop |
| 0.42 | cueStart | open_space |
| 0.89 | cueEnd | writer_return |
| 0.92 | cueEnd | open_space |
| 1.51 | cueStart | scroll_slowly |
| 1.71 | gateWait | 1712 ms for writer_return (line 0) |
| 1.71 | phraseStart | Writer's still going, but here's what it has so far. |
| 2.01 | cueEnd | scroll_slowly |
| 5.42 | phraseEnd | Writer's still going, but here's what it has so far. |
| 5.42 | pause | 400 ms after line 0 |

### ending (budget 100.0 s)

| t (s) | What | Detail |
|---|---|---|
| 0.00 | pause | 1000 ms before line 0 |
| 0.00 | cueStart | music_fade_out |
| 0.00 | cueEnd | music_fade_out |
| 0.62 | cueStart | coder_return |
| 2.17 | cueEnd | coder_return |
| 2.20 | cueStart | coder_badge |
| 2.21 | cueEnd | coder_badge |
| 2.41 | cueStart | open_space |
| 2.92 | cueEnd | open_space |
| 2.99 | gateWait | 1988 ms for coder_return (line 0) |
| 2.99 | phraseStart | Okay, Coder. |
| 3.73 | phraseEnd | Okay, Coder. |
| 3.73 | pause | 1050 ms after “Okay, Coder.” |
| 4.78 | phraseStart | My notch animation stutters when three agents launch at once. |
| 8.49 | phraseEnd | My notch animation stutters when three agents launch at once. |
| 8.49 | pause | 850 ms after “ts launch at once.” |
| 9.34 | phraseStart | Coder's live fix didn't land in time today, so here's the pull request it opened when we rehearsed: |
| 16.01 | phraseEnd | Coder's live fix didn't land in time today, so here's the pull request it opened when we rehearsed: |
| 16.01 | pause | 250 ms after “when we rehearsed:” |
| 16.26 | phraseStart | same bug, same fix. |
| 17.75 | phraseEnd | same bug, same fix. |
| 17.75 | pause | 1250 ms after “ame bug, same fix.” |
| 19.00 | phraseStart | But I don't merge into main without a human. |
| 22.33 | phraseEnd | But I don't merge into main without a human. |
| 22.33 | pause | 1050 ms after “n without a human.” |
| 23.38 | phraseStart | Ojas, this is your one job today. |
| 25.31 | cueStart | await_merge |
| 25.98 | phraseEnd | Ojas, this is your one job today. |
| 30.64 | phraseStart | In four minutes I sorted a lot of emails, drafted a reply, blocked his calendar, reviewed two PRs, researched a market, built you a 3D diagram and fixed myself. |
| 41.40 | phraseEnd | In four minutes I sorted a lot of emails, drafted a reply, blocked his calendar, reviewed two PRs, researched a market, built you a 3D diagram and fixed myself. |
| 41.40 | pause | 1050 ms after “ and fixed myself.” |
| 42.45 | phraseStart | Ojas said 4 words. |
| 43.93 | phraseEnd | Ojas said 4 words. |
| 43.93 | pause | 1250 ms after “Ojas said 4 words.” |
| 45.19 | phraseStart | I'm Luno. |
| 45.93 | phraseEnd | I'm Luno. |
| 45.93 | pause | 950 ms after “I'm Luno.” |
| 46.89 | phraseStart | Thank you. |
| 47.63 | phraseEnd | Thank you. |
| 47.63 | hold | 2000 ms after the last word |
| 53.28 | cueEnd | await_merge |
