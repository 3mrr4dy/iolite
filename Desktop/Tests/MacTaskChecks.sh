#!/bin/bash
# Run only synthetic fixtures by default, including commands in the signed helper.
# --probe-utilities also runs the four read-only system utilities without
# displaying, saving or sharing their output. --probe-approval drives the sheets.
set -eu
cd "$(dirname "$0")/../.."
scratch=$(mktemp -d /private/tmp/iolite-tasks.XXXXXXXX)
trap 'rm -rf "$scratch"' EXIT
app="$scratch/Usual Mac Task Checks.app"
mkdir -p "$app/Contents/MacOS"
taskpolicy -c utility swiftc -swift-version 5 -D MAC_TASK_CHECKS -parse-as-library \
    Desktop/MacWindowActions.swift Desktop/MacWindowTree.swift Desktop/MacWindowReport.swift Desktop/MacPressSequence.swift Desktop/WindowInput.swift Desktop/WebAppHost.swift Desktop/WindowSnapshot.swift Desktop/MacAccountFile.swift Desktop/MacApplications.swift Desktop/MacCommand.swift Desktop/MacPolicy.swift Desktop/MacProjectFiles.swift \
    Desktop/MacTaskAction.swift Desktop/MacTasks.swift Desktop/Tests/MacTaskChecks.swift -o "$app/Contents/MacOS/Checks"
python3 - "$app" "$scratch" <<'PY'
import pathlib, plistlib, sys
info = dict(CFBundleExecutable="Checks", CFBundleIdentifier="dev.usualbot.local.taskchecks",
            CFBundleName="Usual Mac Task Checks", CFBundlePackageType="APPL", CFBundleVersion="1")
pathlib.Path(sys.argv[1], "Contents/Info.plist").write_bytes(plistlib.dumps(info))
ent = plistlib.loads(pathlib.Path("Config/UsualBot-macOS.entitlements").read_bytes())
ent["com.apple.security.files.bookmarks.app-scope"] = True
for key in ("com.apple.security.application-groups", "com.apple.security.network.server"):
    ent.pop(key, None)
pathlib.Path(sys.argv[2], "checks.plist").write_bytes(plistlib.dumps(ent))
PY
Desktop/CommandService/build.sh "$app" dev.usualbot.local.taskchecks 1
codesign --force --sign - --options runtime --entitlements "$scratch/checks.plist" "$app"
codesign --verify --strict --deep "$app"
mkdir "$scratch/External folder"
if [[ "${1:-}" == "--probe-foreground" ]]; then
    # Second, isolated process. Only this fixture may be raised during the probe.
    target="$scratch/Window.app"
    mkdir -p "$target/Contents/MacOS"
    export IOLITE_TARGET_FIXTURE="dev.example.iolite.foreground$$"
    cat > "$scratch/fixture.swift" <<'SWIFT'
import AppKit
let app = NSApplication.shared
app.setActivationPolicy(.regular)
let w = NSWindow(contentRect:NSRect(x:20,y:80,width:380,height:160),styleMask:.titled,backing:.buffered,defer:false)
w.title = "iolite · temporary focus target"
w.orderBack(nil)
DispatchQueue.main.asyncAfter(deadline:.now()+20){ exit(0) }
app.run()
SWIFT
    cp "$app/Contents/Info.plist" "$target/Contents/Info.plist"
    plutil -replace CFBundleIdentifier -string "$IOLITE_TARGET_FIXTURE" "$target/Contents/Info.plist"
    taskpolicy -c utility swiftc "$scratch/fixture.swift" -o "$target/Contents/MacOS/Checks"
    codesign --force -s - "$target"
    "$target/Contents/MacOS/Checks" &
    child=$!
    trap 'kill "$child" 2>/dev/null || true; rm -rf "$scratch"' EXIT
    sleep 1
fi
IOLITE_CHECK_FOLDER="$scratch/External folder" "$app/Contents/MacOS/Checks" "$@"

if [[ "${1:-}" == "--probe-foreground" ]]; then exit 0; fi

# A command must not outlive the app, even when the app is killed.
marker="47.$$"
"$app/Contents/MacOS/Checks" --abandon "$marker" >/dev/null 2>&1 &
pid=$!
for _ in $(seq 60); do pgrep -f "sleep $marker" >/dev/null && break; sleep 0.25; done
pgrep -f "sleep $marker" >/dev/null || { echo "FAILED the command did not start"; exit 1; }
kill -9 "$pid"
wait "$pid" 2>/dev/null || true
for _ in $(seq 20); do pgrep -f "sleep $marker" >/dev/null || break; sleep 0.25; done
if pgrep -f "sleep $marker" >/dev/null; then echo "FAILED a command outlived the app"; exit 1; fi
echo "PASS commands end with the app"
