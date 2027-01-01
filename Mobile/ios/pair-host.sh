#!/bin/bash
# Refuses an IOLITE_PAIR_HOST the app would ignore. Empty is fine: private tailnet names only.
# The app applies the same rule (ServerAddress.pairHost).
set -euo pipefail
host=${1-}
[[ -z $host ]] && exit 0
label='[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?'
if [[ ${#host} -gt 253 || ! $host =~ ^($label\.)+[a-z]([a-z0-9-]{0,61}[a-z0-9])?$ ||
  $host == ts.net || $host == *.ts.net || $host == *.localhost ]]; then
  echo "IOLITE_PAIR_HOST must be one lowercase DNS name, like chat.example.com" >&2
  exit 2
fi
