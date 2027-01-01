#!/bin/sh
set -eu
cd "$(dirname "$0")"
./start
if [ -d iolite.app ]; then
  # Public builds have no embedded operator address. Only use this installation's configured origin.
  dir="$HOME/Library/Containers/app.iolite.desktop/Data/Library/Application Support/UsualBot"
  if [ -d "$HOME/Library/Containers/app.iolite.desktop/Data/Library" ]; then
    mkdir -p "$dir"
    address=$(docker compose exec -T gateway sh -c 'if test -f /opt/data/.iolite-phone-origin; then cat /opt/data/.iolite-phone-origin; fi')
    tmp=$(mktemp "$dir/address.XXXXXX")
    printf '%s' "$address" > "$tmp"
    mv -f "$tmp" "$dir/phone-origin"
  fi
  open "$PWD/iolite.app"
else
  open http://localhost:9186
fi
