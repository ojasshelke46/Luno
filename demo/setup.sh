#!/bin/bash
# Demo Day one-time setup: everything the demo touches, made fresh so the
# demo never depends on real mess. Safe to re-run: each step skips what
# already exists. The parts that need Composio (Gmail check, Notion page) and
# the Mac stage live in the app: menu bar icon → right-click → Demo Day.
#
#   demo/setup.sh            all steps
#   demo/setup.sh github     only the demo GitHub repo and its two PRs
#   demo/setup.sh bug        only the planted notch bug branch
#   demo/setup.sh terminal   only the red panic in Terminal
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$(pwd)"
only="${1:-all}"

bold() { printf '\033[1m%s\033[0m\n' "$*"; }
ok() { printf '  \033[32m✓\033[0m %s\n' "$*"; }
todo() { printf '  \033[33m•\033[0m %s\n' "$*"; }
fail() { printf '  \033[31m✗\033[0m %s\n' "$*"; }

if [[ ! -f demo/config.json ]]; then
    cp demo/config.example.json demo/config.json
    ok "made demo/config.json from the example (git-ignored)"
fi
cfg() { python3 -c "import json,sys; d=json.load(open('$ROOT/demo/config.json')); v=d
for k in sys.argv[1].split('.'): v=v[k]
print(v)" "$1"; }
set_cfg() { python3 - "$1" "$2" "$ROOT/demo/config.json" <<'PY'
import json, sys
path, value, file = sys.argv[1].split('.'), sys.argv[2], sys.argv[3]
data = json.load(open(file))
node = data
for key in path[:-1]: node = node.setdefault(key, {})
node[path[-1]] = int(value) if value.isdigit() else value
json.dump(data, open(file, 'w'), indent=2, ensure_ascii=False)
PY
}

bold "Config"
missing="$(grep -c FILL_ME demo/config.json || true)"
if [[ "$missing" != "0" ]]; then todo "$missing value(s) still say FILL_ME in demo/config.json (your Gmail, the three senders, the Notion parent page)"; else ok "every value filled"; fi

# 1. The crashing Go server, red panic left on screen in its own Terminal window.
if [[ "$only" == all || "$only" == terminal ]]; then
    bold "1. crashy_api"
    (cd demo/fixtures/crashy_api && go vet . >/dev/null) && ok "builds and vets"
    osascript -e "tell application \"Terminal\"
        activate
        set demoWindow to do script \"'$ROOT/demo/fixtures/crashy_api/crash.sh'\"
        set custom title of front window to \"crashy_api\"
    end tell" >/dev/null && ok "Terminal window shows the panic"
fi

# 2. The demo GitHub repo (private): late-night history, PR A with the missing expiry check, PR B clean.
if [[ "$only" == all || "$only" == github ]]; then
    bold "2. Demo GitHub repo"
    owner="$(cfg github.owner)"; repo="$(cfg github.demo_repo)"; slug="$owner/$repo"
    if gh repo view "$slug" >/dev/null 2>&1; then
        ok "$slug exists"
    else
        mkdir -p demo/.work
        rm -rf demo/.work/demo-repo
        mkdir demo/.work/demo-repo
        cp demo/fixtures/crashy_api/main.go demo/fixtures/crashy_api/go.mod demo/fixtures/crashy_api/.gitignore demo/.work/demo-repo/
        cd demo/.work/demo-repo
        git init -q -b main
        night="$(date -v-1d +%Y-%m-%d)"; today="$(date +%Y-%m-%d)"
        commit() { GIT_AUTHOR_DATE="$1" GIT_COMMITTER_DATE="$1" git commit -qam "$2" 2>/dev/null || GIT_AUTHOR_DATE="$1" GIT_COMMITTER_DATE="$1" git commit -qm "$2"; }
        git add -A && commit "$night 21:10:00" "Initial user service"
        printf '# crashy_api\n\nA tiny user service.\n' > README.md && git add README.md && commit "$night 23:41:00" "fix"
        printf '\nRun with `go run .` and call `/me`.\n' >> README.md && commit "$today 00:12:00" "fix again"
        sed -i '' 's/listening on :8089/listening on :8089 (dev)/' main.go && commit "$today 01:30:00" "final fix"
        sed -i '' 's/A tiny user service./A tiny user service for the demo./' README.md && commit "$today 02:15:00" "please work"
        sed -i '' 's/(dev)/(dev build)/' main.go && commit "$today 03:07:00" "why"
        gh repo create "$slug" --private --source . --push >/dev/null && ok "created private $slug with the late-night history"
        cd "$ROOT"
    fi
    # A local clone to branch from (kept in demo/.work, git-ignored).
    if [[ ! -d demo/.work/demo-repo/.git ]]; then
        mkdir -p demo/.work
        gh repo clone "$slug" demo/.work/demo-repo -- -q
    fi
    # Each PR is made only if it isn't open already.
    make_pr() { # branch title body change
        local branch="$1" title="$2" body="$3" change="$4" number
        number="$(gh pr list -R "$slug" --head "$branch" --state open --json number --jq '.[0].number // empty')"
        if [[ -z "$number" ]]; then
            (cd demo/.work/demo-repo && git fetch -q origin && git switch -q main && git reset -q --hard origin/main && git switch -q -C "$branch" \
                && eval "$change" && git add -A && git commit -qm "$title" && git push -q -f -u origin "$branch")
            number="$(gh pr create -R "$slug" --base main --head "$branch" --title "$title" --body "$body" | sed 's|.*/||')"
            ok "opened #$number $title"
        else
            ok "#$number $title is open"
        fi
        echo "$number"
    }
    pr_a="$(make_pr add-auth-middleware "$(cfg github.pr_a_title)" "Adds JWT bearer auth in front of /me." \
        "cp '$ROOT/demo/fixtures/pr_a/auth.go' . && sed -i '' 's|http.HandleFunc(\"/me\", meHandler)|http.HandleFunc(\"/me\", requireAuth(meHandler))|' main.go" | tee /dev/stderr | tail -1)"
    pr_b="$(make_pr add-health-check "$(cfg github.pr_b_title)" "GET /healthz reports status and uptime." \
        "cp '$ROOT/demo/fixtures/pr_b/health.go' . && perl -0pi -e 's|http.HandleFunc\\(\"/me\", meHandler\\)|http.HandleFunc(\"/me\", meHandler)\\n\\thttp.HandleFunc(\"/healthz\", healthHandler)|' main.go" | tee /dev/stderr | tail -1)"
    set_cfg github.pr_a_number "$pr_a"
    set_cfg github.pr_b_number "$pr_b"
    gh label create "$(cfg github.ready_label)" --repo "$slug" --color FFD22E --force >/dev/null && ok "label \"$(cfg github.ready_label)\" exists"
    set_cfg github.pr_a_comment_path "auth.go"
    set_cfg github.pr_a_comment_line "$(grep -n 'token accepted' demo/fixtures/pr_a/auth.go | cut -d: -f1)"
    ok "PR A comment goes on auth.go line $(cfg github.pr_a_comment_line)"
fi

# 3. Gmail: real emails only. The app watches for them (Demo Day → Setup).
if [[ "$only" == all ]]; then
    bold "3. Gmail (real emails, sent to you tonight)"
    todo "Ask $(cfg senders.deck.name) to email you asking for the deck (subject containing \"$(cfg senders.deck.subject_contains)\")"
    todo "Ask $(cfg senders.hackathon.name) to email you about the hackathon deadline on Sunday (subject containing \"$(cfg senders.hackathon.subject_contains)\")"
    todo "Ask your mom to email you asking if you've eaten (subject containing \"$(cfg senders.mom.subject_contains)\")"
    todo "Drop the deck you'll attach at demo/fixtures/deck.pdf"
    [[ -f demo/fixtures/deck.pdf ]] && ok "deck.pdf is there"
    todo "Luno ticks each email off as it arrives: menu bar icon → right-click → Demo Day → Setup"

    # 4. The lecture.
    bold "4. Lecture PDF"
    swift demo/tools/make_lecture.swift demo/fixtures/lecture.pdf >/dev/null && ok "demo/fixtures/lecture.pdf"

    # Sounds and music (synthesized here; ElevenLabs may make effect and music files only, never speech).
    bold "Sound"
    swift demo/tools/make_audio.swift demo >/dev/null && ok "$(ls demo/sfx/*.wav | wc -l | tr -d ' ') effects and $(ls demo/music/*.wav | wc -l | tr -d ' ') music files, loudness-matched"

    bold "5. Notion"
    todo "Luno makes the \"$(cfg notion.demo_page_title)\" page under your parent page: Demo Day → Setup"
fi

# 6. The planted bug: this build plus one line, on its own branch. The stage app is built from it.
if [[ "$only" == all || "$only" == bug ]]; then
    bold "6. Planted notch bug"
    branch="$(cfg github.bug_branch)"
    file="Luno/NotchHub/NotchHubController.swift"
    original='        if !running.subtracting(knownRunningJobIDs).isEmpty { model.helperLaunchCount += 1 }'
    if ! grep -qF "$original" "$file"; then fail "the line to plant the bug in has moved; update demo/setup.sh"; exit 1; fi
    base="$(git rev-parse HEAD)"
    rm -rf demo/.work/bug
    git worktree prune
    git worktree add -q --detach demo/.work/bug "$base"
    python3 - demo/.work/bug/"$file" <<'PY'
import sys
path = sys.argv[1]
text = open(path).read()
original = "        if !running.subtracting(knownRunningJobIDs).isEmpty { model.helperLaunchCount += 1 }"
planted = ("        // A big launch gets an extra squish so the mascot feels busy.\n"
           "        if !running.subtracting(knownRunningJobIDs).isEmpty || running.count >= 3 { model.helperLaunchCount += 1 }")
open(path, "w").write(text.replace(original, planted, 1))
PY
    (cd demo/.work/bug && git commit -qam "Give the mascot an extra squish on big launches" && git push -q -f origin HEAD:refs/heads/"$branch")
    line="$(grep -n 'running.count >= 3' demo/.work/bug/"$file" | cut -d: -f1)"
    git worktree remove --force demo/.work/bug
    set_cfg planted_bug.file "$file"
    set_cfg planted_bug.line "$line"
    set_cfg github.luno_base "$branch"
    ok "pushed $branch (this build + the bug at $file:$line). Build the stage app from it: git switch $branch"
fi

bold "Next"
todo "In Luno: right-click the menu bar icon → Demo Day → Setup, then Stage Mode On, then Prewarm."
