#!/usr/bin/env bash
# Prompt 12I bug 1: 20 synthesized clips (English, Hindi, Hinglish, Marathi) through Luno's real
# listening pipeline: audio format for all, then partial stability and final word error rate.
#   scripts/test-listening-clips.sh            Apple's on-device recognizer (needs Speech Recognition for this terminal)
#   scripts/test-listening-clips.sh --ask      the same, asking macOS for that permission once
#   scripts/test-listening-clips.sh --sarvam   live Sarvam through the Worker (LUNO_E2E_BASE_URL, LUNO_E2E_ACCESS_TOKEN)
# Never opens the microphone. Results: LUNO_CLIP_RESULTS=<file.json>.
set -euo pipefail
cd "$(dirname "$0")/.."
build_dir="$(mktemp -d)"
trap 'rm -r "$build_dir"' EXIT
clip() { # name, language, recognizer locale ("" = none on-device), voice, text
    for attempt in 1 2 3; do
        say -v "$4" -o "$build_dir/$1.aiff" "$5"
        afconvert -f WAVE -d LEF32@48000 -c 1 "$build_dir/$1.aiff" "$build_dir/$1.wav"
        [[ $(afinfo "$build_dir/$1.wav" | awk '/estimated duration/{print ($3 > 0.5)}') == 1 ]] && break
    done
    printf '%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$5" >> "$build_dir/clips.tsv"
}
clip en1 English en-IN Rishi "What's the weather in Pune today"
clip en2 English en-IN "Aman (English (India))" "Open my notes and read the last thing I wrote"
clip en3 English en-IN "Tara (English (India))" "Send Mom a message saying I will be late"
clip en4 English en-IN Rishi "Explain this diagram to me step by step"
clip en5 English en-IN "Aman (English (India))" "Search for the cheapest flight from Bangalore to New York"
clip en6 English en-IN "Tara (English (India))" "Turn the brightness down to fifty percent"
clip hi1 Hindi "" Lekha "आज पुणे में मौसम कैसा है"
clip hi2 Hindi "" Lekha "मुझे कल सुबह नौ बजे याद दिलाना"
clip hi3 Hindi "" Lekha "मेरे लिए एक छोटा सा नोट लिखो"
clip hi4 Hindi "" Lekha "यह चित्र मुझे समझाओ"
clip hi5 Hindi "" Lekha "माँ को संदेश भेजो कि मैं देर से आऊंगा"
clip hg1 Hinglish en-IN Rishi "Settings mein jaake dark mode on karo"
clip hg2 Hinglish en-IN "Aman (English (India))" "Rahul ko WhatsApp pe bolo good morning"
clip hg3 Hinglish en-IN Rishi "Yeh wala button kahan hai"
clip hg4 Hinglish en-IN "Tara (English (India))" "Kal ka meeting reminder set kar do"
clip hg5 Hinglish en-IN Rishi "Mujhe cheapest flight dhoondh ke do"
clip mr1 Marathi "" Lekha "आज हवामान कसे आहे"
clip mr2 Marathi "" Lekha "मला उद्या सकाळी आठ वाजता आठवण करून दे"
clip mr3 Marathi "" Lekha "आईला सांग की मी उशिरा येईन"
clip mr4 Marathi "" Lekha "हे बटण कुठे आहे"
python3 - "$build_dir" <<'PY'
import json, sys
folder = sys.argv[1]
rows = [dict(zip(["name", "language", "locale", "text"], line.rstrip("\n").split("\t"))) for line in open(f"{folder}/clips.tsv", encoding="utf-8")]
json.dump(rows, open(f"{folder}/clips.json", "w", encoding="utf-8"), ensure_ascii=False)
PY
sources=()
for source in Luno/*.swift Luno/*/*.swift; do
    [[ "$source" == "Luno/LunoApp.swift" ]] || sources+=("$source")
done
swiftc -swift-version 6 -default-isolation MainActor -parse-as-library \
    "${sources[@]}" scripts/listening-e2e/ClipEvalHarness.swift -o "$build_dir/clip-eval" 2>&1 | grep -E "error" -A3 || true
if [[ " $* " == *" --sarvam "* ]]; then
    "$build_dir/clip-eval" "$build_dir" "$@" 2>&1 | grep -E "^(PASS|FAIL|SKIP|INFO|DEBUG|      |All)"
    exit 0
fi
# Apple's recognizer: macOS grants Speech Recognition to an app, not to a tool run from a terminal,
# so the harness runs as a tiny ad-hoc signed app (unregistered and deleted afterwards).
app="$build_dir/Luno Listening Test.app"
mkdir -p "$app/Contents/MacOS"
cp "$build_dir/clip-eval" "$app/Contents/MacOS/clip-eval"
cp scripts/listening-e2e/Info.plist "$app/Contents/Info.plist"
codesign -s - --force "$app" > /dev/null 2>&1
lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
trap '"$lsregister" -u "$app" > /dev/null 2>&1; rm -r "$build_dir"' EXIT
open -W -n --stdout "$build_dir/out.txt" --stderr "$build_dir/err.txt" --env "LUNO_CLIP_RESULTS=${LUNO_CLIP_RESULTS:-}" \
    --env "LUNO_CLIP_DEBUG=${LUNO_CLIP_DEBUG:-}" "$app" --args "$build_dir" "$@"
grep -E "^(PASS|FAIL|SKIP|INFO|DEBUG|      |All)" "$build_dir/out.txt"
