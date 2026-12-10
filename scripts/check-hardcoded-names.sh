#!/usr/bin/env bash
# "Fix classes, not examples" (CLAUDE.md): agent logic must not special-case a
# product, a website, an app or a phrase from a bug report. Fails when one of
# the names below appears in agent, brain or tool code. Allowed places:
#   - Luno/Config/          config lists (SourceDirectory, KnownSites)
#   - */Recipes/*.md        per-app tips, data the planner reads
#   - tests, fixtures, scripts/*-e2e, tests/AgentEval
#   - Luno/ComputerControl/AppCapabilityTable.swift   a per-app config table
# Pre-existing exception: the built-in WhatsApp route (WhatsAppFlow and friends)
# predates this rule and is a documented product feature, so "whatsapp" isn't banned.
set -euo pipefail
cd "$(dirname "$0")/.."

banned='ps5|ps 5|playstation|xbox|iphone|ipad|macbook|galaxy s[0-9]+|amazon|flipkart|croma|myntra|snapdeal|meesho|nykaa|ajio|tata ?cliq|jiomart|reliance ?digital|vijay ?sales|poorvika|best ?buy|walmart|ebay|target\.com|newegg|lego|makemytrip|goibibo|notes\.app|com\.apple\.notes'
paths=(Luno/ComputerControl Luno/Capabilities Luno/Planner Luno/Agent Luno/Apps Luno/AgentCenter.swift Luno/AgentWorkspace.swift Luno/LunoBrain.swift Luno/LunoDS/LunoSubagents.swift browser-extension)
existing=()
for path in "${paths[@]}"; do [[ -e "$path" ]] && existing+=("$path"); done

hits="$(grep -rniE "\\b($banned)\\b" "${existing[@]}" \
    --include='*.swift' --include='*.js' \
    | grep -v '^Luno/Config/' \
    | grep -v '^Luno/ComputerControl/AppCapabilityTable.swift:' \
    || true)"

if [[ -n "$hits" ]]; then
    echo "check-hardcoded-names: agent code names a specific product, site or app."
    echo "Fix the class of failure instead, or move the name to a config list (Luno/Config) or a test fixture:"
    echo "$hits"
    exit 1
fi
echo "check-hardcoded-names: OK"
