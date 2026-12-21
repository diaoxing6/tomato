#!/bin/bash
# Compile, assemble and ad-hoc sign a local macOS app with Apple's Command Line Tools.
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build/Modules
compiler=(xcrun swiftc -target "$(uname -m)-apple-macosx13.0" -swift-version 5 -module-cache-path "$PWD/build/Modules")
name=专注拾光
options=(-O)
sources=(Sources/*.swift)
case "${1:-release}" in
    test)
        "${compiler[@]}" Sources/TimerEngine.swift Tests/TimerEngineTests.swift -o build/TimerEngineTests
        build/TimerEngineTests
        "${compiler[@]}" Sources/TimerEngine.swift Sources/TimerStore.swift Tests/TimerStoreTests.swift -o build/TimerStoreTests
        build/TimerStoreTests
        "${compiler[@]}" Sources/OrbLayout.swift Tests/OrbLayoutTests.swift -o build/OrbLayoutTests
        build/OrbLayoutTests
        exit 0 ;;
    integration)
        name=TomatoChecks
        sources+=(Tests/Integration.swift)
        options=(-D INTEGRATION) ;;
    release) ;;
    *) echo 'Usage: bash build.sh [release|test|integration]' >&2; exit 2 ;;
esac
app="$PWD/build/$name.app"
contents="$app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources/Web"
"${compiler[@]}" "${options[@]}" "${sources[@]}" -o "$contents/MacOS/Tomato"
cp Info.plist "$contents/Info.plist"
if [[ "$name" == TomatoChecks ]]; then
    plutil -replace CFBundleIdentifier -string local.shiguang.checks "$contents/Info.plist"
    plutil -replace CFBundleName -string TomatoChecks "$contents/Info.plist"
    plutil -replace CFBundleDisplayName -string TomatoChecks "$contents/Info.plist"
fi
plutil -lint "$contents/Info.plist"
cp Assets/AppIcon.icns "$contents/Resources/"
cp Web/index.html Web/styles.css Web/app.js Web/review.css Web/review.js "$contents/Resources/Web/"
codesign --force --sign - --timestamp=none "$app"
codesign --verify --deep --strict --verbose=2 "$app"
printf '%s\n' "$app"
