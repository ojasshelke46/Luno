#!/usr/bin/env bash
# Fails if anything that looks like a key or token is in git.
#
#   scripts/check-secrets.sh            scan tracked + staged files (default)
#   scripts/check-secrets.sh --history  also scan every commit's diff
#
# Keys belong in Cloudflare (`npx wrangler secret put`), never in the repo.
# A line that is a deliberate, harmless example can be exempted by adding
# the marker `check-secrets: allow` on the same line.
#
# Runs automatically before each commit via .githooks/pre-commit.

set -uo pipefail

repo_root="$(git rev-parse --show-toplevel)"
cd "$repo_root"

scan_history=false
[[ "${1:-}" == "--history" ]] && scan_history=true

# name|extended regex
patterns=(
  "AWS access key id|(AKIA|ASIA)[0-9A-Z]{16}"
  "AWS secret access key|aws.{0,20}secret.{0,20}[=:][[:space:]]*['\"]?[A-Za-z0-9/+=]{40}"
  "Amazon Bedrock API key (long-term)|ABSK[A-Za-z0-9+/=]{40,}"
  "Amazon Bedrock API key (short-term)|bedrock-api-key-[A-Za-z0-9+/=_-]{20,}"
  "Google API key (Gemini)|AIza[0-9A-Za-z_-]{35}"
  "Google OAuth client secret|GOCSPX-[0-9A-Za-z_-]{20,}"
  "Supabase secret key|sb_secret_[A-Za-z0-9_-]{20,}"
  "Supabase publishable key|sb_publishable_[A-Za-z0-9_-]{20,}"
  "JSON Web Token (e.g. Supabase anon/service key)|eyJ[A-Za-z0-9_-]{10,}\.eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}"
  "Sarvam API subscription key|sk_[a-z0-9]{6,}_[A-Za-z0-9]{16,}"
  "Anthropic API key|sk-ant-[A-Za-z0-9_-]{20,}"
  "OpenAI API key|sk-(proj-)?[A-Za-z0-9_-]{32,}"
  "Cloudflare API token assignment|CLOUDFLARE_API_TOKEN[[:space:]]*[=:][[:space:]]*['\"]?[A-Za-z0-9_-]{30,}"
  "PostHog project key|phc_[A-Za-z0-9]{30,}"
  "Private key block|-----BEGIN ([A-Z]+ )?PRIVATE KEY-----"
  "Slack token|xox[abposr]-[A-Za-z0-9-]{10,}"
  "GitHub token|gh[pousr]_[A-Za-z0-9]{36,}"
)

# Files that must never be committed at all.
forbidden_tracked_files_regex='(^|/)(\.dev\.vars|\.env(\.[a-z]+)?|.*\.p12|.*\.mobileprovision)$'
allowed_example_files_regex='(\.example|\.sample)$'

findings=0

report() {
  echo "SECRET? $1"
  findings=$((findings + 1))
}

# 1. Forbidden files that are tracked or staged.
while IFS= read -r tracked_path; do
  if [[ "$tracked_path" =~ $forbidden_tracked_files_regex ]] && ! [[ "$tracked_path" =~ $allowed_example_files_regex ]]; then
    report "$tracked_path — this file type must never be committed (keys go in wrangler secrets)."
  fi
done < <( { git ls-files; git diff --cached --name-only --diff-filter=ACMR; } | sort -u)

# 2. Key-shaped strings in tracked + staged content (the index is what will be committed).
for entry in "${patterns[@]}"; do
  pattern_name="${entry%%|*}"
  pattern_regex="${entry#*|}"
  while IFS= read -r match_line; do
    [[ -z "$match_line" ]] && continue
    [[ "$match_line" == *"check-secrets: allow"* ]] && continue
    # Print path:line plus a redacted preview, never the full secret.
    location="$(echo "$match_line" | cut -d: -f1-2)"
    report "$location — looks like a $pattern_name"
  done < <(git grep --cached -I -n -E -e "$pattern_regex" -- ':!scripts/check-secrets.sh' 2>/dev/null)
done

# 3. Optional: every commit in history. Only lines a commit *added* count;
# a commit that removes a key is the fix, not the leak. Commits listed in
# .secrets-allowlist (hash + reason) are skipped.
if $scan_history; then
  allowlisted_commits=" $(grep -vE '^\s*(#|$)' .secrets-allowlist 2>/dev/null | awk '{print $1}' | tr '\n' ' ') "
  for entry in "${patterns[@]}"; do
    pattern_name="${entry%%|*}"
    pattern_regex="${entry#*|}"
    while IFS= read -r commit_hash; do
      [[ -z "$commit_hash" ]] && continue
      [[ "$allowlisted_commits" == *" $commit_hash "* ]] && continue
      report "commit $commit_hash added text that looks like a $pattern_name"
    done < <(git log --all -p --format='COMMIT %h' -- . ':!scripts/check-secrets.sh' 2>/dev/null \
      | awk -v pattern="$pattern_regex" '
          /^COMMIT / { commit = $2; next }
          /^\+/ && !/^\+\+\+/ && $0 ~ pattern && $0 !~ /check-secrets: allow/ { print commit }
        ' | sort -u)
  done
fi

if (( findings > 0 )); then
  echo
  echo "check-secrets: $findings possible secret(s) found. Remove them, rotate any real key that was exposed,"
  echo "and put keys in Cloudflare with: cd worker && npx wrangler secret put <NAME>"
  exit 1
fi

echo "check-secrets: no secrets found$($scan_history && echo " (including history)")."
