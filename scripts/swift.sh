#!/bin/sh
# Keep SwiftPM and Clang caches in a writable location, including restricted hosts.
set -eu

project_root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cache_root=${MEETING_SCRIBE_CACHE_ROOT:-${TMPDIR:-/tmp}/meeting-scribe-tooling}
export CLANG_MODULE_CACHE_PATH="$cache_root/clang"
export SWIFTPM_MODULECACHE_OVERRIDE="$cache_root/swift"
mkdir -p "$cache_root"
cd "$project_root"

exec swift "$@" \
    --disable-sandbox \
    --scratch-path "${MEETING_SCRIBE_BUILD_DIR:-$project_root/.build}" \
    --cache-path "$cache_root/packages" \
    --config-path "$cache_root/configuration" \
    --security-path "$cache_root/security"
