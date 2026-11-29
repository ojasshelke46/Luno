# Lesson packs

A lesson pack is a JSON file that Luno can walk someone through, one checked step at a time.

## Where packs live

Packs live in `~/Library/Application Support/Luno/lessons/`. To open the folder, click **Open folder** in the Lessons section of the menu bar panel.

Luno writes its three sample packs there the first time it runs. If you edit a sample, Luno keeps your edits and never overwrites them. To get the original back, delete the file and Luno will write it again.

## Format

```json
{
  "title": "Set up Git",
  "goal": "Check that Git is installed, tell it who you are, and make your first commit.",
  "keywords": ["git", "version control"],
  "steps": [
    {
      "instruction": "Open Terminal. Press Command and Space, type Terminal, and press Return.",
      "targetHint": "Spotlight search, or Applications ▸ Utilities ▸ Terminal",
      "check": "A Terminal window is open and in front, showing a command prompt."
    }
  ]
}
```

| Field | Required | What it's for |
| --- | --- | --- |
| `title` | yes | Shown in the panel and on the exported guide. Also used to find the pack when someone says "walk me through …". |
| `goal` | yes | One sentence. Luno uses it as context and puts it on the guide's cover. |
| `keywords` | no | More words that should find this pack, for example `["sheets", "spreadsheet"]`. |
| `steps[].instruction` | yes | One action the user does. Put exact text to type in the instruction. Luno says it in its own words and points at the control. |
| `steps[].targetHint` | no | Where the control is ("the Insert menu", "cell A1"). This helps Luno point at the right control. |
| `steps[].check` | yes | What the screen shows once the step is done. It must be visible in a screenshot, like "Terminal shows 'Initialized empty Git repository'". "The user understands branches" won't work as a check. |

A pack can have at most 40 steps. A file that doesn't load is listed in the panel with the reason.

## How a walkthrough runs

1. **Start.** Use **Start** in the panel, or hold Control + Option and say "walk me through setting up Git" (or "Git sikhao"). If no pack matches the request, the brain plans the steps itself from what is on screen.
2. **Show a step.** Each step is shown like a normal answer: Luno points, draws if it helps and speaks. If there is something to type, a card shows it.
3. **Check the step.** Luno takes a fresh screenshot and asks the fast lane whether the step is done. It checks right away, then about a second after each click or key press, and every few seconds if nothing happens.
4. **Advance or rephrase.**
   - When the step is done, Luno moves on.
   - If the user tried something and it isn't done, Luno explains it differently, at most 3 times per step.
5. **Commands.** Hold Control + Option and say:
   - **"next"** (or "ho gaya")
   - **"back"** (or "peeche")
   - **"stop"** (or "band karo")
   - **"repeat"** (or "phir se")
   - **"save guide"**

   Any other question is answered as part of the current step.
6. **Save the guide.** After the walkthrough, say **"save guide"** or click **Save guide** in the panel. Luno writes `~/Documents/Luno Guides/<title> <date>/` with a PDF (a cover page, then one page per step) and a self-contained HTML file. Each step shows the screenshot with an arrow to the control and the instruction.
