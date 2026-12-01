#!/bin/sh
set -eu
project_root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
scratch=/private/tmp/meeting-scribe-platform-checks
mkdir -p "$scratch"
CLANG_MODULE_CACHE_PATH="$scratch/clang" swiftc -parse-as-library \
    "$project_root/Sources/MeetingScribe/Platform/AudioInputDevices.swift" \
    "$project_root/Sources/MeetingScribe/Storage/KeychainStore.swift" \
    "$project_root/scripts/check-platform.swift" -o "$scratch/check"
"$scratch/check"
