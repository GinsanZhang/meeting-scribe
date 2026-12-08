#!/bin/sh
# Build and verify that the signed Release app contains no local model endpoint.
set -eu
project_root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
sh "$project_root/scripts/build-app.sh" release >/dev/null
bundle=${MEETING_SCRIBE_APP_BUNDLE:-"$project_root/build/Meeting Scribe.app"}
binary="$bundle/Contents/MacOS/MeetingScribe"
scan_file=$(mktemp)
trap 'rm -f "$scan_file"' EXIT
strings "$binary" > "$scan_file"

if rg -qi 'ollama|localhost:11434|whisperkit|speakerkit|localmodelfiles' "$scan_file"; then
    echo "Release binary contains a forbidden local model marker." >&2
    exit 1
else
    scan_status=$?
    if [ "$scan_status" -ne 1 ]; then
        echo "Release binary scan failed." >&2
        exit "$scan_status"
    fi
fi

codesign --verify --deep --strict "$bundle"
echo "Release online-only check passed: no local model endpoint markers found."
