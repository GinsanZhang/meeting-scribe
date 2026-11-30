#!/bin/sh
# Create a launchable macOS bundle with the microphone usage description.
set -eu

project_root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
configuration=${1:-debug}
case "$configuration" in
    debug|release) ;;
    *) echo 'Usage: sh scripts/build-app.sh [debug|release]' >&2; exit 2 ;;
esac

sh "$project_root/scripts/swift.sh" build --configuration "$configuration"
binary_directory=$(sh "$project_root/scripts/swift.sh" build --configuration "$configuration" --show-bin-path)
bundle="$project_root/build/Meeting Scribe.app"
mkdir -p "$bundle/Contents/MacOS"
cp "$binary_directory/MeetingScribe" "$bundle/Contents/MacOS/MeetingScribe"
cp "$project_root/Sources/MeetingScribe/Resources/Info.plist" "$bundle/Contents/Info.plist"
codesign --force --sign - "$bundle"
printf '%s\n' "$bundle"
