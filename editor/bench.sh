#!/bin/bash
# Use this checkout's harness for both copies so the workload stays fixed.
set -euo pipefail
cd "$(dirname "$0")/.."
root="$PWD"
src="$(cd "${IRIS_BENCH_SOURCE:-editor}" && pwd)"
out="$root/.local/bench/runner"
bin="$root/.local/toolchain/blood"
if (( $# > 2 )) || [[ "${1:-latest.json}" != *.json || "${1:-.local/bench/latest.json}" == "${2:-}" ]]; then
    echo "Usage: editor/bench.sh [results.json] [baseline.json]" >&2
    exit 2
fi
if [[ ! -x "$bin" ]]; then
    echo "Run editor/build.sh first to install the pinned Blood compiler." >&2
    exit 1
fi
mkdir -p "$out"
if [[ -e "$src/Resources/InterVariable.ttf" ]]; then cp "$src/Resources/InterVariable.ttf" "$out/"; fi
export XDG_CACHE_HOME="$root/.local/build"
(
    cd "$src"
    "$bin" load .
    "$bin" build iris --emit staticlib --release --emit-header "$out/iris.h" -o "$out/libiris.a"
)
sources=("$src"/{Models,Archive,Imaging,Session,Paint,Interactions,Window,AgentCommands,AgentImages,AgentSocket}.swift)
if [[ -f "$src/Palette.swift" ]]; then sources+=("$src/Palette.swift" "$src/KomaMark.swift"); fi
for extra in Versions Ask Trash SaveAll ReviewGrid Compare Film FilmCard; do if [[ -f "$src/$extra.swift" ]]; then sources+=("$src/$extra.swift"); fi; done
xcrun swiftc -swift-version 5 -target arm64-apple-macosx15.0 -parse-as-library \
    -module-cache-path "$root/.local/swift-cache" -O -whole-module-optimization \
    "${sources[@]}" \
    -import-objc-header "$out/iris.h" "$out/libiris.a" editor/tests/Benchmarks.swift -o "$out/Benchmarks"
"$out/Benchmarks" "${1:-.local/bench/latest.json}" "${2:-}"
