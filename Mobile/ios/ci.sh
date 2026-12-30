#!/bin/bash
# Build the native client with both local Swift packages, without an Apple identity.
set -euo pipefail
cd "$(dirname "$0")/../.."
case "${1:-}" in
  device) sdk=iphoneos; config=Release; destination="generic/platform=iOS" ;;
  simulator) sdk=iphonesimulator; config=Debug; destination="generic/platform=iOS Simulator" ;;
  *) echo "Expected device or simulator" >&2; exit 2 ;;
esac
out="$PWD/build/ios-$1"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$out"
xcodebuild -quiet -project Mobile/ios/UsualBotMobile.xcodeproj -scheme UsualBotMobile \
  -sdk "$sdk" -configuration "$config" -destination "$destination" -derivedDataPath "$work/derived" \
  ARCHS=arm64 ONLY_ACTIVE_ARCH=NO CODE_SIGNING_ALLOWED=NO CURRENT_PROJECT_VERSION="$((100 + ${GITHUB_RUN_NUMBER:-1}))" build
app="$work/derived/Build/Products/$config-$sdk/UsualBotMobile.app"
bundle=$(plutil -extract CFBundleIdentifier raw "$app/Info.plist")
test "$bundle" = dev.usualbot.local.UsualBotMobile
test "$(plutil -extract CFBundleSupportedPlatforms.0 raw "$app/Info.plist")" = "$([ "$sdk" = iphoneos ] && echo iPhoneOS || echo iPhoneSimulator)"
test -f "$app/PrivacyInfo.xcprivacy"
test -f "$app/Assets.car"
test "$(plutil -extract MinimumOSVersion raw "$app/Info.plist")" = 26.0
# The UI package's processed assets must travel with the app in both archives.
for resource in Assets.car ServiceMarks.json hermes-mark.png live-call.html live-wire.js; do
  if [[ -z "$(find "$app" -path "*.bundle/$resource" -type f -size +0 -print -quit)" ]]; then
    echo "Missing UsualUI resource: $resource" >&2
    exit 1
  fi
done
xcrun lipo "$app/UsualBotMobile" -verify_arch arm64
if [ "$sdk" = iphoneos ]; then
  mkdir "$work/Payload"
  ditto "$app" "$work/Payload/UsualBotMobile.app"
  ditto -c -k --norsrc --keepParent "$work/Payload" "$out/UsualBot-unsigned.ipa"
  cd "$out"
  unzip -tq UsualBot-unsigned.ipa
  shasum -a 256 UsualBot-unsigned.ipa > SHA256SUMS
  exit 0
fi

# Pick an available iPhone from the installed runtimes, without relying on a device name.
udid=$(xcrun simctl list devices available -j | python3 -c '
import json,re,sys
rows=[]
# A runtime can carry a model after its version, as iOS-27-1-iPhone19-4 does.
for runtime,devices in json.load(sys.stdin)["devices"].items():
    found=re.search(r"\.iOS-(\d+)-(\d+)",runtime)
    if not found or int(found[1])<26: continue
    rows+=[((int(found[1]),int(found[2])),device["udid"],device["name"]) for device in devices
           if device["name"].startswith("iPhone") and device.get("isAvailable")]
if not rows: raise SystemExit("No iPhone Simulator with iOS 26 or later installed")
# The screenshots are reviewed at the size of an ordinary iPhone, not a folding one.
rows=[row for row in rows if "Duo" not in row[2]] or rows
version,udid,name=max(rows)
print(name,version,file=sys.stderr)
print(udid)')
codesign --force --sign - "$app"
xcrun simctl bootstatus "$udid" -b
# Its first keyboard is a page about sliding to type.
xcrun simctl spawn "$udid" defaults write com.apple.keyboard.preferences DidShowContinuousPathIntroduction -bool true
xcrun simctl install "$udid" "$app"
launched=$(xcrun simctl launch "$udid" "$bundle")
echo "$launched"
pid=${launched##* }
[[ "$pid" =~ ^[0-9]+$ ]]
sleep 15
kill -0 "$pid"
xcrun simctl io "$udid" screenshot "$out/First-launch.png"
test -s "$out/First-launch.png"
stuck=0
for screen in Home Assistant HomeLight Bots Routines Drawer Composer ModelMenu Model Conversation Session SessionLight AssistantLight; do
  xcrun simctl terminate "$udid" "$bundle"
  case "$screen" in
    *Light) xcrun simctl ui "$udid" appearance light ;;
    *) xcrun simctl ui "$udid" appearance dark ;;
  esac
  ready="$(xcrun simctl get_app_container "$udid" "$bundle" data)/tmp/Ready"
  rm -f "$ready"
  launched=$(SIMCTL_CHILD_USUALBOT_DEMO="${screen%Light}" xcrun simctl launch "$udid" "$bundle")
  pid=${launched##* }
  # Hosted simulators can take a minute to draw the first screen, so wait for it, not for a time.
  for (( second = 0; second < 90; second++ )); do
    if [[ -e "$ready" ]] || ! kill -0 "$pid"; then break; fi
    # What it's busy with while it's still busy.
    if (( second == 15 || second == 40 )); then
      sample "$pid" 2 -file "$out/$screen-slow-$second.txt" > /dev/null || true
    fi
    sleep 1
  done
  echo "$screen: ${second}s, $(($(ps -o rss= -p "$pid" || echo 0) / 1024)) MB"
  if [[ ! -e "$ready" ]]; then
    stuck=1
    echo "$screen never appeared" >&2
    sample "$pid" 3 -file "$out/$screen-stuck.txt" > /dev/null || true
  fi
  sleep 9
  kill -0 "$pid" || stuck=1
  xcrun simctl io "$udid" screenshot "$out/$screen.png"
  test -s "$out/$screen.png"
done
# A chat sometimes takes gigabytes as it opens (docs/agents/known-issues.md): open two of them again
# and again, and keep what holds the memory the first times it happens.
swollen=0
for round in 1 2 3 4 5 6; do
  for screen in Conversation Assistant; do
    xcrun simctl terminate "$udid" "$bundle"
    ready="$(xcrun simctl get_app_container "$udid" "$bundle" data)/tmp/Ready"
    rm -f "$ready"
    launched=$(SIMCTL_CHILD_USUALBOT_DEMO="$screen" SIMCTL_CHILD_MallocStackLogging=lite \
      xcrun simctl launch "$udid" "$bundle")
    pid=${launched##* }
    began=$SECONDS
    sizes=""
    looked=0
    while (( SECONDS - began < 60 )) && ! [[ -e "$ready" ]]; do
      size=$(($(ps -o rss= -p "$pid" || echo 0) / 1024))
      sizes+=" $size"
      if (( size > 900 && looked == 0 && swollen < 3 )); then
        looked=1
        swollen=$((swollen + 1))
        name="$out/$screen-$round"
        kill -STOP "$pid"
        vmmap -summary "$pid" > "$name-regions.txt" 2>&1 || true
        heap -s "$pid" 2>&1 | head -80 > "$name-heap.txt" || true
        malloc_history "$pid" -allBySize 2>&1 | head -c 400000 > "$name-stacks.txt" || true
        kill -CONT "$pid"
      fi
      sleep 0.5
    done
    echo "$screen $round: $((SECONDS - began))s, MB:$sizes"
  done
done
ditto -c -k --keepParent "$app" "$out/UsualBot-Simulator.zip"
xcrun simctl shutdown "$udid"
exit "$stuck"
