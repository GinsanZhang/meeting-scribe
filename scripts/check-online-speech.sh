#!/bin/sh
# Explicit synthetic fixture only; never opens a device or user meeting.
set -eu
project_root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
sh "$project_root/scripts/swift.sh" build >/dev/null
binary_directory=$(sh "$project_root/scripts/swift.sh" build --show-bin-path)
runner_directory=$(mktemp -d /private/tmp/meeting-scribe-online-speech-check.XXXXXX)
CLANG_MODULE_CACHE_PATH="$runner_directory/clang" swiftc -parse-as-library \
    -I "$binary_directory/Modules" \
    "$project_root/scripts/check-online-speech.swift" \
    "$binary_directory"/MeetingScribeCore.build/*.swift.o \
    -o "$runner_directory/check"
"$runner_directory/check" "$@"
