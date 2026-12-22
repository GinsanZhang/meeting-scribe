#!/bin/sh
# Offline transcription benchmark (CER + key-term hit rate).
# Usage: sh scripts/run-transcription-benchmark.sh <manifest.json> [options]
# Add --help for the manifest schema. Never opens a microphone or meeting.
set -eu
project_root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
sh "$project_root/scripts/swift.sh" build >/dev/null
binary_directory=$(sh "$project_root/scripts/swift.sh" build --show-bin-path)
runner_directory=$(mktemp -d /private/tmp/meeting-scribe-transcription-benchmark.XXXXXX)
CLANG_MODULE_CACHE_PATH="$runner_directory/clang" swiftc -parse-as-library \
    -I "$binary_directory/Modules" \
    "$project_root/scripts/transcription-benchmark.swift" \
    "$binary_directory"/MeetingScribeCore.build/*.swift.o \
    -o "$runner_directory/benchmark"
"$runner_directory/benchmark" "$@"
