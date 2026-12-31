#!/bin/bash
# Reads, presses and fills controls only in a throwaway window that the checks open themselves.
# No other app is read or changed, and no permission is asked for or granted.
set -eu
cd "$(dirname "$0")/../.."
scratch=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$scratch"' EXIT
taskpolicy -c utility swiftc -swift-version 5 -j 2 -parse-as-library \
    Desktop/MacCommand.swift Desktop/MacWindowActions.swift Desktop/MacWindowTree.swift Desktop/MacWindowReport.swift Desktop/MacPressSequence.swift Desktop/WindowInput.swift Desktop/WebAppHost.swift Desktop/Tests/MacWindowChecks.swift Desktop/Tests/MacBrowserChecks.swift -o "$scratch/Checks"
taskpolicy -c utility "$scratch/Checks"
