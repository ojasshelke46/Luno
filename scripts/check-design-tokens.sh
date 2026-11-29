#!/usr/bin/env bash
# Fails when a view hardcodes a colour or font instead of using LunoDS.
# LunoDS (Luno/LunoDS/) is the only place colours and fonts are defined.
#
# Files that predate LunoDS are listed in scripts/design-lint-legacy.txt
# while they wait for the restyle (Prompt 12B step 4). The list may only
# shrink: a listed file that is clean fails too, so it gets removed.
set -uo pipefail
cd "$(dirname "$0")/.."
legacy_list=scripts/design-lint-legacy.txt
named='black|white|red|green|blue|yellow|orange|pink|purple|gray|grey|cyan|mint|teal|indigo|brown'
patterns=(
  'Color\((red|hue|white|hex):'
  'Color\(\.sRGB'
  '#colorLiteral'
  'NSColor\((red|white|calibrated|srgbRed|deviceRed|deviceWhite|genericGamma)'
  "\b(Color|NSColor)\.($named)\b"
  "\.(foregroundColor|foregroundStyle|fill|background|stroke|tint|accentColor)\(\.($named)\b"
  # A .font(.style) call, not LunoDS.font(.style).
  '(^|[^A-Za-z])\.font\(\.(system|custom|largeTitle|title|title2|title3|headline|subheadline|body|callout|footnote|caption|caption2)\b'
  '\bFont\.(system|custom)\('
  'NSFont\.(systemFont|boldSystemFont|monospacedSystemFont|monospacedDigitSystemFont)\('
  'NSFont\(name:'
)
pattern="$(IFS='|'; echo "${patterns[*]}")"
failures=0
legacy_left=0
while IFS= read -r file; do
  matches="$(grep -nE "$pattern" "$file" || true)"
  if grep -qxF "$file" "$legacy_list" 2>/dev/null; then
    if [[ -z "$matches" ]]; then
      echo "FAIL  $file uses only LunoDS now: remove it from $legacy_list"
      failures=$((failures + 1))
    else
      legacy_left=$((legacy_left + 1))
    fi
  elif [[ -n "$matches" ]]; then
    echo "FAIL  $file hardcodes colours or fonts (use LunoDS tokens):"
    echo "$matches" | head -5 | sed 's/^/        /'
    failures=$((failures + 1))
  fi
done < <(find Luno -name '*.swift' -not -path 'Luno/LunoDS/*' | sort)
if (( failures > 0 )); then
  exit 1
fi
echo "PASS  design lint: no hardcoded colours or fonts outside LunoDS ($legacy_left legacy files still to restyle)"
