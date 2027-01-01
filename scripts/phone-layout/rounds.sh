# Each sample uses a clean installation and only the synthetic demo.
for round in 1 2 3; do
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
      # Report property names and counts only. The raw log stays in the runner's scratch folder.
      if [ -f "$trace" ]; then
        python3 - "$trace" <<'PY'
import collections, re, sys
counts = collections.Counter()
with open(sys.argv[1], errors="replace") as lines:
    for line in lines:
        if 'ThreadPane' in line:
            reasons = re.findall(r'(?<!\w)(?:@self|@identity|@dependencies|_[a-zA-Z][a-zA-Z0-9_]*)\b', line)
            counts.update(reasons or ["unknown"])
print("ThreadPane changes", dict(counts))
PY
      fi
    else
      stuck=1
    fi
  done
done
xcrun simctl shutdown "$udid"
exit "$stuck"
