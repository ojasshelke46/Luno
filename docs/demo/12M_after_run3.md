# Demo Day rehearsal (harness)

- When: 2026-12-11T22:55:40Z
- Mode: rehearse (silent stand-ins of each phrase's length instead of Sarvam audio)
- Total: 4:28 (target 4:29)
- Frames: 32138. Hitches over 16.7 ms: 55, over 33 ms: 0, over 50 ms: 0

## Beats

| Beat | Length | Budget | Hitches >16.7 / >50 ms | Errors |
|---|---|---|---|---|
| wake | 23.9 s | 30.0 s | 2 / 0 |  |
| screen | 25.0 s | 34.0 s | 1 / 0 |  |
| inbox | 30.0 s | 47.0 s | 7 / 0 |  |
| calendar_github | 22.9 s | 35.0 s | 3 / 0 |  |
| roast | 21.1 s | 27.0 s | 0 / 0 |  |
| agents | 27.8 s | 39.0 s | 4 / 0 |  |
| diagram | 26.8 s | 49.0 s | 14 / 0 |  |
| students | 22.8 s | 30.0 s | 15 / 0 |  |
| report | 5.9 s | 12.0 s | 0 / 0 |  |
| ending | 53.3 s | 100.0 s | 9 / 0 |  |

## Lines that started before their visual settled

None.

## Lines cut off

None.

## Hitches

| Beat | >16.7 ms | >33 ms | >50 ms |
|---|---|---|---|
| wake | 2 | 0 | 0 |
| screen | 1 | 0 | 0 |
| inbox | 7 | 0 | 0 |
| calendar_github | 3 | 0 | 0 |
| roast | 0 | 0 | 0 |
| agents | 4 | 0 | 0 |
| diagram | 14 | 0 | 0 |
| students | 15 | 0 | 0 |
| report | 0 | 0 | 0 |
| ending | 9 | 0 | 0 |

**Worst 10**

| t (s) | ms | Beat | Steps running | Main-thread work |
|---|---|---|---|---|
| 184.7 | 31 | students | open_space |  |
| 139.7 | 30 | agents | agents_start |  |
| 156.9 | 29 | diagram |  |  |
| 157.3 | 28 | diagram |  |  |
| 192.9 | 23 | students | find_text |  |
| 66.3 | 23 | inbox |  |  |
| 180.7 | 22 | diagram | diagram_spin |  |
| 201.4 | 22 | students | quiz_show |  |
| 0.0 | 22 | wake | blob_drop, coder_start_silently |  |
| 194.7 | 22 | students |  |  |

**Top causes**

| Cause | Hitches | Worst ms |
|---|---|---|
| SwiftUI/AppKit (unattributed) | 36 | 29 |
| during diagram_node | 5 | 18 |
| during quiz_show | 3 | 22 |
| during find_text | 2 | 23 |
| during diagram_spin | 2 | 22 |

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
| 0.36 | cueEnd | blob_drop |
| 0.67 | cueStart | blob_blink |
| 0.68 | cueEnd | blob_blink |
| 0.97 | cueStart | blob_blink |
| 0.98 | cueEnd | blob_blink |
| 1.27 | cueStart | blob_look |
| 1.28 | cueEnd | blob_look |
| 1.50 | phraseStart | Oh. |
| 2.10 | phraseEnd | Oh. |
| 2.10 | pause | 950 ms after “Oh.” |
| 3.05 | phraseStart | An audience. |
| 3.79 | phraseEnd | An audience. |
| 3.79 | pause | 350 ms after “An audience.” |
| 4.15 | phraseStart | Hi everyone, I'm Luno. |
| 5.63 | phraseEnd | Hi everyone, I'm Luno. |
| 5.63 | pause | 1050 ms after “veryone, I'm Luno.” |
| 6.68 | phraseStart | I live on Ojas's Mac. |
| 8.55 | phraseEnd | I live on Ojas's Mac. |
| 8.55 | pause | 350 ms after “ive on Ojas's Mac.” |
| 8.90 | phraseStart | I can see his screen, hear him and use his apps. |
| 12.98 | phraseEnd | I can see his screen, hear him and use his apps. |
| 12.98 | pause | 350 ms after “ and use his apps.” |
| 13.33 | phraseStart | He just asked what I can do. |
| 15.92 | phraseEnd | He just asked what I can do. |
| 15.92 | pause | 350 ms after “ked what I can do.” |
| 16.28 | phraseStart | It's easier to show you, so Ojas, hands off the keyboard. |
| 19.70 | cueStart | blob_look |
| 19.70 | cueEnd | blob_look |
| 20.36 | phraseEnd | It's easier to show you, so Ojas, hands off the keyboard. |
| 23.87 | hold | 3515 ms (min 1800, max 3500) |

### screen (budget 34.0 s)

| t (s) | What | Detail |
|---|---|---|
| 0.00 | cueStart | open_space |
| 0.51 | cueEnd | open_space |
| 1.02 | gateWait | 1018 ms for open_space (line 0) |
| 1.02 | phraseStart | Let's start with what's already on screen. |
| 3.61 | phraseEnd | Let's start with what's already on screen. |
| 3.61 | pause | 350 ms after “already on screen.” |
| 3.96 | phraseStart | That red wall in the terminal is Ojas's backend crashing. |
| 4.26 | cueStart | find_text |
| 4.84 | cueEnd | find_text |
| 7.68 | phraseEnd | That red wall in the terminal is Ojas's backend crashing. |
| 7.68 | pause | 350 ms after “ backend crashing.” |
| 8.03 | phraseStart | It's a nil pointer, right here on line 28: |
| 10.06 | cueStart | find_text |
| 10.41 | cueStart | circle_found |
| 10.43 | cueEnd | circle_found |
| 10.64 | cueEnd | find_text |
| 11.37 | phraseEnd | It's a nil pointer, right here on line 28: |
| 11.37 | pause | 250 ms after “t here on line 28:” |
| 11.62 | phraseStart | he reads the user before checking it exists. |
| 14.59 | phraseEnd | he reads the user before checking it exists. |
| 14.59 | pause | 350 ms after “hecking it exists.” |
| 14.94 | phraseStart | The fix is in his clipboard. |
| 16.15 | cueStart | copy_fix |
| 16.16 | cueEnd | copy_fix |
| 17.17 | phraseEnd | The fix is in his clipboard. |
| 17.17 | pause | 750 ms after “ in his clipboard.” |
| 17.92 | phraseStart | That's the whole idea behind me. |
| 20.15 | phraseEnd | That's the whole idea behind me. |
| 20.15 | pause | 350 ms after “le idea behind me.” |
| 20.51 | phraseStart | You don't explain your screen to me, I just look at it. |
| 24.96 | phraseEnd | You don't explain your screen to me, I just look at it. |

### inbox (budget 47.0 s)

| t (s) | What | Detail |
|---|---|---|
| 0.00 | cueStart | open_space |
| 0.51 | cueEnd | open_space |
| 1.32 | gateWait | 1316 ms for open_space (line 0) |
| 1.32 | phraseStart | Now the boring stuff founders drown in. |
| 3.91 | phraseEnd | Now the boring stuff founders drown in. |
| 3.91 | pause | 350 ms after “founders drown in.” |
| 4.26 | phraseStart | I'm plugged into his Gmail, Calendar, GitHub, Notion and Slack through Composio. |
| 8.71 | phraseEnd | I'm plugged into his Gmail, Calendar, GitHub, Notion and Slack through Composio. |
| 8.71 | pause | 350 ms after “ through Composio.” |
| 9.06 | phraseStart | He has a lot of unread emails and three of them matter: |
| 12.91 | cueStart | email_card |
| 12.92 | cueEnd | email_card |
| 13.51 | phraseEnd | He has a lot of unread emails and three of them matter: |
| 13.51 | pause | 250 ms after “ee of them matter:” |
| 13.76 | phraseStart | someone asking for the deck, |
| 15.33 | cueStart | email_card |
| 15.35 | cueEnd | email_card |
| 15.62 | phraseEnd | someone asking for the deck, |
| 15.62 | pause | 200 ms after “king for the deck,” |
| 15.83 | phraseStart | a hackathon deadline on Sunday, |
| 17.32 | cueStart | email_card |
| 17.33 | cueEnd | email_card |
| 17.68 | phraseEnd | a hackathon deadline on Sunday, |
| 17.68 | pause | 200 ms after “eadline on Sunday,” |
| 17.89 | phraseStart | and his mom asking if he's eaten. |
| 19.93 | cueStart | open_space |
| 20.44 | cueEnd | open_space |
| 20.48 | phraseEnd | and his mom asking if he's eaten. |
| 20.48 | pause | 650 ms after “ing if he's eaten.” |
| 21.13 | phraseStart | I've drafted a reply with the deck attached, in Ojas's tone. |
| 21.74 | cueStart | clear_cards |
| 21.75 | cueEnd | clear_cards |
| 25.21 | phraseEnd | I've drafted a reply with the deck attached, in Ojas's tone. |
| 25.21 | pause | 350 ms after “d, in Ojas's tone.” |
| 25.56 | phraseStart | It's sitting in drafts, because I never send anything without his yes. |
| 30.01 | phraseEnd | It's sitting in drafts, because I never send anything without his yes. |

### calendar_github (budget 35.0 s)

| t (s) | What | Detail |
|---|---|---|
| 0.00 | phraseStart | The deadline's on Sunday, |
| 0.00 | cueStart | create_event |
| 0.30 | cueEnd | create_event |
| 0.99 | cueStart | open_space |
| 1.49 | phraseEnd | The deadline's on Sunday, |
| 1.49 | pause | 150 ms after “dline's on Sunday,” |
| 1.51 | cueEnd | open_space |
| 2.11 | gateWait | 465 ms for open_space (“so I've blocked Saturday”) |
| 2.11 | phraseStart | so I've blocked Saturday, ten to two, to work on it. |
| 6.19 | phraseEnd | so I've blocked Saturday, ten to two, to work on it. |
| 6.19 | pause | 350 ms after “wo, to work on it.” |
| 6.54 | phraseStart | Two PRs are waiting for his review. |
| 8.47 | cueStart | open_space |
| 8.97 | cueEnd | open_space |
| 9.14 | phraseEnd | Two PRs are waiting for his review. |
| 9.14 | pause | 350 ms after “ng for his review.” |
| 9.68 | gateWait | 189 ms for open_space (“One touches the auth mid”) |
| 9.68 | phraseStart | One touches the auth middleware and is missing a token expiry check, so I left a comment on the exact line. |
| 15.35 | cueStart | pr_comment |
| 15.65 | cueEnd | pr_comment |
| 16.93 | cueStart | open_space |
| 17.44 | cueEnd | open_space |
| 17.46 | phraseEnd | One touches the auth middleware and is missing a token expiry check, so I left a comment on the exact line. |
| 17.46 | pause | 550 ms after “on the exact line.” |
| 18.05 | gateWait | 42 ms for open_space (“The other one's clean, a”) |
| 18.05 | phraseStart | The other one's clean, and I've marked it ready for him to approve. |
| 20.27 | cueStart | pr_label |
| 20.58 | cueEnd | pr_label |
| 22.87 | phraseEnd | The other one's clean, and I've marked it ready for him to approve. |

### roast (budget 27.0 s)

| t (s) | What | Detail |
|---|---|---|
| 0.00 | cueStart | open_space |
| 0.00 | cueStart | music_duck |
| 0.00 | cueEnd | music_duck |
| 0.50 | cueEnd | open_space |
| 1.31 | gateWait | 1312 ms for open_space (line 0) |
| 1.31 | phraseStart | Quick side note. |
| 2.42 | phraseEnd | Quick side note. |
| 2.42 | pause | 350 ms after “Quick side note.” |
| 2.78 | phraseStart | While I was in GitHub I read Ojas's commit history. |
| 6.49 | phraseEnd | While I was in GitHub I read Ojas's commit history. |
| 6.49 | pause | 750 ms after “'s commit history.” |
| 7.24 | phraseStart | 'fix'. |
| 7.29 | cueStart | commit_drift |
| 7.80 | cueEnd | commit_drift |
| 7.84 | phraseEnd | 'fix'. |
| 7.84 | pause | 650 ms after “'fix'.” |
| 8.49 | phraseStart | 'fix again'. |
| 9.24 | phraseEnd | 'fix again'. |
| 9.24 | pause | 650 ms after “'fix again'.” |
| 9.89 | phraseStart | 'final fix'. |
| 10.65 | phraseEnd | 'final fix'. |
| 10.65 | pause | 850 ms after “'final fix'.” |
| 11.50 | phraseStart | 'please work'. |
| 12.01 | cueStart | blob_shake |
| 12.25 | phraseEnd | 'please work'. |
| 12.25 | pause | 1250 ms after “'please work'.” |
| 12.69 | cueEnd | blob_shake |
| 13.50 | phraseStart | And at 3 am, |
| 14.99 | phraseEnd | And at 3 am, |
| 14.99 | pause | 500 ms after “And at 3 am,” |
| 15.49 | phraseStart | just 'why'. |
| 16.02 | cueStart | rimshot |
| 16.03 | cueEnd | rimshot |
| 16.24 | phraseEnd | just 'why'. |
| 16.24 | pause | 1550 ms after “just 'why'.” |
| 16.67 | cueStart | music_restore |
| 16.67 | cueEnd | music_restore |
| 17.79 | phraseStart | Judges, this is what being a founder looks like. |
| 21.12 | phraseEnd | Judges, this is what being a founder looks like. |

### agents (budget 39.0 s)

| t (s) | What | Detail |
|---|---|---|
| 0.00 | phraseStart | Okay, something bigger. |
| 1.11 | phraseEnd | Okay, something bigger. |
| 1.11 | pause | 350 ms after “ something bigger.” |
| 1.47 | phraseStart | Ojas is building an AI hospital system, so he needs to understand the market. |
| 6.65 | phraseEnd | Ojas is building an AI hospital system, so he needs to understand the market. |
| 6.65 | pause | 350 ms after “rstand the market.” |
| 7.01 | phraseStart | That's too much for one of me, so I'm calling my team. |
| 10.73 | cueStart | blob_split |
| 11.36 | cueEnd | blob_split |
| 11.45 | phraseEnd | That's too much for one of me, so I'm calling my team. |
| 11.45 | pause | 350 ms after “m calling my team.” |
| 11.62 | cueStart | agents_start |
| 11.72 | cueStart | loop_start |
| 11.74 | cueEnd | loop_start |
| 11.87 | gateWait | 62 ms for blob_split (“Research is reading repo”) |
| 11.87 | phraseStart | Research is reading reports on hospital software in India right now. |
| 11.93 | cueEnd | agents_start |
| 12.23 | cueStart | coder_exit |
| 14.86 | cueEnd | coder_exit |
| 15.95 | phraseEnd | Research is reading reports on hospital software in India right now. |
| 15.95 | pause | 350 ms after “n India right now.” |
| 16.31 | phraseStart | Writer is turning it into notes in his Notion as it goes, with sources. |
| 21.49 | phraseEnd | Writer is turning it into notes in his Notion as it goes, with sources. |
| 21.49 | pause | 500 ms between lines |
| 21.99 | pause | 300 ms before line 1 |
| 21.99 | cueStart | blob_look |
| 21.99 | cueEnd | blob_look |
| 22.30 | phraseStart | And Coder... |
| 23.04 | phraseEnd | And Coder... |
| 23.04 | pause | 700 ms after “And Coder...” |
| 23.75 | phraseStart | I'll tell you what Coder is up to at the end. |
| 27.83 | phraseEnd | I'll tell you what Coder is up to at the end. |

### diagram (budget 49.0 s)

| t (s) | What | Detail |
|---|---|---|
| 0.00 | cueStart | diagram_show |
| 0.00 | cueEnd | diagram_show |
| 0.82 | gateWait | 823 ms for diagram_show (line 0) |
| 0.82 | phraseStart | While they work, here's something I'm proud of. |
| 3.79 | phraseEnd | While they work, here's something I'm proud of. |
| 3.79 | pause | 350 ms after “hing I'm proud of.” |
| 4.14 | phraseStart | Ask me how anything works and I'll build it for you in 3D. |
| 8.97 | phraseEnd | Ask me how anything works and I'll build it for you in 3D. |
| 8.97 | pause | 350 ms after “ it for you in 3D.” |
| 9.32 | phraseStart | This is me. |
| 10.44 | phraseEnd | This is me. |
| 10.44 | pause | 750 ms after “This is me.” |
| 11.19 | phraseStart | Your voice |
| 11.57 | cueStart | diagram_node |
| 11.93 | phraseEnd | Your voice |
| 11.93 | pause | 200 ms after “Your voice” |
| 11.96 | cueEnd | diagram_node |
| 12.22 | gateWait | 84 ms for diagram_node (“goes through Sarvam,”) |
| 12.22 | phraseStart | goes through Sarvam, |
| 12.87 | cueStart | diagram_node |
| 13.27 | cueEnd | diagram_node |
| 13.33 | phraseEnd | goes through Sarvam, |
| 13.33 | pause | 300 ms after “es through Sarvam,” |
| 13.63 | phraseStart | my brain makes a plan, |
| 13.87 | cueStart | diagram_node |
| 14.26 | cueEnd | diagram_node |
| 15.05 | cueStart | diagram_node |
| 15.44 | cueEnd | diagram_node |
| 15.49 | phraseEnd | my brain makes a plan, |
| 15.49 | pause | 300 ms after “rain makes a plan,” |
| 15.79 | phraseStart | the agents fan out to your apps, |
| 16.10 | cueStart | diagram_node |
| 16.49 | cueEnd | diagram_node |
| 18.39 | phraseEnd | the agents fan out to your apps, |
| 18.39 | pause | 300 ms after “ out to your apps,” |
| 18.69 | phraseStart | and everything comes back to your screen. |
| 20.62 | cueStart | diagram_node |
| 21.02 | cueEnd | diagram_node |
| 21.12 | cueStart | diagram_arrows |
| 21.29 | phraseEnd | and everything comes back to your screen. |
| 21.29 | pause | 350 ms after “ck to your screen.” |
| 22.24 | cueEnd | diagram_arrows |
| 22.65 | gateWait | 1016 ms for diagram_node, diagram_arrows (“You can grab it and turn”) |
| 22.65 | phraseStart | You can grab it and turn it around however you want. |
| 23.23 | cueStart | diagram_spin |
| 25.61 | cueEnd | diagram_spin |
| 26.73 | phraseEnd | You can grab it and turn it around however you want. |

### students (budget 30.0 s)

| t (s) | What | Detail |
|---|---|---|
| 0.00 | cueStart | diagram_hide |
| 0.01 | cueEnd | diagram_hide |
| 0.01 | cueStart | open_space |
| 0.52 | cueEnd | open_space |
| 1.32 | gateWait | 1319 ms for open_space (line 0) |
| 1.32 | phraseStart | I'm not just for founders. |
| 3.18 | phraseEnd | I'm not just for founders. |
| 3.18 | pause | 350 ms after “just for founders.” |
| 3.53 | phraseStart | If you're a student, open any lecture PDF and ask me. |
| 7.61 | phraseEnd | If you're a student, open any lecture PDF and ask me. |
| 7.61 | pause | 350 ms after “re PDF and ask me.” |
| 7.96 | phraseStart | I'll point at the exact line that matters, explain it in English, Hindi or Kannada. |
| 8.26 | cueStart | find_text |
| 8.84 | cueEnd | find_text |
| 10.01 | cueStart | underline_found |
| 10.03 | cueEnd | underline_found |
| 13.52 | phraseEnd | I'll point at the exact line that matters, explain it in English, Hindi or Kannada. |
| 13.52 | pause | 500 ms between lines |
| 14.02 | pause | 200 ms before line 1 |
| 14.23 | phraseStart | ನಮಸ್ಕಾರ, ಎಕ್ಸಾಮ್‌ಗೆ ನಾನು ಹೆಲ್ಪ್ ಮಾಡ್ತೀನಿ. |
| 16.08 | phraseEnd | ನಮಸ್ಕಾರ, ಎಕ್ಸಾಮ್‌ಗೆ ನಾನು ಹೆಲ್ಪ್ ಮಾಡ್ತೀನಿ. |
| 16.08 | pause | 200 ms after line 1 |
| 16.28 | pause | 500 ms between lines |
| 16.79 | cueStart | quiz_show |
| 18.30 | cueEnd | quiz_show |
| 18.71 | gateWait | 1923 ms for quiz_show (line 2) |
| 18.71 | phraseStart | Then I'll turn the chapter into a quiz the night before. |
| 22.80 | phraseEnd | Then I'll turn the chapter into a quiz the night before. |

### report (budget 12.0 s)

| t (s) | What | Detail |
|---|---|---|
| 0.00 | cueStart | quiz_hide |
| 0.00 | cueEnd | quiz_hide |
| 0.00 | cueStart | writer_return |
| 0.31 | cueStart | loop_stop |
| 0.32 | cueEnd | loop_stop |
| 0.41 | cueStart | open_space |
| 0.89 | cueEnd | writer_return |
| 0.91 | cueEnd | open_space |
| 1.51 | cueStart | scroll_slowly |
| 1.70 | gateWait | 1702 ms for writer_return (line 0) |
| 1.70 | phraseStart | Writer's still going, but here's what it has so far. |
| 2.01 | cueEnd | scroll_slowly |
| 5.41 | phraseEnd | Writer's still going, but here's what it has so far. |
| 5.41 | pause | 400 ms after line 0 |

### ending (budget 100.0 s)

| t (s) | What | Detail |
|---|---|---|
| 0.00 | pause | 1000 ms before line 0 |
| 0.00 | cueStart | music_fade_out |
| 0.00 | cueEnd | music_fade_out |
| 0.60 | cueStart | coder_return |
| 2.15 | cueEnd | coder_return |
| 2.21 | cueStart | coder_badge |
| 2.22 | cueEnd | coder_badge |
| 2.41 | cueStart | open_space |
| 2.91 | cueEnd | open_space |
| 2.96 | gateWait | 1962 ms for coder_return (line 0) |
| 2.96 | phraseStart | Okay, Coder. |
| 3.71 | phraseEnd | Okay, Coder. |
| 3.71 | pause | 1050 ms after “Okay, Coder.” |
| 4.76 | phraseStart | My notch animation stutters when three agents launch at once. |
| 8.47 | phraseEnd | My notch animation stutters when three agents launch at once. |
| 8.47 | pause | 850 ms after “ts launch at once.” |
| 9.32 | phraseStart | Coder's live fix didn't land in time today, so here's the pull request it opened when we rehearsed: |
| 15.99 | phraseEnd | Coder's live fix didn't land in time today, so here's the pull request it opened when we rehearsed: |
| 15.99 | pause | 250 ms after “when we rehearsed:” |
| 16.24 | phraseStart | same bug, same fix. |
| 17.72 | phraseEnd | same bug, same fix. |
| 17.72 | pause | 1250 ms after “ame bug, same fix.” |
| 18.97 | phraseStart | But I don't merge into main without a human. |
| 22.31 | phraseEnd | But I don't merge into main without a human. |
| 22.31 | pause | 1050 ms after “n without a human.” |
| 23.36 | phraseStart | Ojas, this is your one job today. |
| 25.29 | cueStart | await_merge |
| 25.95 | phraseEnd | Ojas, this is your one job today. |
| 30.60 | phraseStart | In four minutes I sorted a lot of emails, drafted a reply, blocked his calendar, reviewed two PRs, researched a market, built you a 3D diagram and fixed myself. |
| 41.35 | phraseEnd | In four minutes I sorted a lot of emails, drafted a reply, blocked his calendar, reviewed two PRs, researched a market, built you a 3D diagram and fixed myself. |
| 41.35 | pause | 1050 ms after “ and fixed myself.” |
| 42.41 | phraseStart | Ojas said 4 words. |
| 43.90 | phraseEnd | Ojas said 4 words. |
| 43.90 | pause | 1250 ms after “Ojas said 4 words.” |
| 45.16 | phraseStart | I'm Luno. |
| 45.90 | phraseEnd | I'm Luno. |
| 45.90 | pause | 950 ms after “I'm Luno.” |
| 46.86 | phraseStart | Thank you. |
| 47.60 | phraseEnd | Thank you. |
| 47.60 | hold | 2000 ms after the last word |
| 53.25 | cueEnd | await_merge |
