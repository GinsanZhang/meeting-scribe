#!/bin/sh
set -eu
project_root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
sh "$project_root/scripts/swift.sh" build >/dev/null
binary_directory=$(sh "$project_root/scripts/swift.sh" build --show-bin-path)
scratch=/private/tmp/meeting-scribe-qa-context-seed
mkdir -p "$scratch"
runner_directory=$(mktemp -d "$scratch/runner.XXXXXX")
trap 'rm -rf "$runner_directory"' 0
CLANG_MODULE_CACHE_PATH="$scratch/clang" swiftc -parse-as-library -I "$binary_directory/Modules" \
    "$project_root/scripts/seed-qa-context.swift" "$binary_directory"/MeetingScribeCore.build/*.swift.o -o "$runner_directory/seed"
"$runner_directory/seed"
