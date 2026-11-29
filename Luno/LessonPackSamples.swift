//
//  LessonPackSamples.swift
//  Luno
//
//  The three lesson packs Luno ships with, written to the lessons folder on
//  first use so people can read and copy the format. Kept as source (not
//  bundle resources) so tests and harnesses load the exact same JSON.
//

enum LessonPackSamples {
    struct Sample {
        let id: String
        let json: String
    }

    static let all: [Sample] = [gitSetup, firstVSCodeProject, googleSheetsBasics]

    static let gitSetup = Sample(id: "set-up-git", json: #"""
    {
      "title": "Set up Git",
      "goal": "Check that Git is installed, tell it who you are, and make your first commit in a new project folder.",
      "keywords": ["git", "github", "version control", "commit", "repository"],
      "steps": [
        {
          "instruction": "Open Terminal. Press Command and Space, type Terminal, and press Return.",
          "targetHint": "Spotlight search, or Applications ▸ Utilities ▸ Terminal",
          "check": "A Terminal window is open and in front, showing a command prompt."
        },
        {
          "instruction": "Check whether Git is installed: type git --version and press Return. If macOS offers to install the command line developer tools, click Install and wait for it to finish, then run the command again.",
          "targetHint": "the Terminal window's prompt",
          "check": "Terminal shows a line starting with \"git version\"."
        },
        {
          "instruction": "Tell Git your name: type git config --global user.name followed by your name in quotes, then press Return.",
          "targetHint": "the Terminal prompt",
          "check": "A git config --global user.name command with a name in quotes has been run, with no error under it."
        },
        {
          "instruction": "Tell Git your email: type git config --global user.email followed by your email in quotes, then press Return. Use the email you use for GitHub, if you have an account.",
          "targetHint": "the Terminal prompt",
          "check": "A git config --global user.email command with an email address has been run, with no error under it."
        },
        {
          "instruction": "Make main the name of the first branch in new projects: type git config --global init.defaultBranch main and press Return.",
          "targetHint": "the Terminal prompt",
          "check": "The command git config --global init.defaultBranch main has been run, with no error under it."
        },
        {
          "instruction": "Make a project folder and go into it: type mkdir ~/hello-git and press Return, then type cd ~/hello-git and press Return.",
          "targetHint": "the Terminal prompt",
          "check": "The prompt now shows the hello-git folder, or cd ~/hello-git ran with no error."
        },
        {
          "instruction": "Turn the folder into a Git repository: type git init and press Return.",
          "targetHint": "the Terminal prompt",
          "check": "Terminal shows \"Initialized empty Git repository\"."
        },
        {
          "instruction": "Create a first file and commit it: type echo \"# Hello Git\" > README.md and press Return, then git add README.md, then git commit -m \"First commit\".",
          "targetHint": "the Terminal prompt",
          "check": "Terminal shows the commit summary, such as \"1 file changed\" or \"First commit\"."
        },
        {
          "instruction": "See your project's history: type git log --oneline and press Return. That line is your first commit.",
          "targetHint": "the Terminal prompt",
          "check": "Terminal shows one commit line containing \"First commit\"."
        }
      ]
    }
    """#)

    static let firstVSCodeProject = Sample(id: "first-vs-code-project", json: #"""
    {
      "title": "Your first VS Code project",
      "goal": "Open a folder as a project in Visual Studio Code, create and save a file, preview it, and open the built-in terminal.",
      "keywords": ["vs code", "vscode", "visual studio code", "code editor", "editor"],
      "steps": [
        {
          "instruction": "Open Visual Studio Code. Press Command and Space, type Visual Studio Code, and press Return.",
          "targetHint": "Spotlight, or Visual Studio Code in the Dock or Applications",
          "check": "A Visual Studio Code window is open and in front."
        },
        {
          "instruction": "Open a folder for your project: choose File ▸ Open Folder, make a new folder called hello-vscode with the New Folder button, select it and click Open.",
          "targetHint": "the File menu, then Open Folder…",
          "check": "VS Code's Explorer sidebar shows a folder named HELLO-VSCODE."
        },
        {
          "instruction": "If VS Code asks whether you trust the authors of the files in this folder, click Yes, I trust the authors.",
          "targetHint": "the Yes, I trust the authors button",
          "check": "No trust dialog is showing and the hello-vscode folder is open."
        },
        {
          "instruction": "Create a file: hover over the folder name in the Explorer, click the New File icon, type README.md and press Return.",
          "targetHint": "the New File icon next to the folder name in the Explorer",
          "check": "A file named README.md is listed in the Explorer and open in an editor tab."
        },
        {
          "instruction": "Write something: type # Hello VS Code on the first line, then a sentence about your project on the next line.",
          "targetHint": "the README.md editor area",
          "check": "The README.md editor contains a line starting with # Hello."
        },
        {
          "instruction": "Save the file with Command S.",
          "targetHint": "the README.md tab",
          "check": "The README.md tab no longer shows the unsaved dot."
        },
        {
          "instruction": "Preview it: press Command, Shift and V to open the Markdown preview.",
          "targetHint": "the Open Preview button at the top right of the editor",
          "check": "A preview tab shows Hello VS Code as a large heading."
        },
        {
          "instruction": "Open the built-in terminal: choose Terminal ▸ New Terminal.",
          "targetHint": "the Terminal menu, then New Terminal",
          "check": "A terminal panel is open at the bottom of the VS Code window."
        }
      ]
    }
    """#)

    static let googleSheetsBasics = Sample(id: "google-sheets-basics", json: #"""
    {
      "title": "Google Sheets basics",
      "goal": "Make a small budget sheet: name it, enter data, add a total with a formula, format the header, freeze it and make a chart.",
      "keywords": ["google sheets", "sheets", "spreadsheet", "excel", "formula", "budget"],
      "steps": [
        {
          "instruction": "Make a new spreadsheet: click your browser's address bar, type sheets.new and press Return. Sign in to Google if it asks.",
          "targetHint": "the browser's address bar",
          "check": "A blank Google Sheets spreadsheet is open, titled Untitled spreadsheet."
        },
        {
          "instruction": "Name it: click Untitled spreadsheet at the top left, type Budget and press Return.",
          "targetHint": "the Untitled spreadsheet title at the top left",
          "check": "The spreadsheet title at the top left reads Budget."
        },
        {
          "instruction": "Add headers: click cell A1 and type Item, press Tab, type Cost and press Return.",
          "targetHint": "cell A1",
          "check": "Cell A1 says Item and cell B1 says Cost."
        },
        {
          "instruction": "Add three things you spend money on in A2 to A4, with what each costs in B2 to B4.",
          "targetHint": "cell A2",
          "check": "Rows 2, 3 and 4 have an item in column A and a number in column B."
        },
        {
          "instruction": "Total it: click cell B5, type =SUM(B2:B4) and press Return.",
          "targetHint": "cell B5",
          "check": "Cell B5 shows a number that is the total of B2 to B4."
        },
        {
          "instruction": "Make the headers bold: click the row number 1 to select the row, then press Command B.",
          "targetHint": "the row number 1 at the left edge of the grid",
          "check": "Item and Cost in row 1 are bold."
        },
        {
          "instruction": "Keep the headers visible while you scroll: choose View ▸ Freeze ▸ 1 row.",
          "targetHint": "the View menu in the Sheets menu bar",
          "check": "A thick grey line is under row 1, showing it is frozen."
        },
        {
          "instruction": "Make a chart: select A1 to B4 by dragging over them, then choose Insert ▸ Chart.",
          "targetHint": "the Insert menu in the Sheets menu bar",
          "check": "A chart is on the sheet and the Chart editor panel is open on the right."
        }
      ]
    }
    """#)
}
