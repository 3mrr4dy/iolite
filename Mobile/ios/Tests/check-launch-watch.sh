#!/bin/bash
# Test the host-side launch detector against short-lived fixtures, without a simulator.
set -euo pipefail
cd "$(dirname "$0")"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
xcrun --sdk macosx clang -Wall -Wextra -Werror launch-watch.c -o "$work/watch"
sleep 0.4 &
old=$!
echo 1 >"$work/Ready"
if "$work/watch" "$old" Previous "$work/Ready" "$work/trace" >"$work/negative"; then exit 1; fi
wait "$old"
sleep 1 &
current=$!
echo "$current" >"$work/Ready"
"$work/watch" "$current" Matching "$work/Ready" "$work/trace"
wait "$current"
test ! -e "$work/trace"
