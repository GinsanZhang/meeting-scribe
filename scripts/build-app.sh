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
bundle=${MEETING_SCRIBE_APP_BUNDLE:-"$project_root/build/Meeting Scribe.app"}
mkdir -p "$bundle/Contents/MacOS"
mkdir -p "$bundle/Contents/Resources"
cp "$binary_directory/MeetingScribe" "$bundle/Contents/MacOS/MeetingScribe"
cp "$project_root/Sources/MeetingScribe/Resources/Info.plist" "$bundle/Contents/Info.plist"
for resource_bundle in "$binary_directory"/*.bundle; do
    if [ -d "$resource_bundle" ]; then
        resource_name=$(basename "$resource_bundle")
        mkdir -p "$bundle/Contents/Resources/$resource_name"
        cp -R "$resource_bundle/." "$bundle/Contents/Resources/$resource_name/"
    fi
done
codesign --force --sign - "$bundle"
printf '%s\n' "$bundle"
