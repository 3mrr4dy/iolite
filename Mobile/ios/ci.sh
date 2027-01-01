#!/bin/bash
# Build the native client with both local Swift packages, without an Apple identity.
set -euo pipefail
cd "$(dirname "$0")/../.."
case "${1:-}" in
  device|device-local) sdk=iphoneos; config=Release; destination="generic/platform=iOS" ;;
  simulator) sdk=iphonesimulator; config=Debug; destination="generic/platform=iOS Simulator" ;;
  *) echo "Expected device, device-local or simulator" >&2; exit 2 ;;
esac
# Only the owner's own build names a public server. The others never carry one.
pair_host=""
draft_move=""
if [[ $1 == device-local ]]; then
  pair_host=${IOLITE_PAIR_HOST:-}
  bash Mobile/ios/pair-host.sh "$pair_host"
  draft_move=${IOLITE_DRAFT_MOVE:-}
  if [[ -n "$draft_move" ]]; then
    [[ -n "$pair_host" && "$draft_move" =~ ^[0-9a-f]{64}$ ]] || exit 2
  fi
fi
out="$PWD/build/ios-$1"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$out"
derived="$work/derived"
build_number=$((100 + ${GITHUB_RUN_NUMBER:-1}))
builder=(xcodebuild)
if [[ $1 == device-local ]]; then
  # The private Cloud preview covers layout. Use a single native worker for packaging.
  derived="$PWD/build/LocalPhone"
  build_number=$(date +%Y%m%d%H%M)
  builder=(nice -n 12 taskpolicy -c utility xcodebuild -jobs 1 SWIFT_OPTIMIZATION_LEVEL=-O
    SWIFT_COMPILATION_MODE=incremental ENABLE_DEBUG_DYLIB=NO DEBUG_INFORMATION_FORMAT=dwarf
    GCC_GENERATE_DEBUGGING_SYMBOLS=NO)
fi
"${builder[@]}" -quiet -project Mobile/ios/UsualBotMobile.xcodeproj -scheme UsualBotMobile \
  -sdk "$sdk" -configuration "$config" -destination "$destination" -derivedDataPath "$derived" \
  ARCHS=arm64 ONLY_ACTIVE_ARCH=NO CODE_SIGNING_ALLOWED=NO CURRENT_PROJECT_VERSION="$build_number" \
  IOLITE_PAIR_HOST="$pair_host" IOLITE_DRAFT_MOVE="$draft_move" build
app="$derived/Build/Products/$config-$sdk/UsualBotMobile.app"
bundle=$(plutil -extract CFBundleIdentifier raw "$app/Info.plist")
test "$bundle" = dev.usualbot.local.UsualBotMobile
test "$(plutil -extract CFBundleSupportedPlatforms.0 raw "$app/Info.plist")" = "$([ "$sdk" = iphoneos ] && echo iPhoneOS || echo iPhoneSimulator)"
built_host=$(plutil -extract IOLITE_PAIR_HOST raw "$app/Info.plist") || built_host=""
test "$built_host" = "$pair_host"
built_move=$(plutil -extract IOLITE_DRAFT_MOVE raw "$app/Info.plist") || built_move=""
test "$built_move" = "$draft_move"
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
# The host records the process's peak, plus a stack during a spike instead of only after a hang.
xcrun --sdk macosx clang -Wall -Wextra -Werror Mobile/ios/Tests/launch-watch.c -o "$work/watch"
watch() {
  local pid=$1 name=$2 ready=$3
  [[ "$pid" =~ ^[0-9]+$ ]] || return 1
  "$work/watch" "$pid" "$name" "$ready" "$out/$name-opening.txt" && return 0
  sample "$pid" 2 -file "$out/$name-stuck.txt" > /dev/null 2>&1 || true
  return 1
}
for screen in Home Assistant HomeLight Bots Routines RoutineReply Drawer Composer ModelMenu Model Conversation Session SessionLight AssistantLight; do
  xcrun simctl terminate "$udid" "$bundle" || true
  case "$screen" in
    *Light) xcrun simctl ui "$udid" appearance light ;;
    *) xcrun simctl ui "$udid" appearance dark ;;
  esac
  # A connected workspace may still be on Home. The chat itself must have its transcript.
  case "${screen%Light}" in
    Assistant|Conversation|Session) marker=ChatReady ;;
    RoutineReply) marker=ReplyReady ;;
    *) marker=Ready ;;
  esac
  ready="$(xcrun simctl get_app_container "$udid" "$bundle" data)/tmp/$marker"
  rm -f "$ready"
  launched=$(SIMCTL_CHILD_USUALBOT_DEMO="${screen%Light}" xcrun simctl launch "$udid" "$bundle")
  pid=${launched##* }
  if ! watch "$pid" "$screen" "$ready"; then
    stuck=1
    continue
  fi
  # The root is ready before the demo's tab, keyboard and model menu transitions.
  case "$screen" in
    ModelMenu|Model|Composer) sleep 5 ;;
    *) sleep 3 ;;
  esac
  if ! kill -0 "$pid" 2>/dev/null; then stuck=1; continue; fi
  xcrun simctl io "$udid" screenshot "$out/$screen.png"
  test -s "$out/$screen.png"
done
# Start on Home. Unlike watch's launch time, the second field is measured inside
# the app from choosing the chat until the frame with its transcript commits.
for screen in OpenBot OpenSession; do
  xcrun simctl terminate "$udid" "$bundle" || true
  ready="$(xcrun simctl get_app_container "$udid" "$bundle" data)/tmp/ChatReady"
  profile="$(dirname "$ready")/ProfileReady"
  rm -f "$ready" "$profile"
  launched=$(SIMCTL_CHILD_USUALBOT_DEMO="$screen" xcrun simctl launch "$udid" "$bundle")
  pid=${launched##* }
  if ! watch "$pid" "$screen" "$ready"; then
    stuck=1
    continue
  fi
  read -r owner ms body ready_ms profiles < "$ready"
  [[ "$owner" == "$pid" && "$ms" =~ ^[0-9]+$ ]]
  [[ "$body" =~ ^[0-9]+$ && "$ready_ms" =~ ^[0-9]+$ && "$profiles" =~ ^[0-9]+$ ]]
  echo "$screen selection_to_frame_ms=$ms body_ms=$body transcript_ms=$ready_ms profiles=$profiles"
  [[ "$body" -le "$ready_ms" && "$ready_ms" -le "$ms" && "$profiles" == 0 ]]
  watch "$pid" "$screen-profile" "$profile"
  sleep 1
  xcrun simctl io "$udid" screenshot "$out/$screen-profile.png"
  test -s "$out/$screen-profile.png"
done
# Each chat again on a fresh install, as its first opening is the one that sometimes swells.
rounds=1
if [[ "${IOS_STRESS:-false}" == true ]]; then rounds=7; fi
for (( round = 1; round <= rounds; round++ )); do
  for screen in Conversation Assistant; do
    if (( SECONDS > 1800 )); then echo "Launch checks incomplete" >&2; stuck=1; break 2; fi
    xcrun simctl terminate "$udid" "$bundle" || true
    xcrun simctl uninstall "$udid" "$bundle"
    xcrun simctl install "$udid" "$app"
    ready="$(xcrun simctl get_app_container "$udid" "$bundle" data)/tmp/ChatReady"
    launched=$(SIMCTL_CHILD_USUALBOT_DEMO="$screen" xcrun simctl launch "$udid" "$bundle")
    watch "${launched##* }" "$screen-$round" "$ready" || stuck=1
  done
done
ditto -c -k --keepParent "$app" "$out/UsualBot-Simulator.zip"
xcrun simctl shutdown "$udid"
exit "$stuck"
