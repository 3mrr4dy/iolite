# Each sample uses a clean installation and only the synthetic demo.
for round in 1 2; do
  for screen in Home Assistant Conversation; do
    xcrun simctl terminate "$udid" "$bundle" 2>/dev/null || true
    xcrun simctl uninstall "$udid" "$bundle"
    xcrun simctl install "$udid" "$app"
    folder="$(xcrun simctl get_app_container "$udid" "$bundle" data)/tmp"
    launched=$(SIMCTL_CHILD_USUALBOT_DEMO="$screen" xcrun simctl launch "$udid" "$bundle")
    if watch "${launched##* }" "$screen-$round" "$folder/Ready"; then
      cat "$folder/LayoutPasses.json"
      echo
    else
      stuck=1
    fi
  done
done
xcrun simctl shutdown "$udid"
exit "$stuck"
