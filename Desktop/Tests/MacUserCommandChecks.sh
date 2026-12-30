#!/bin/bash
# Run harmless commands through the signed user account helper, from a signed, sandboxed app.
# Everything it reads or writes is in new temporary folders. The network checks use loopback only,
# and SSH reads a scratch configuration instead of yours.
set -eu
cd "$(dirname "$0")/../.."
scratch=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$scratch"' EXIT
app="$scratch/Usual Mac User Command Checks.app"
identifier=dev.usualbot.local.usercommandchecks
checks="$app/Contents/MacOS/Checks"
mkdir -p "$app/Contents/MacOS" "$scratch/first" "$scratch/second folder"
taskpolicy -c utility swiftc -swift-version 5 -j 2 -parse-as-library \
    Desktop/MacCommand.swift Desktop/Tests/MacUserCommandChecks.swift -o "$checks"
python3 - "$app" "$scratch" "$identifier" <<'PY'
import pathlib, plistlib, sys
info = dict(CFBundleExecutable="Checks", CFBundleIdentifier=sys.argv[3],
            CFBundleName="Usual Mac User Command Checks", CFBundlePackageType="APPL", CFBundleVersion="1")
pathlib.Path(sys.argv[1], "Contents/Info.plist").write_bytes(plistlib.dumps(info))
ent = {"com.apple.security.app-sandbox": True}
pathlib.Path(sys.argv[2], "checks.plist").write_bytes(plistlib.dumps(ent))
PY
Desktop/CommandService/build.sh "$app" "$identifier" 1
cp "$checks" "$app/Contents/MacOS/Stranger"
codesign --force --sign - --options runtime --identifier "$identifier" "$app/Contents/MacOS/Stranger"
codesign --force --sign - --options runtime --entitlements "$scratch/checks.plist" "$app"
codesign --verify --strict --deep "$app"
sandboxed() { codesign -d --entitlements - --xml "$1" 2>/dev/null | grep -q com.apple.security.app-sandbox; }
sandboxed "$app" && sandboxed "$app/Contents/XPCServices/MacCommands.xpc" ||
    { echo "FAILED the app and project helper must be sandboxed"; exit 1; }
! sandboxed "$app/Contents/XPCServices/MacUserCommands.xpc" ||
    { echo "FAILED the user account helper can't be sandboxed"; exit 1; }

echo "from first" >"$scratch/first/input"
printf '#!/bin/sh\necho "own tool $PWD"\n' >"$scratch/first/tool"
chmod +x "$scratch/first/tool"
ln -s /usr/bin/sudo "$scratch/first/privileged"
printf 'Host scratch-host\n  HostName 127.0.0.1\n  Port 1\n  BatchMode yes\n  IdentityAgent none\n  UserKnownHostsFile /dev/null\n' \
    >"$scratch/first/ssh_config"
printf '\211PNG\r\n\032\n' > "$scratch/first/Screenshot Test PM.png"
printf 'not an image' > "$scratch/first/text.png"
ln -s "Screenshot Test PM.png" "$scratch/first/link.png"
"$checks" --validate
"$checks" --run "$scratch/first" "$scratch/second folder"
# After the run above, a refusal can't be a helper that never worked.
"$app/Contents/MacOS/Stranger" --stranger
[ "$(cat "$scratch/second folder/output")" = "FROM FIRST" ] || { echo "FAILED no output file"; exit 1; }
[ -e "$scratch/first/started" ] || { echo "FAILED the cancelled command never started"; exit 1; }
sleep 8
for name in late cancelled; do
    [ ! -e "$scratch/first/$name" ] || { echo "FAILED a command went on after it was ended: $name"; exit 1; }
done
echo "PASS ended commands left nothing running"

# A command must not outlive the app, even when the app is killed.
marker="48.$$"
"$checks" --abandon "$marker" >/dev/null 2>&1 &
pid=$!
for _ in $(seq 60); do pgrep -f "sleep $marker" >/dev/null && break; sleep 0.25; done
pgrep -f "sleep $marker" >/dev/null || { echo "FAILED the command did not start"; exit 1; }
kill -9 "$pid"
wait "$pid" 2>/dev/null || true
for _ in $(seq 20); do pgrep -f "sleep $marker" >/dev/null || break; sleep 0.25; done
if pgrep -f "sleep $marker" >/dev/null; then echo "FAILED a command outlived the app"; exit 1; fi
echo "PASS commands end with the app"
