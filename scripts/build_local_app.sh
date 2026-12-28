#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
base="/Applications/OpenOats.app"
test "$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$base/Contents/Info.plist")" = 2.2.0
build=".build-v2"
app="dist/OpenOats.app/Contents"
mkdir -p "$build" "$app/MacOS" "$app/Resources"
src=OpenOats/Sources
flags=(-swift-version 6 -target arm64-apple-macos14.2 -parse-as-library)
# Command Line Tools 27 lacks the SwiftUI State macro plugin. Use the installed
# compatible SDK for this local build unless the caller chose one explicitly.
if [[ -z "${SDKROOT:-}" && -d /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk ]]; then
    flags+=(-sdk /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk)
fi
for module in OatsCore OatsCapture; do
    swiftc "${flags[@]}" -I "$build" -emit-module -emit-library -static -module-name "$module" "$src/$module/"*.swift -o "$build/lib$module.a"
done
ditto "$base/Contents/Frameworks" "$app/Frameworks"
swiftc "${flags[@]}" -I "$build" -L "$build" -lOatsCapture -lOatsCore \
    -F "$app/Frameworks" -framework Sparkle -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
    "$src/OpenOats/"*.swift -o "$app/MacOS/OpenOats"
cp "$src/OpenOats/Info.plist" "$app/Info.plist"
/usr/libexec/PlistBuddy -c 'Set :CFBundleShortVersionString 2.2.0' "$app/Info.plist"
/usr/libexec/PlistBuddy -c 'Set :CFBundleVersion 2.2.0' "$app/Info.plist"
cp "$base/Contents/PkgInfo" "$app/PkgInfo"
# Some CLT upgrades leave an obsolete private manifest interface alongside
# the current public one. Isolate the current files without touching the SDK.
pm="$(xcode-select -p)/usr/lib/swift/pm"
manifest="$pm/ManifestAPI/PackageDescription.swiftmodule"
if [[ -z "${SWIFTPM_CUSTOM_LIBS_DIR:-}" && -f "$manifest/arm64-apple-macos.private.swiftinterface" ]] &&
    ! swift package --package-path OpenOats dump-package >/dev/null 2>&1; then
    export SWIFTPM_CUSTOM_LIBS_DIR="$PWD/$build/pm"
    api="$SWIFTPM_CUSTOM_LIBS_DIR/ManifestAPI"
    mkdir -p "$api/PackageDescription.swiftmodule"
    ln -sfn "$pm/PluginAPI" "$SWIFTPM_CUSTOM_LIBS_DIR/PluginAPI"
    ln -sfn "$pm/ManifestAPI/CompilerPluginSupport.swiftmodule" "$api/CompilerPluginSupport.swiftmodule"
    ln -sfn "$pm/ManifestAPI/libPackageDescription.dylib" "$api/libPackageDescription.dylib"
    ln -sfn "$manifest/arm64-apple-macos.swiftinterface" "$api/PackageDescription.swiftmodule/arm64-apple-macos.swiftinterface"
fi
swift build --package-path OpenOats --product oats -c release
bin_dir="$(swift build --package-path OpenOats -c release --show-bin-path)"
cp "$bin_dir/oats" "$app/MacOS/oats"
ditto "$base/Contents/Resources" "$app/Resources"
for resource in "$bin_dir"/*.bundle; do
    ditto "$resource" "$app/Resources/$(basename "$resource")"
done
bash scripts/package_workspace_mcp.sh "dist/OpenOats.app"
# Use the same Keychain identity for every local build so macOS can recognize updates.
# CODESIGN_IDENTITY selects a specific certificate when more than one is installed.
if [[ -z "${CODESIGN_IDENTITY:-}" ]]; then
    identities="$(security find-identity -v -p codesigning)"
    CODESIGN_IDENTITY="$(awk -F '"' '$2 == "OpenOats Local Development" && !found++ { split($1, parts, " "); print parts[2] }' <<< "$identities")"
    if [[ -z "$CODESIGN_IDENTITY" ]]; then
        CODESIGN_IDENTITY="$(awk -F '"' '$2 ~ /^(Developer ID Application|Apple Development):/ && !found++ { split($1, parts, " "); print parts[2] }' <<< "$identities")"
    fi
fi
if [[ -z "$CODESIGN_IDENTITY" ]]; then
    CODESIGN_IDENTITY=-
fi
if [[ "$CODESIGN_IDENTITY" == "-" ]]; then
    echo "Using ad-hoc signing. macOS may ask for permissions after rebuilding." >&2
else
    codesign --force --timestamp=none --sign "$CODESIGN_IDENTITY" "$app/MacOS/oats"
fi
codesign --force --timestamp=none --entitlements "$src/OpenOats/OpenOats.entitlements" \
    --sign "$CODESIGN_IDENTITY" "dist/OpenOats.app"
codesign --verify --deep --strict "dist/OpenOats.app"
