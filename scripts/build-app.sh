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
cp "$project_root/Sources/MeetingScribe/Resources/AppIcon.icns" "$bundle/Contents/Resources/AppIcon.icns"
for resource_bundle in "$binary_directory"/*.bundle; do
    if [ -d "$resource_bundle" ]; then
        resource_name=$(basename "$resource_bundle")
        mkdir -p "$bundle/Contents/Resources/$resource_name"
        cp -R "$resource_bundle/." "$bundle/Contents/Resources/$resource_name/"
    fi
done
identifier=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$bundle/Contents/Info.plist")
# Keep the local development identity stable across rebuilt executable hashes.
codesign --force --sign - --identifier "$identifier" \
    --requirements "=designated => identifier \"$identifier\"" "$bundle"
printf '%s\n' "$bundle"
