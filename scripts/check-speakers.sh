#!/bin/sh
set -eu
project_root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
sh "$project_root/scripts/swift.sh" build >/dev/null
binary_directory=$(sh "$project_root/scripts/swift.sh" build --show-bin-path)
scratch=/private/tmp/meeting-scribe-speaker-check
mkdir -p "$scratch"
runner_directory=$(mktemp -d "$scratch/runner.XXXXXX")
trap 'rm -rf "$runner_directory"' 0
CLANG_MODULE_CACHE_PATH="$scratch/clang" swiftc -parse-as-library -I "$binary_directory/Modules" \
    "$project_root/scripts/check-speakers.swift" \
    "$project_root/Sources/MeetingScribe/Models.swift" \
    "$project_root/Sources/MeetingScribe/Platform/LocalModelFiles.swift" \
    "$project_root/Sources/MeetingScribe/Diarization/SpeakerDiarizer.swift" \
    "$binary_directory"/MeetingScribeCore.build/*.swift.o \
    "$binary_directory"/ArgmaxCore.build/*.swift.o \
    "$binary_directory"/WhisperKit.build/*.swift.o \
    "$binary_directory"/SpeakerKit.build/*.swift.o \
    -o "$runner_directory/check"
"$runner_directory/check" "$@"
