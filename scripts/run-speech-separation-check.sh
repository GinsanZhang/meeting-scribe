#!/bin/sh
# Local-only check for the on-device two-speaker separation model.
# Usage: run-speech-separation-check.sh <model.mlpackage|model.mlmodelc> <mixture.wav> [output-directory]
set -eu
project_root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
sh "$project_root/scripts/swift.sh" build >/dev/null
binary_directory=$(sh "$project_root/scripts/swift.sh" build --show-bin-path)
runner_directory=$(mktemp -d /private/tmp/meeting-scribe-separation-check.XXXXXX)
CLANG_MODULE_CACHE_PATH="$runner_directory/clang" swiftc -parse-as-library \
    -framework CoreML \
    -I "$binary_directory/Modules" \
    "$project_root/scripts/check-speech-separation.swift" \
    "$binary_directory"/MeetingScribeCore.build/*.swift.o \
    -o "$runner_directory/check"
"$runner_directory/check" "$@"
