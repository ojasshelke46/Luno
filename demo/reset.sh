#!/bin/bash
# Resets everything between rehearsals. Touches only what the demo made:
#   - the live Coder's branches and PRs on the Luno repo (never the backup PR)
#   - the calendar event, the reply draft, the PR A comment and the PR B label (through Luno: luno://demo/reset)
#   - the planted notch bug (the bug branch is rebuilt from this checkout)
#   - the rendered speech cache
set -euo pipefail
cd "$(dirname "$0")/.."
cfg() { python3 -c "import json,sys; d=json.load(open('demo/config.json')); v=d
for k in sys.argv[1].split('.'): v=v[k]
print(v)" "$1"; }

owner="$(cfg github.owner)"; luno="$owner/$(cfg github.luno_repo)"; prefix="$(cfg github.coder_branch_prefix)"

echo "Live Coder PRs and branches on $luno:"
for number in $(gh pr list -R "$luno" --state all --limit 50 --json number,headRefName,state \
        --jq ".[] | select(.headRefName | startswith(\"$prefix\")) | select(.state == \"OPEN\") | .number"); do
    gh pr close "$number" -R "$luno" --delete-branch >/dev/null && echo "  closed #$number and deleted its branch"
done
for branch in $(git ls-remote --heads origin "$prefix*" | awk '{print $2}' | sed 's|refs/heads/||'); do
    git push -q origin --delete "$branch" && echo "  deleted $branch"
done

echo "Gmail, Calendar and GitHub (through Luno):"
open "luno://demo/reset" && echo "  asked Luno to remove the event, the draft, the PR A comment and the PR B label"

echo "Planted bug:"
demo/setup.sh bug | sed 's/^/  /'

echo "Caches:"
rm -rf demo/.cache/tts && echo "  speech cache cleared (prewarm renders it again)"
echo "Done. The backup PR stays open on purpose."
