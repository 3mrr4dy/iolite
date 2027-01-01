#!/bin/bash
# Build and sign both command helpers inside an app bundle, before the app is signed.
# MacCommands.xpc is sandboxed for project commands. MacUserCommands.xpc has no sandbox:
# it acts as the signed-in person, and answers only the app that contains it.
# Usage: build.sh APP_BUNDLE APP_BUNDLE_IDENTIFIER BUILD_NUMBER [SIGNING_IDENTITY]
set -eu
desktop=$(cd "$(dirname "$0")/.." && pwd)
app=$1 identifier=$2 build=$3 identity=${4:--}

# helper NAME SUFFIX DISPLAY_NAME ENTITLEMENTS_OR_EMPTY SWIFTC_ARGUMENTS...
helper() {
    local name=$1 suffix=$2 display=$3 entitlements=$4
    shift 4
    local bundle="$app/Contents/XPCServices/$name.xpc"
    local plist="$bundle/Contents/Info.plist"
    mkdir -p "$bundle/Contents/MacOS"
    if [ "${IOLITE_PUBLIC_PACKAGE:-}" = 1 ]; then set -- -D PUBLIC_IOLITE -debug-prefix-map "$desktop=/src/Desktop" "$@"; fi
    taskpolicy -c utility swiftc -swift-version 5 -O -j 1 "$@" "$desktop/MacCommand.swift" \
        "$desktop/CommandService/main.swift" -o "$bundle/Contents/MacOS/$name"
    plutil -create xml1 "$plist"
    plutil -insert CFBundleExecutable -string "$name" "$plist"
    plutil -insert CFBundleIdentifier -string "$identifier.$suffix" "$plist"
    plutil -insert CFBundleName -string "$display" "$plist"
    plutil -insert CFBundlePackageType -string 'XPC!' "$plist"
    plutil -insert CFBundleVersion -string "$build" "$plist"
    plutil -insert LSMinimumSystemVersion -string 26.0 "$plist"
    plutil -insert XPCService -json '{"ServiceType":"Application"}' "$plist"
    codesign --force --sign "$identity" --options runtime ${entitlements:+--entitlements "$entitlements"} "$bundle"
    codesign --verify --strict "$bundle"
}

helper MacCommands commands "Mac Commands" "$desktop/CommandService/Sandbox.entitlements"
helper MacUserCommands usercommands "Mac User Commands" "" -D USER_ACCOUNT \
    "$desktop/MacWindowActions.swift" "$desktop/MacWindowTree.swift" "$desktop/MacWindowReport.swift" "$desktop/MacPressSequence.swift" "$desktop/WindowInput.swift" "$desktop/WebAppHost.swift" "$desktop/MacAccountFile.swift" "$desktop/MacApplications.swift" "$desktop/MacProjectFiles.swift" \
    "$desktop/MacTaskAction.swift"
