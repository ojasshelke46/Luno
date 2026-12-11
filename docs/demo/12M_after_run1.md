# Demo Day rehearsal (harness)

- When: 2026-12-11T22:33:13Z
- Mode: rehearse (silent stand-ins of each phrase's length instead of Sarvam audio)
- Total: 4:28 (target 4:09)
- Frames: 32137. Hitches over 16.7 ms: 44, over 33 ms: 3, over 50 ms: 1

## Beats

| Beat | Length | Budget | Hitches >16.7 / >50 ms | Errors |
|---|---|---|---|---|
| wake | 23.9 s | 30.0 s | 1 / 0 |  |
| screen | 24.9 s | 34.0 s | 0 / 0 |  |
| inbox | 30.0 s | 47.0 s | 3 / 0 |  |
| calendar_github | 22.9 s | 35.0 s | 0 / 0 |  |
| roast | 21.2 s | 27.0 s | 1 / 0 |  |
| agents | 27.9 s | 39.0 s | 2 / 0 |  |
| diagram | 26.8 s | 49.0 s | 31 / 0 |  |
| students | 22.8 s | 30.0 s | 2 / 1 |  |
| report | 5.9 s | 12.0 s | 0 / 0 |  |
| ending | 53.2 s | 100.0 s | 4 / 0 |  |

## Lines that started before their visual settled

None.

## Lines cut off

None.

## Hitches

| Beat | >16.7 ms | >33 ms | >50 ms |
|---|---|---|---|
| wake | 1 | 0 | 0 |
| screen | 0 | 0 | 0 |
| inbox | 3 | 0 | 0 |
| calendar_github | 0 | 0 | 0 |
| roast | 1 | 0 | 0 |
| agents | 2 | 0 | 0 |
| diagram | 31 | 2 | 0 |
| students | 2 | 1 | 1 |
| report | 0 | 0 | 0 |
| ending | 4 | 0 | 0 |

**Worst 10**

| t (s) | ms | Beat | Steps running | Main-thread work |
|---|---|---|---|---|
| 184.7 | 53 | students | open_space |  |
| 177.5 | 37 | diagram | diagram_node |  |
| 156.9 | 34 | diagram |  |  |
| 157.3 | 28 | diagram |  |  |
| 139.7 | 25 | agents | agents_start |  |
| 0.0 | 25 | wake | blob_drop, coder_start_silently |  |
| 180.6 | 24 | diagram | diagram_spin |  |
| 180.6 | 24 | diagram | diagram_spin |  |
| 180.5 | 23 | diagram | diagram_spin |  |
| 180.6 | 23 | diagram | diagram_spin |  |

**Top causes**

| Cause | Hitches | Worst ms |
|---|---|---|
| SwiftUI/AppKit (unattributed) | 17 | 34 |
| during diagram_spin | 10 | 24 |
| during diagram_node | 8 | 37 |
| during await_merge | 3 | 18 |
| during diagram_arrows | 2 | 22 |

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
| 0.68 | cueStart | blob_blink |
| 0.68 | cueEnd | blob_blink |
| 0.98 | cueStart | blob_blink |
| 0.98 | cueEnd | blob_blink |
| 1.27 | cueStart | blob_look |
| 1.28 | cueEnd | blob_look |
| 1.50 | phraseStart | Oh. |
| 2.11 | phraseEnd | Oh. |
| 2.11 | pause | 950 ms after “Oh.” |
| 3.06 | phraseStart | An audience. |
| 3.80 | phraseEnd | An audience. |
| 3.80 | pause | 350 ms after “An audience.” |
| 4.15 | phraseStart | Hi everyone, I'm Luno. |
| 5.64 | phraseEnd | Hi everyone, I'm Luno. |
| 5.64 | pause | 1050 ms after “veryone, I'm Luno.” |
| 6.69 | phraseStart | I live on Ojas's Mac. |
| 8.55 | phraseEnd | I live on Ojas's Mac. |
| 8.55 | pause | 350 ms after “ive on Ojas's Mac.” |
| 8.90 | phraseStart | I can see his screen, hear him and use his apps. |
| 12.98 | phraseEnd | I can see his screen, hear him and use his apps. |
| 12.98 | pause | 350 ms after “ and use his apps.” |
| 13.33 | phraseStart | He just asked what I can do. |
| 15.94 | phraseEnd | He just asked what I can do. |
| 15.94 | pause | 350 ms after “ked what I can do.” |
| 16.29 | phraseStart | It's easier to show you, so Ojas, hands off the keyboard. |
| 19.71 | cueStart | blob_look |
| 19.71 | cueEnd | blob_look |
| 20.38 | phraseEnd | It's easier to show you, so Ojas, hands off the keyboard. |
| 23.88 | hold | 3503 ms (min 1800, max 3500) |

### screen (budget 34.0 s)

| t (s) | What | Detail |
|---|---|---|
| 0.00 | cueStart | open_space |
| 0.51 | cueEnd | open_space |
| 1.02 | gateWait | 1015 ms for open_space (line 0) |
| 1.02 | phraseStart | Let's start with what's already on screen. |
| 3.61 | phraseEnd | Let's start with what's already on screen. |
| 3.61 | pause | 350 ms after “already on screen.” |
| 3.96 | phraseStart | That red wall in the terminal is Ojas's backend crashing. |
| 4.26 | cueStart | find_text |
| 4.84 | cueEnd | find_text |
| 7.67 | phraseEnd | That red wall in the terminal is Ojas's backend crashing. |
| 7.67 | pause | 350 ms after “ backend crashing.” |
| 8.02 | phraseStart | It's a nil pointer, right here on line 28: |
| 10.06 | cueStart | find_text |
| 10.40 | cueStart | circle_found |
| 10.40 | cueEnd | circle_found |
| 10.62 | cueEnd | find_text |
| 11.35 | phraseEnd | It's a nil pointer, right here on line 28: |
| 11.35 | pause | 250 ms after “t here on line 28:” |
| 11.61 | phraseStart | he reads the user before checking it exists. |
| 14.57 | phraseEnd | he reads the user before checking it exists. |
| 14.57 | pause | 350 ms after “hecking it exists.” |
| 14.93 | phraseStart | The fix is in his clipboard. |
| 16.14 | cueStart | copy_fix |
| 16.15 | cueEnd | copy_fix |
| 17.16 | phraseEnd | The fix is in his clipboard. |
| 17.16 | pause | 750 ms after “ in his clipboard.” |
| 17.91 | phraseStart | That's the whole idea behind me. |
| 20.13 | phraseEnd | That's the whole idea behind me. |
| 20.13 | pause | 350 ms after “le idea behind me.” |
| 20.49 | phraseStart | You don't explain your screen to me, I just look at it. |
| 24.93 | phraseEnd | You don't explain your screen to me, I just look at it. |

### inbox (budget 47.0 s)

| t (s) | What | Detail |
|---|---|---|
| 0.00 | cueStart | open_space |
| 0.50 | cueEnd | open_space |
| 1.31 | gateWait | 1310 ms for open_space (line 0) |
| 1.31 | phraseStart | Now the boring stuff founders drown in. |
| 3.91 | phraseEnd | Now the boring stuff founders drown in. |
| 3.91 | pause | 350 ms after “founders drown in.” |
| 4.26 | phraseStart | I'm plugged into his Gmail, Calendar, GitHub, Notion and Slack through Composio. |
| 8.70 | phraseEnd | I'm plugged into his Gmail, Calendar, GitHub, Notion and Slack through Composio. |
| 8.70 | pause | 350 ms after “ through Composio.” |
| 9.05 | phraseStart | He has a lot of unread emails and three of them matter: |
| 12.90 | cueStart | email_card |
| 12.91 | cueEnd | email_card |
| 13.50 | phraseEnd | He has a lot of unread emails and three of them matter: |
| 13.50 | pause | 250 ms after “ee of them matter:” |
| 13.76 | phraseStart | someone asking for the deck, |
| 15.34 | cueStart | email_card |
| 15.35 | cueEnd | email_card |
| 15.61 | phraseEnd | someone asking for the deck, |
| 15.61 | pause | 200 ms after “king for the deck,” |
| 15.82 | phraseStart | a hackathon deadline on Sunday, |
| 17.32 | cueStart | email_card |
| 17.34 | cueEnd | email_card |
| 17.67 | phraseEnd | a hackathon deadline on Sunday, |
| 17.67 | pause | 200 ms after “eadline on Sunday,” |
| 17.88 | phraseStart | and his mom asking if he's eaten. |
| 19.92 | cueStart | open_space |
| 20.42 | cueEnd | open_space |
| 20.47 | phraseEnd | and his mom asking if he's eaten. |
| 20.47 | pause | 650 ms after “ing if he's eaten.” |
| 21.12 | phraseStart | I've drafted a reply with the deck attached, in Ojas's tone. |
| 21.73 | cueStart | clear_cards |
| 21.74 | cueEnd | clear_cards |
| 25.21 | phraseEnd | I've drafted a reply with the deck attached, in Ojas's tone. |
| 25.21 | pause | 350 ms after “d, in Ojas's tone.” |
| 25.56 | phraseStart | It's sitting in drafts, because I never send anything without his yes. |
| 30.01 | phraseEnd | It's sitting in drafts, because I never send anything without his yes. |

### calendar_github (budget 35.0 s)

| t (s) | What | Detail |
|---|---|---|
| 0.00 | phraseStart | The deadline's on Sunday, |
| 0.00 | cueStart | create_event |
| 0.31 | cueEnd | create_event |
| 1.00 | cueStart | open_space |
| 1.49 | phraseEnd | The deadline's on Sunday, |
| 1.49 | pause | 150 ms after “dline's on Sunday,” |
| 1.51 | cueEnd | open_space |
| 2.11 | gateWait | 469 ms for open_space (“so I've blocked Saturday”) |
| 2.11 | phraseStart | so I've blocked Saturday, ten to two, to work on it. |
| 6.20 | phraseEnd | so I've blocked Saturday, ten to two, to work on it. |
| 6.20 | pause | 350 ms after “wo, to work on it.” |
| 6.55 | phraseStart | Two PRs are waiting for his review. |
| 8.47 | cueStart | open_space |
| 8.97 | cueEnd | open_space |
| 9.14 | phraseEnd | Two PRs are waiting for his review. |
| 9.14 | pause | 350 ms after “ng for his review.” |
| 9.69 | gateWait | 193 ms for open_space (“One touches the auth mid”) |
| 9.69 | phraseStart | One touches the auth middleware and is missing a token expiry check, so I left a comment on the exact line. |
| 15.37 | cueStart | pr_comment |
| 15.68 | cueEnd | pr_comment |
| 16.94 | cueStart | open_space |
| 17.44 | cueEnd | open_space |
| 17.47 | phraseEnd | One touches the auth middleware and is missing a token expiry check, so I left a comment on the exact line. |
| 17.47 | pause | 550 ms after “on the exact line.” |
| 18.06 | gateWait | 43 ms for open_space (“The other one's clean, a”) |
| 18.06 | phraseStart | The other one's clean, and I've marked it ready for him to approve. |
| 20.28 | cueStart | pr_label |
| 20.59 | cueEnd | pr_label |
| 22.89 | phraseEnd | The other one's clean, and I've marked it ready for him to approve. |

### roast (budget 27.0 s)

| t (s) | What | Detail |
|---|---|---|
| 0.00 | cueStart | open_space |
| 0.00 | cueStart | music_duck |
| 0.00 | cueEnd | music_duck |
| 0.50 | cueEnd | open_space |
| 1.32 | gateWait | 1324 ms for open_space (line 0) |
| 1.32 | phraseStart | Quick side note. |
| 2.44 | phraseEnd | Quick side note. |
| 2.44 | pause | 350 ms after “Quick side note.” |
| 2.79 | phraseStart | While I was in GitHub I read Ojas's commit history. |
| 6.50 | phraseEnd | While I was in GitHub I read Ojas's commit history. |
| 6.50 | pause | 750 ms after “'s commit history.” |
| 7.25 | phraseStart | 'fix'. |
| 7.31 | cueStart | commit_drift |
| 7.81 | cueEnd | commit_drift |
| 7.86 | phraseEnd | 'fix'. |
| 7.86 | pause | 650 ms after “'fix'.” |
| 8.51 | phraseStart | 'fix again'. |
| 9.25 | phraseEnd | 'fix again'. |
| 9.25 | pause | 650 ms after “'fix again'.” |
| 9.90 | phraseStart | 'final fix'. |
| 10.65 | phraseEnd | 'final fix'. |
| 10.65 | pause | 850 ms after “'final fix'.” |
| 11.50 | phraseStart | 'please work'. |
| 12.02 | cueStart | blob_shake |
| 12.24 | phraseEnd | 'please work'. |
| 12.24 | pause | 1250 ms after “'please work'.” |
| 12.72 | cueEnd | blob_shake |
| 13.50 | phraseStart | And at 3 am, |
| 14.98 | phraseEnd | And at 3 am, |
| 14.98 | pause | 500 ms after “And at 3 am,” |
| 15.48 | phraseStart | just 'why'. |
| 16.01 | cueStart | rimshot |
| 16.03 | cueEnd | rimshot |
| 16.22 | phraseEnd | just 'why'. |
| 16.22 | pause | 1550 ms after “just 'why'.” |
| 16.66 | cueStart | music_restore |
| 16.66 | cueEnd | music_restore |
| 17.78 | phraseStart | Judges, this is what being a founder looks like. |
| 21.12 | phraseEnd | Judges, this is what being a founder looks like. |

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
| 11.38 | cueEnd | blob_split |
| 11.46 | phraseEnd | That's too much for one of me, so I'm calling my team. |
| 11.46 | pause | 350 ms after “m calling my team.” |
| 11.63 | cueStart | agents_start |
| 11.73 | cueStart | loop_start |
| 11.74 | cueEnd | loop_start |
| 11.90 | gateWait | 87 ms for blob_split (“Research is reading repo”) |
| 11.90 | phraseStart | Research is reading reports on hospital software in India right now. |
| 11.93 | cueEnd | agents_start |
| 12.23 | cueStart | coder_exit |
| 14.86 | cueEnd | coder_exit |
| 15.97 | phraseEnd | Research is reading reports on hospital software in India right now. |
| 15.97 | pause | 350 ms after “n India right now.” |
| 16.33 | phraseStart | Writer is turning it into notes in his Notion as it goes, with sources. |
| 21.51 | phraseEnd | Writer is turning it into notes in his Notion as it goes, with sources. |
| 21.51 | pause | 500 ms between lines |
| 22.01 | pause | 300 ms before line 1 |
| 22.01 | cueStart | blob_look |
| 22.02 | cueEnd | blob_look |
| 22.32 | phraseStart | And Coder... |
| 23.07 | phraseEnd | And Coder... |
| 23.07 | pause | 700 ms after “And Coder...” |
| 23.77 | phraseStart | I'll tell you what Coder is up to at the end. |
| 27.85 | phraseEnd | I'll tell you what Coder is up to at the end. |

### diagram (budget 49.0 s)

| t (s) | What | Detail |
|---|---|---|
| 0.00 | cueStart | diagram_show |
| 0.01 | cueEnd | diagram_show |
| 0.82 | gateWait | 816 ms for diagram_show (line 0) |
| 0.82 | phraseStart | While they work, here's something I'm proud of. |
| 3.78 | phraseEnd | While they work, here's something I'm proud of. |
| 3.78 | pause | 350 ms after “hing I'm proud of.” |
| 4.14 | phraseStart | Ask me how anything works and I'll build it for you in 3D. |
| 8.95 | phraseEnd | Ask me how anything works and I'll build it for you in 3D. |
| 8.95 | pause | 350 ms after “ it for you in 3D.” |
| 9.30 | phraseStart | This is me. |
| 10.42 | phraseEnd | This is me. |
| 10.42 | pause | 750 ms after “This is me.” |
| 11.17 | phraseStart | Your voice |
| 11.55 | cueStart | diagram_node |
| 11.92 | phraseEnd | Your voice |
| 11.92 | pause | 200 ms after “Your voice” |
| 11.95 | cueEnd | diagram_node |
| 12.21 | gateWait | 87 ms for diagram_node (“goes through Sarvam,”) |
| 12.21 | phraseStart | goes through Sarvam, |
| 12.87 | cueStart | diagram_node |
| 13.25 | cueEnd | diagram_node |
| 13.32 | phraseEnd | goes through Sarvam, |
| 13.32 | pause | 300 ms after “es through Sarvam,” |
| 13.62 | phraseStart | my brain makes a plan, |
| 13.85 | cueStart | diagram_node |
| 14.25 | cueEnd | diagram_node |
| 15.04 | cueStart | diagram_node |
| 15.44 | cueEnd | diagram_node |
| 15.48 | phraseEnd | my brain makes a plan, |
| 15.48 | pause | 300 ms after “rain makes a plan,” |
| 15.78 | phraseStart | the agents fan out to your apps, |
| 16.10 | cueStart | diagram_node |
| 16.50 | cueEnd | diagram_node |
| 18.39 | phraseEnd | the agents fan out to your apps, |
| 18.39 | pause | 300 ms after “ out to your apps,” |
| 18.69 | phraseStart | and everything comes back to your screen. |
| 20.63 | cueStart | diagram_node |
| 21.02 | cueEnd | diagram_node |
| 21.12 | cueStart | diagram_arrows |
| 21.29 | phraseEnd | and everything comes back to your screen. |
| 21.29 | pause | 350 ms after “ck to your screen.” |
| 22.24 | cueEnd | diagram_arrows |
| 22.66 | gateWait | 1019 ms for diagram_node, diagram_arrows (“You can grab it and turn”) |
| 22.66 | phraseStart | You can grab it and turn it around however you want. |
| 23.24 | cueStart | diagram_spin |
| 25.62 | cueEnd | diagram_spin |
| 26.74 | phraseEnd | You can grab it and turn it around however you want. |

### students (budget 30.0 s)

| t (s) | What | Detail |
|---|---|---|
| 0.00 | cueStart | diagram_hide |
| 0.02 | cueEnd | diagram_hide |
| 0.02 | cueStart | open_space |
| 0.52 | cueEnd | open_space |
| 1.33 | gateWait | 1333 ms for open_space (line 0) |
| 1.33 | phraseStart | I'm not just for founders. |
| 3.19 | phraseEnd | I'm not just for founders. |
| 3.19 | pause | 350 ms after “just for founders.” |
| 3.54 | phraseStart | If you're a student, open any lecture PDF and ask me. |
| 7.62 | phraseEnd | If you're a student, open any lecture PDF and ask me. |
| 7.62 | pause | 350 ms after “re PDF and ask me.” |
| 7.97 | phraseStart | I'll point at the exact line that matters, explain it in English, Hindi or Kannada. |
| 8.28 | cueStart | find_text |
| 8.85 | cueEnd | find_text |
| 10.03 | cueStart | underline_found |
| 10.04 | cueEnd | underline_found |
| 13.53 | phraseEnd | I'll point at the exact line that matters, explain it in English, Hindi or Kannada. |
| 13.53 | pause | 500 ms between lines |
| 14.03 | pause | 200 ms before line 1 |
| 14.23 | phraseStart | ನಮಸ್ಕಾರ, ಎಕ್ಸಾಮ್‌ಗೆ ನಾನು ಹೆಲ್ಪ್ ಮಾಡ್ತೀನಿ. |
| 16.09 | phraseEnd | ನಮಸ್ಕಾರ, ಎಕ್ಸಾಮ್‌ಗೆ ನಾನು ಹೆಲ್ಪ್ ಮಾಡ್ತೀನಿ. |
| 16.09 | pause | 200 ms after line 1 |
| 16.29 | pause | 500 ms between lines |
| 16.79 | cueStart | quiz_show |
| 18.31 | cueEnd | quiz_show |
| 18.73 | gateWait | 1935 ms for quiz_show (line 2) |
| 18.73 | phraseStart | Then I'll turn the chapter into a quiz the night before. |
| 22.81 | phraseEnd | Then I'll turn the chapter into a quiz the night before. |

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
| 1.52 | cueStart | scroll_slowly |
| 1.70 | gateWait | 1695 ms for writer_return (line 0) |
| 1.70 | phraseStart | Writer's still going, but here's what it has so far. |
| 2.02 | cueEnd | scroll_slowly |
| 5.40 | phraseEnd | Writer's still going, but here's what it has so far. |
| 5.40 | pause | 400 ms after line 0 |

### ending (budget 100.0 s)

| t (s) | What | Detail |
|---|---|---|
| 0.00 | pause | 1000 ms before line 0 |
| 0.00 | cueStart | music_fade_out |
| 0.00 | cueEnd | music_fade_out |
| 0.60 | cueStart | coder_return |
| 2.14 | cueEnd | coder_return |
| 2.20 | cueStart | coder_badge |
| 2.22 | cueEnd | coder_badge |
| 2.41 | cueStart | open_space |
| 2.91 | cueEnd | open_space |
| 2.95 | gateWait | 1951 ms for coder_return (line 0) |
| 2.95 | phraseStart | Okay, Coder. |
| 3.70 | phraseEnd | Okay, Coder. |
| 3.70 | pause | 1050 ms after “Okay, Coder.” |
| 4.75 | phraseStart | My notch animation stutters when three agents launch at once. |
| 8.46 | phraseEnd | My notch animation stutters when three agents launch at once. |
| 8.46 | pause | 850 ms after “ts launch at once.” |
| 9.31 | phraseStart | Coder's live fix didn't land in time today, so here's the pull request it opened when we rehearsed: |
| 15.98 | phraseEnd | Coder's live fix didn't land in time today, so here's the pull request it opened when we rehearsed: |
| 15.98 | pause | 250 ms after “when we rehearsed:” |
| 16.23 | phraseStart | same bug, same fix. |
| 17.72 | phraseEnd | same bug, same fix. |
| 17.72 | pause | 1250 ms after “ame bug, same fix.” |
| 18.97 | phraseStart | But I don't merge into main without a human. |
| 22.31 | phraseEnd | But I don't merge into main without a human. |
| 22.31 | pause | 1050 ms after “n without a human.” |
| 23.36 | phraseStart | Ojas, this is your one job today. |
| 25.28 | cueStart | await_merge |
| 25.96 | phraseEnd | Ojas, this is your one job today. |
| 30.60 | phraseStart | In four minutes I sorted a lot of emails, drafted a reply, blocked his calendar, reviewed two PRs, researched a market, built you a 3D diagram and fixed myself. |
| 41.35 | phraseEnd | In four minutes I sorted a lot of emails, drafted a reply, blocked his calendar, reviewed two PRs, researched a market, built you a 3D diagram and fixed myself. |
| 41.35 | pause | 1050 ms after “ and fixed myself.” |
| 42.41 | phraseStart | Ojas said 4 words. |
| 43.89 | phraseEnd | Ojas said 4 words. |
| 43.89 | pause | 1250 ms after “Ojas said 4 words.” |
| 45.14 | phraseStart | I'm Luno. |
| 45.89 | phraseEnd | I'm Luno. |
| 45.89 | pause | 950 ms after “I'm Luno.” |
| 46.84 | phraseStart | Thank you. |
| 47.58 | phraseEnd | Thank you. |
| 47.58 | hold | 2000 ms after the last word |
| 53.22 | cueEnd | await_merge |
