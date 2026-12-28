#!/bin/bash
# Called by the release build only. Keep the framework and feed tools in sync.
set -euo pipefail
cd "$(dirname "$0")/.."
version=2.11.1
dir="$PWD/.local/sparkle-$version"
if [[ ! -x "$dir/bin/sign_update" || ! -f "$dir/Sparkle.framework/Sparkle" ]]; then
    stage="$(mktemp -d "$PWD/.local/sparkle.XXXXXXXX")"
    trap 'rm -rf "$stage"' EXIT
    curl -fsSL --retry 3 "https://github.com/sparkle-project/Sparkle/releases/download/$version/Sparkle-$version.tar.xz" -o "$stage/archive.tar.xz"
    echo "d1ab0b72bb04127d1bc3c530a65521a69399149c772d18937e4b5a18a73ade98  $stage/archive.tar.xz" | shasum -a 256 -c - >&2
    tar -xf "$stage/archive.tar.xz" -C "$stage" Sparkle.framework LICENSE bin
    mv "$stage" "$dir"
fi
codesign --verify --strict --deep "$dir/Sparkle.framework"
printf '%s\n' "$dir"
