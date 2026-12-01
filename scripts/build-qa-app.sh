#!/bin/sh
# An isolated app identity and temporary storage for native interface verification.
set -eu
project_root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
bundle=${MEETING_SCRIBE_QA_BUNDLE:-"$project_root/build/Meeting Scribe QA.app"}
identifier=${MEETING_SCRIBE_QA_IDENTIFIER:-com.meeting-scribe.qa}
case "$identifier" in com.meeting-scribe.qa*) ;; *) echo 'QA identifier must use com.meeting-scribe.qa' >&2; exit 2 ;; esac
MEETING_SCRIBE_APP_BUNDLE="$bundle" sh "$project_root/scripts/build-app.sh" "${1:-debug}"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $identifier" "$bundle/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Set :CFBundleName Meeting Scribe QA' "$bundle/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Add :MeetingScribeStorageRoot string /private/tmp/meeting-scribe-qa-data/Meetings' "$bundle/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Add :MeetingScribeOllamaURL string http://127.0.0.1:19144/api/chat' "$bundle/Contents/Info.plist"
codesign --force --sign - "$bundle"
