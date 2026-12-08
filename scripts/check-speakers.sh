#!/bin/sh
echo 'This historical local-model probe is disabled: Meeting Scribe uses online services only.' >&2
echo 'Use scripts/check-online-speech.sh for the opt-in synthetic online transcription check.' >&2
echo 'Tencent voiceprint service checks require explicit credentials and are not started by this script.' >&2
exit 2
