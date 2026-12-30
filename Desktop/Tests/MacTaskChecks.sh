#!/bin/bash
# Run only synthetic fixtures by default. --probe-utilities also runs the four
# read-only system utilities without displaying, saving or sharing their output.
set -eu
cd "$(dirname "$0")/../.."
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
app="$scratch/Usual Mac Task Checks.app"
mkdir -p "$app/Contents/MacOS"
taskpolicy -c utility swiftc -swift-version 5 -D MAC_TASK_CHECKS -parse-as-library \
    Desktop/MacTaskAction.swift Desktop/MacTasks.swift Desktop/Tests/MacTaskChecks.swift -o "$app/Contents/MacOS/Checks"
python3 - "$app" "$scratch" <<'PY'
import pathlib, plistlib, sys
info = dict(CFBundleExecutable="Checks", CFBundleIdentifier="dev.usualbot.local.taskchecks",
            CFBundleName="Usual Mac Task Checks", CFBundlePackageType="APPL", CFBundleVersion="1")
pathlib.Path(sys.argv[1], "Contents/Info.plist").write_bytes(plistlib.dumps(info))
ent = plistlib.loads(pathlib.Path("Config/UsualBot-macOS.entitlements").read_bytes())
for key in ("com.apple.security.application-groups", "com.apple.security.network.server"):
    ent.pop(key, None)
pathlib.Path(sys.argv[2], "checks.plist").write_bytes(plistlib.dumps(ent))
PY
codesign --force --sign - --options runtime --entitlements "$scratch/checks.plist" "$app"
codesign --verify --strict --deep "$app"
"$app/Contents/MacOS/Checks" "$@"
