#!/bin/bash
# Generate a signed one-item feed. Sparkle can update directly from any older build.
set -euo pipefail
cd "$(dirname "$0")/.."
sparkle="$(editor/sparkle.sh)"
dir="$PWD/.local/dist"
stage="$(mktemp -d "$PWD/.local/feed.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
base=https://github.com/nichochar/koma/releases
file=Koma-macOS-arm64.zip
cp "$dir/$file" "$stage/"
args=(--download-url-prefix "$base/download/v${KOMA_VERSION}/" --maximum-deltas 0
      --link "https://getkoma.pages.dev/" --full-release-notes-url "$base/tag/v$KOMA_VERSION")
: "${KOMA_SPARKLE_KEY:?A release signing key is required}"
printf '%s\n' "$KOMA_SPARKLE_KEY" | env -u KOMA_SPARKLE_KEY "$sparkle/bin/generate_appcast" --ed-key-file - "${args[@]}" "$stage"
feed="$stage/appcast.xml"
grep -q 'sparkle:edSignature=' "$feed"
grep -q "sparkle:version>$KOMA_BUILD<" "$feed"
grep -q "sparkle:shortVersionString>$KOMA_VERSION<" "$feed"
grep -Fq "$base/download/v$KOMA_VERSION/$file" "$feed"
grep -Fq 'com.nichochar.koma' "$feed"
cp "$feed" "$dir/appcast.xml"
