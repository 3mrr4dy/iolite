# Each sample uses a clean installation and only the synthetic demo.
repeated=0
for round in 1 2 3 4 5; do
  for screen in Home Assistant Conversation; do
    if [[ $round != 1 && $screen == Home ]]; then continue; fi
    xcrun simctl terminate "$udid" "$bundle" 2>/dev/null || true
    xcrun simctl uninstall "$udid" "$bundle"
    xcrun simctl install "$udid" "$app"
    folder="$(xcrun simctl get_app_container "$udid" "$bundle" data)/tmp"
    trace="$folder/ViewChanges"
    launched=$(SIMCTL_CHILD_USUALBOT_DEMO="$screen" xcrun simctl launch "$udid" "$bundle")
    if watch "${launched##* }" "$screen-$round" "$folder/Ready"; then
      cat "$folder/LayoutPasses.json"
      echo
      if python3 -c 'import json,sys; sys.exit(json.load(open(sys.argv[1])).get("ThreadPane", 0) < 12)' "$folder/LayoutPasses.json"; then
        repeated=1
      fi
      # Report property names and counts only. The raw log stays in the runner's scratch folder.
      if [ -f "$trace" ]; then
        python3 - "$trace" "$folder/WriterFrames.json" "$app" <<'PY'
import collections, json, os, re, subprocess, sys
counts = collections.Counter()
with open(sys.argv[1], errors="replace") as lines:
    for line in lines:
        if 'ThreadPane' in line:
            reasons = re.findall(r'(?<!\w)(?:@self|@identity|@dependencies|_[a-zA-Z][a-zA-Z0-9_]*)\b', line)
            counts.update(reasons or ["unknown"])
print("ThreadPane changes", dict(counts))
# Print only Swift source locations in this project. The scratch traces never leave the runner.
with open(sys.argv[2]) as source:
    stacks = collections.Counter(tuple(row) for row in json.load(source))
for (name, base, *frames), total in stacks.items():
    if name not in {"UsualBotMobile.debug.dylib", "UsualBotMobile"}:
        continue
    if not all(re.fullmatch("[0-9a-f]+", item) for item in [base] + frames):
        continue
    built = os.path.join(sys.argv[3], name)
    output = subprocess.run(["xcrun", "atos", "-o", built, "-arch", "arm64", "-l", "0x"+base,
                             *("0x"+item for item in frames)], capture_output=True, text=True, timeout=12)
    print("Writer", total, re.findall(r"([\w+-]+\.swift:\d+)", output.stdout))
PY
      fi
    else
      stuck=1
    fi
  done
  if [[ $round -ge 3 && $repeated == 1 ]]; then break; fi
done
xcrun simctl shutdown "$udid"
exit "$stuck"
