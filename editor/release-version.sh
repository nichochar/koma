#!/bin/bash
# The source plist sets the first version in a release series. Never reuse a tag.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ "$(git rev-parse --is-shallow-repository)" == false ]] || { echo "Fetch full history and tags." >&2; exit 1; }
base="$(plutil -extract CFBundleShortVersionString raw editor/Info.plist)"
minimum="$(plutil -extract CFBundleVersion raw editor/Info.plist)"
build="$(git rev-list --first-parent --count HEAD)"
(( build >= minimum )) || { echo "Missing main history." >&2; exit 1; }
latest="$(git tag -l 'v*' --sort=-version:refname | awk '/^v[0-9]+\.[0-9]+\.[0-9]+$/ {print;exit}')"
version="$base"
if [[ -n "$latest" ]]; then
    git merge-base --is-ancestor "$latest" HEAD || { echo "Refusing to publish a stale revision." >&2; exit 1; }
    previous="${latest#v}"
    IFS=. read -r major minor patch <<< "$previous"
    IFS=. read -r nextMajor nextMinor nextPatch <<< "$base"
    if (( nextMajor < major || (nextMajor == major && nextMinor < minor) )); then
        echo "Refusing to publish an older version series." >&2
        exit 1
    fi
    if [[ "${previous%.*}" == "${base%.*}" ]] && (( patch >= nextPatch )); then
        version="$major.$minor.$((patch + 1))"
    fi
fi
echo "KOMA_VERSION=$version"
echo "KOMA_BUILD=$build"
