#!/bin/bash
# Opens only throwaway fixture apps, from a sandboxed harness. The fixture takes
# the front for a moment. No installed app is opened, activated or changed.
set -eu
cd "$(dirname "$0")/../.."
# Launch Services ignores apps in the temporary folder.
mkdir -p build
scratch=$(cd "$(mktemp -d build/applications.XXXXXX)" && pwd -P)
# The fixture writes here: on an external disk, macOS would ask the person first.
logs=$(mktemp -d)
register=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
fixture="dev.usualbot.local.fixture$$"
inside="$scratch/Allowed/Fixture.app"
outside="$scratch/Elsewhere/Fixture.app"
finish() {
    # The scratch path is unique, so this stops only what was built here.
    pkill -f "^$scratch/" || true
    for app in "$inside" "$outside"; do "$register" -u "$app" >/dev/null 2>&1 || true; done
    rm -rf "$scratch" "$logs"
}
trap finish EXIT

cat > "$scratch/Fixture.swift" <<SWIFT
import AppKit
let log = "$logs/" + Bundle.main.bundleIdentifier!
let lines = ["started"] + CommandLine.arguments.dropFirst()
try! lines.joined(separator: "\\n").write(toFile: log, atomically: true, encoding: .utf8)
let app = NSApplication.shared
app.setActivationPolicy(Bundle.main.bundleIdentifier!.hasSuffix(".outside") ? .regular : .accessory)
DispatchQueue.main.asyncAfter(deadline: .now() + 60) { exit(0) }
app.run()
SWIFT

bundle() { # app, identifier
    mkdir -p "$1/Contents/MacOS"
    python3 - "$1" "$2" <<'PY'
import pathlib, plistlib, sys
info = dict(CFBundleExecutable="Main", CFBundleIdentifier=sys.argv[2], CFBundleName="Usual Checks",
            CFBundlePackageType="APPL", CFBundleVersion="1", LSUIElement=True)
pathlib.Path(sys.argv[1], "Contents/Info.plist").write_bytes(plistlib.dumps(info))
PY
}
bundle "$inside" "$fixture"
bundle "$outside" "$fixture.outside"
checks="$scratch/Checks.app"
bundle "$checks" dev.usualbot.local.applicationchecks
taskpolicy -c utility swiftc -swift-version 5 "$scratch/Fixture.swift" -o "$inside/Contents/MacOS/Main" &
fixture_build=$!
taskpolicy -c utility swiftc -swift-version 5 -D MAC_APPLICATION_CHECKS -parse-as-library \
    Desktop/MacApplications.swift Desktop/Tests/MacApplicationsChecks.swift -o "$checks/Contents/MacOS/Main"
wait "$fixture_build"
cp "$inside/Contents/MacOS/Main" "$outside/Contents/MacOS/Main"
for app in "$inside" "$outside"; do
    codesign --force --sign - "$app"
    "$register" -f "$app"
done

# The same entitlements as Desktop/build.py.
python3 - "$scratch/checks.plist" <<'PY'
import pathlib, plistlib, sys
ent = plistlib.loads(pathlib.Path("Config/UsualBot-macOS.entitlements").read_bytes())
ent["com.apple.security.files.bookmarks.app-scope"] = True
for key in ("com.apple.security.application-groups", "com.apple.security.network.server"):
    ent.pop(key, None)
pathlib.Path(sys.argv[1]).write_bytes(plistlib.dumps(ent))
PY
codesign --force --sign - --options runtime --entitlements "$scratch/checks.plist" "$checks"
"$checks/Contents/MacOS/Main" "$scratch/Allowed" "$fixture" "$fixture.outside"

[ "$(grep -c '' "$logs/$fixture" || true)" -le 1 ] || { echo "FAILED the app received arguments"; exit 1; }
[ -s "$logs/$fixture" ] || { echo "FAILED the app did not start"; exit 1; }
[ ! -e "$logs/$fixture.outside" ] || { echo "FAILED an app outside the allowed folder started"; exit 1; }
echo "PASS the app started without arguments, and nothing else started"
open -g "$outside"
"$checks/Contents/MacOS/Main" "$scratch/Allowed" "$fixture" "$fixture.outside" --running
