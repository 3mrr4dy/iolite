#!/bin/bash
# Isolated macOS UI check. --login additionally checks an already-running
# private relay's login form without attempting to log in.
set -eu
cd "$(dirname "$0")/.."
if [ "${1:-}" = --settings ]; then
  export VITE_USUALBOT_PHONE_ORIGIN=https://demo.private.ts.net
fi
python3 Desktop/build.py --checks
app="build/SharedMac/dist/iolite QA.app/Contents/MacOS/UsualBot"
if [ "${1:-}" = --settings ]; then
  "$app" --demo --check-settings -DesktopQuickMessageHotKey NO -DesktopZoom 1
elif [ "${1:-}" = --resize ]; then
  "$app" --demo --check-resize -DesktopQuickMessageHotKey NO -DesktopZoom 1
elif [ "${1:-}" = --background ]; then
  "$app" --demo --check-header --check-background -DesktopQuickMessageHotKey NO -DesktopZoom 1
elif [ "${1:-}" = --header ]; then
  "$app" --demo --check-header -DesktopQuickMessageHotKey NO -DesktopZoom 1
else
  "$app" --demo -DesktopQuickMessageHotKey NO -DesktopZoom 1
fi
if [ "${1:-}" = --login ]; then
  "$app" --demo --check-close-hidden -DesktopQuickMessageHotKey NO -DesktopZoom 1
  "$app" --check-login -DesktopQuickMessageHotKey NO
fi
