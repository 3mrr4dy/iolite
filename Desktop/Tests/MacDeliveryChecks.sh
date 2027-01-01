#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
scratch=$(mktemp -d)
trap 'rm -f "$scratch/check"; rmdir "$scratch"' EXIT
taskpolicy -c utility swiftc -parse-as-library -swift-version 6 Desktop/MacResultDelivery.swift Desktop/Tests/MacDeliveryChecks.swift -o "$scratch/check"
"$scratch/check"
