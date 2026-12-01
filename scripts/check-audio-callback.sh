#!/bin/sh
set -eu
project_root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
scratch=/private/tmp/meeting-scribe-callback-check
mkdir -p "$scratch"
runner_directory=$(mktemp -d "$scratch/runner.XXXXXX")
trap 'rm -rf "$runner_directory"' 0
CLANG_MODULE_CACHE_PATH="$scratch/clang" swiftc -swift-version 6 -parse-as-library \
    "$project_root/scripts/check-audio-callback.swift" -o "$runner_directory/check"
"$runner_directory/check"
