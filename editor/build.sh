#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
root="$PWD"
out="$root/.local/build"
tools="$root/.local/toolchain"
bin="$tools/blood"
mkdir -p "$tools" "$out"
export XDG_CACHE_HOME="$out"
if [[ ! -x "$bin" ]]; then
    curl --fail --location --show-error --silent https://github.com/anomalyco/blood/releases/download/v0.0.24/blood-0.0.24-macos-arm64.tar.gz -o "$tools/blood.tar.gz"
    echo "092cfc0b1a1b47b59e237d0ccf419a0c39ccc57e2f88b348fea947490574fac7  $tools/blood.tar.gz" | shasum -a 256 -c -
    tar -xzf "$tools/blood.tar.gz" -C "$tools"
fi
(
    cd editor
    "$bin" load .
    "$bin" build iris --emit staticlib --release --emit-header "$out/iris.h" -o "$out/libiris.a"
    if [[ "${1:-}" == test ]]; then "$bin" test --engine native; fi
)
(
    cd bridge
    "$bin" load .
    "$bin" build koma.main --release -o "$out/koma-mcp"
    if [[ "${1:-}" == test ]]; then "$bin" test --engine native; fi
)
link=(-import-objc-header "$out/iris.h" "$out/libiris.a")
swift=(xcrun swiftc -swift-version 5 -target arm64-apple-macosx15.0 -module-cache-path "$root/.local/swift-cache" -parse-as-library)
sources=(editor/{Models,Archive,Imaging,Film,FilmCard,Session,Versions,Ask,Trash,SaveAll,ReviewGrid,Compare,Paint,Palette,KomaMark,Interactions,Window,AgentCommands,AgentImages,AgentSocket}.swift -import-objc-header "$out/iris.h" "$out/libiris.a")
bundle="${KOMA_APP_PATH:-${IRIS_APP_PATH:-$root/Koma.app}}"
app="$bundle/Contents"
mkdir -p "$app/MacOS" "$app/Resources"
if [[ ! -f "$out/Koma.icns" || editor/Icon.swift -nt "$out/Koma.icns" || editor/KomaMark.swift -nt "$out/Koma.icns" ]]; then
    "${swift[@]}" editor/Icon.swift editor/KomaMark.swift -o "$out/KomaIcon"
    "$out/KomaIcon" "$out/Koma.icns"
fi
cp "$out/Koma.icns" "$app/Resources"
cp editor/Info.plist "$app"
app_sources=("${sources[@]}")
if [[ "${KOMA_RELEASE:-0}" == 1 ]]; then
    sparkle="$(editor/sparkle.sh)"
    mkdir -p "$app/Frameworks"
    ditto --norsrc --noextattr --noqtn "$sparkle/Sparkle.framework" "$app/Frameworks/Sparkle.framework"
    cp "$sparkle/LICENSE" "$app/Resources/Sparkle-LICENSE.txt"
    # Only packaged builds participate in the public update channel.
    app_sources+=(-D KOMA_RELEASE -F "$sparkle" -framework Sparkle -Xlinker -rpath -Xlinker @executable_path/../Frameworks)
    plist="$app/Info.plist"
    plutil -insert SUFeedURL -string 'https://github.com/nichochar/koma/releases/latest/download/appcast.xml' "$plist"
    plutil -insert SUPublicEDKey -string '1aDEQv/5ea58celOZlyfmHL1wMHj5zZmn0UnnttUy0M=' "$plist"
    plutil -insert SURequireSignedFeed -bool true "$plist"
    plutil -insert SURequireFeedBundleIdentifier -bool true "$plist"
    plutil -insert SUVerifyUpdateBeforeExtraction -bool true "$plist"
    plutil -insert SUEnableAutomaticChecks -bool true "$plist"
    plutil -insert SUAllowsAutomaticUpdates -bool false "$plist"
    if [[ -n "${KOMA_VERSION:-}" ]]; then
        plutil -replace CFBundleShortVersionString -string "$KOMA_VERSION" "$plist"
        plutil -replace CFBundleVersion -string "${KOMA_BUILD:?Missing release build number}" "$plist"
    fi
fi
cp "$out/koma-mcp" "$app/MacOS/koma-mcp"
codesign --force --sign - "$app/MacOS/koma-mcp"
rm -f "$app/Resources/iris.py"
cp editor/Resources/InterVariable.ttf "$out/"
cp editor/Resources/{InterVariable.ttf,Inter-LICENSE.txt} "$app/Resources/"
cp LICENSE THIRD-PARTY-NOTICES.md "$app/Resources/"
version="$(plutil -extract CFBundleShortVersionString raw "$app/Info.plist")"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
sed "1s/^{/{\"version\":\"$version\",/" bridge/tools.json > "$app/Resources/tools.json"
# Ship the toolchain's notices alongside its linked runtime.
mkdir -p "$app/Resources/Blood"
cp "$tools"/{LICENSE,THIRD-PARTY-NOTICES.md,UNICODE-LICENSE.txt} "$app/Resources/Blood/"
"${swift[@]}" -O -whole-module-optimization "${app_sources[@]}" editor/App.swift -o "$out/Koma"
cp "$out/Koma" "$app/MacOS/Koma.new"
mv "$app/MacOS/Koma.new" "$app/MacOS/Koma"
codesign --force --sign - "$bundle"
codesign --verify --strict "$bundle"
echo "Built $bundle"
if [[ "${1:-}" == test ]]; then
    for name in Archive Imaging; do
        "${swift[@]}" editor/Models.swift "editor/$name.swift" "editor/tests/${name}Tests.swift" "${link[@]}" -o "$out/${name}Tests"
        "$out/${name}Tests"
    done
    "${swift[@]}" editor/{Models,Archive,Imaging}.swift editor/tests/FormatTests.swift "${link[@]}" -o "$out/FormatTests"
    "$out/FormatTests"
    "${swift[@]}" -O "${sources[@]}" editor/tests/{EditorTests,PaletteTests,CompareTests,ReviewTests,FilmTests}.swift -o "$out/EditorTests"
    "$out/EditorTests"
    "${swift[@]}" editor/AgentSocket.swift editor/tests/SocketTests.swift -o "$out/SocketTests"
    "$out/SocketTests"
    "${swift[@]}" editor/Models.swift editor/Imaging.swift editor/AgentImages.swift editor/tests/AgentImageTests.swift "${link[@]}" -o "$out/AgentImageTests"
    "$out/AgentImageTests"
    "${swift[@]}" "${sources[@]}" editor/tests/AgentHarness.swift -o "$out/AgentHarness"
    /usr/bin/python3 -I editor/tests/agent_test.py "$out/AgentHarness" "$app/MacOS/koma-mcp"
fi
