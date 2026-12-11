#!/usr/bin/env bash
# Build MacPlayer with SwiftPM and assemble an ad-hoc signed .app bundle (no Xcode needed).
# Pattern adapted from the author's own Mac Clean Scripts/build_app.sh (same MIT-licensed family of apps).
# Usage: Scripts/build_app.sh [release|debug] [universal]
#   universal  also build for Intel. Only arm64 has been tested: see README.
set -euo pipefail

cd "$(dirname "$0")/.."
CONFIG="${1:-release}"
APP="build/MacPlayer.app"

ARCH_FLAGS=()
if [[ "${2:-}" == "universal" ]]; then
    ARCH_FLAGS=(--arch arm64 --arch x86_64)
fi

swift build -c "$CONFIG" --product MacPlayer ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"}
BIN="$(swift build -c "$CONFIG" --product MacPlayer ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"} --show-bin-path)/MacPlayer"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/MacPlayer"
cp Resources/Info.plist "$APP/Contents/Info.plist"
[[ -f Resources/AppIcon.icns ]] && cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp -R Resources/en.lproj Resources/vi.lproj "$APP/Contents/Resources/"
mkdir -p "$APP/Contents/Resources/Models"
swift Scripts/compile_vocal_model.swift Resources/Models/Instrumental.mlpackage "$APP/Contents/Resources/Models/Instrumental.mlmodelc"
cp Resources/Models/LICENSE-UVR-MDX.txt Resources/Models/Instrumental.source.json "$APP/Contents/Resources/Models/"
# Object removal (0.24.0): the LaMa model, fetched once (pinned, checked) and compiled into the app.
Scripts/fetch_inpaint_model.sh
swift Scripts/compile_inpaint_model.swift Resources/Models/LaMa.mlpackage "$APP/Contents/Resources/Models/LaMa.mlmodelc"
cp Resources/Models/LICENSE-LaMa.txt Resources/Models/LaMa.source.json "$APP/Contents/Resources/Models/"
# Picking objects by clicking (0.24.1): Segment Anything 2.1 Small, fetched once (pinned, checked) and compiled into the app.
Scripts/fetch_sam_model.sh
swift Scripts/compile_sam_models.swift Resources/Models/SAM2 "$APP/Contents/Resources/Models/SAM2"
cp Resources/Models/LICENSE-SAM2.txt Resources/Models/SAM2.source.json "$APP/Contents/Resources/Models/"

# Ad-hoc signature: enough to run on the machine that built it. Distribution needs a Developer ID and notarization.
codesign --force --sign - "$APP"

echo "Built $APP ($(lipo -archs "$APP/Contents/MacOS/MacPlayer"))"
