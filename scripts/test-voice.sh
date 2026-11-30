#!/usr/bin/env bash
# Prompt 12G part 1: only the user's voice gets through (real gate, speaker model and
# sound classifier on mixed recordings). Never opens the microphone or changes the volume.
set -euo pipefail
cd "$(dirname "$0")/.."
build_dir="$(mktemp -d)"
trap 'rm -r "$build_dir"' EXIT
xcrun coremlcompiler compile Luno/Voice/WeSpeakerResNet34.mlpackage "$build_dir" > /dev/null
voice() { # name, voice, text
    for attempt in 1 2 3; do
        say -v "$2" -o "$build_dir/$1.aiff" "$3"
        afconvert -f WAVE -d LEF32@48000 -c 1 "$build_dir/$1.aiff" "$build_dir/$1.wav"
        [[ $(afinfo "$build_dir/$1.wav" | awk '/estimated duration/{print ($3 > 0.5)}') == 1 ]] && return
    done
    echo "FAIL  could not synthesise $1"; exit 1
}
voice me_enroll_0 Daniel "Hey Luno, what's on my calendar tomorrow morning, and do I have anything after lunch?"
voice me_enroll_1 Daniel "Open my notes and read me the last thing I wrote about the college project."
voice me_enroll_2 Daniel "Draw on the screen and explain this diagram to me step by step, slowly."
voice me_weather Daniel "What's the weather in Pune today?"
voice other_woman Karen "Did you see the match yesterday? It was amazing, honestly."
voice other_man "Aman (English (India))" "I'll be late for dinner, keep some food for me please."
voice song_vocals Cellos "Dancing all night under the city lights"
sources=()
for source in Luno/*.swift Luno/*/*.swift; do
    [[ "$source" == "Luno/LunoApp.swift" ]] || sources+=("$source")
done
swiftc -swift-version 6 -default-isolation MainActor -parse-as-library \
    "${sources[@]}" scripts/voice-e2e/ListeningHarness.swift -o "$build_dir/listening"
LUNO_SPEAKER_MODEL="$build_dir/WeSpeakerResNet34.mlmodelc" "$build_dir/listening" "$build_dir" 2>&1 | grep -E "^(PASS|FAIL|INFO|All|[0-9]+ listening)"
