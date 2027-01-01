# Each sample uses a clean installation and only the synthetic demo.
for round in 1 2 3; do
  for screen in Home Assistant Conversation; do
    if [[ $round != 1 && $screen == Home ]]; then continue; fi
    xcrun simctl terminate "$udid" "$bundle" 2>/dev/null || true
    xcrun simctl uninstall "$udid" "$bundle"
    xcrun simctl install "$udid" "$app"
    folder="$(xcrun simctl get_app_container "$udid" "$bundle" data)/tmp"
    trace="$work/$screen-$round.txt"
    launched=$(SIMCTL_CHILD_USUALBOT_DEMO="$screen" xcrun simctl launch --stdout="$trace" "$udid" "$bundle")
    if watch "${launched##* }" "$screen-$round" "$folder/Ready"; then
      cat "$folder/LayoutPasses.json"
      echo
      # Report property names and counts only. The raw log stays in the runner's scratch folder.
      if [ -s "$trace" ]; then
        LC_ALL=C sed -nE 's/^ThreadPane: ([@a-zA-Z_.,0-9 ]+) changed\.$/\1/p' "$trace" | sort | uniq -c
      fi
    else
      stuck=1
    fi
  done
done
xcrun simctl shutdown "$udid"
exit "$stuck"
