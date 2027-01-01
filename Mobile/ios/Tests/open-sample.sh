#!/bin/bash
# Bash 3.2 on macOS can continue past an unsuccessful [[ ... ]] with errexit.
# Explicitly fail for a stale marker, out-of-order timings or an eagerly loaded profile.
set -eu
read -r owner ms body ready profiles extra || exit 1
[[ -z "$extra" && "$owner" == "$1" && "$owner" =~ ^[1-9][0-9]*$ ]] || exit 1
for field in "$ms" "$body" "$ready" "$profiles"; do
  [[ "$field" =~ ^(0|[1-9][0-9]{0,8})$ ]] || exit 1
done
echo "$2 selection_to_frame_ms=$ms body_ms=$body transcript_ms=$ready profiles=$profiles"
[[ "$body" -le "$ready" && "$ready" -le "$ms" && "$profiles" == 0 ]] || exit 1
