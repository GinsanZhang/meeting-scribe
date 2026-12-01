#!/bin/sh
set -eu
project_root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
sh "$project_root/scripts/swift.sh" build >/dev/null
binary_directory=$(sh "$project_root/scripts/swift.sh" build --show-bin-path)
scratch=/private/tmp/meeting-scribe-export-check
mkdir -p "$scratch"
CLANG_MODULE_CACHE_PATH="$scratch/clang" swiftc -parse-as-library -I "$binary_directory/Modules" \
    "$project_root/scripts/check-export.swift" "$binary_directory"/MeetingScribeCore.build/*.swift.o -o "$scratch/check"
"$scratch/check"
pdfinfo "$scratch/synthetic-meeting.pdf"
pdftoppm -scale-to 1400 -png "$scratch/synthetic-meeting.pdf" "$scratch/page"
