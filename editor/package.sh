#!/bin/bash
# Run in a fresh checkout to produce a tested app and portable skill.
set -euo pipefail
cd "$(dirname "$0")/.."
out="$PWD/.local/dist"
mkdir -p "$out"
stage="$(mktemp -d "$PWD/.local/pack.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
KOMA_APP_PATH="$stage/Koma.app" editor/build.sh test
mkdir -p "$stage/koma-review"/{scripts,agents}
cp skills/koma-review/SKILL.md "$stage/koma-review/"
cp skills/koma-review/agents/openai.yaml "$stage/koma-review/agents/"
cp skills/koma-review/scripts/koma.py "$stage/koma-review/scripts/"
(
    cd "$stage"
    ditto -c -k --keepParent --norsrc --noextattr --noqtn Koma.app Koma-macOS-arm64.zip
    ditto -c -k --keepParent --norsrc --noextattr --noqtn koma-review koma-review.zip
    ditto -x -k Koma-macOS-arm64.zip verify
    codesign --verify --strict verify/Koma.app
    shasum -a 256 Koma-macOS-arm64.zip koma-review.zip > SHA256SUMS
    mv Koma-macOS-arm64.zip koma-review.zip SHA256SUMS "$out/"
)
echo "Packaged in $out"
