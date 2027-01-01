#!/bin/sh
# Runs with Command Line Tools alone. Xcode builds and links the full native app in ci.sh.
set -eu
cd "$(dirname "$0")"
out=$(mktemp -d)
bash Tests/check-launch-watch.sh
bash Tests/open-sample.sh 123 Test <<EOF
123 150 30 120 0
EOF
for sample in '123 3478 517 2595 5' '123 2596 526 2337 3' '124 170 10 120 0' \
              '123 50 40 30 0' '123 50 10 60 0' '123 50 10 20' '123 -1 1 1 0' \
              '123 80 10 60 0 extra' '123 80 10 invalid 0'; do
  if printf '%s\n' "$sample" | bash Tests/open-sample.sh 123 Test > /dev/null; then
    echo "Accepted an invalid chat opening sample" >&2
    exit 1
  fi
done
trap 'rm -rf "$out"' EXIT
swiftc -swift-version 6 App/ServerAddress.swift App/PhonePairing.swift App/PhoneSignIn.swift \
    Tests/pairing.swift Tests/signout.swift Tests/main.swift -o "$out/rules"
"$out/rules" ../shared/rules.tsv

# The real PhoneService, with a stand-in for the parts of HermesKit it uses and a server in the process.
swiftc -swift-version 6 -parse-as-library -module-name HermesKit -emit-module -emit-module-path "$out/HermesKit.swiftmodule" \
    -emit-object -o "$out/HermesKit.o" Tests/connect/HermesKit.swift
swiftc -swift-version 6 -parse-as-library -I "$out" App/ServerAddress.swift App/PhonePairing.swift App/PhoneSignIn.swift \
    App/PhoneService.swift Tests/connect/connect.swift "$out/HermesKit.o" -o "$out/connect"
"$out/connect"

# The build refuses a public name the app would ignore (ServerAddress.pairHost).
for host in "" chat.example.com a.b-c.example.xn--p1ai; do bash pair-host.sh "$host"; done
for host in https://chat.example.com chat.example.com/ chat.example.com:443 Chat.example.com '*.example.com' \
    example 203.0.113.7 1.0x7f bot.example.ts.net ts.net chat..example.com -a.example.com chat.example.com. \
    app.localhost ' chat.example.com' 'chat.example.com
evil.example'; do
  if bash pair-host.sh "$host" 2>/dev/null; then echo "Accepted a public name it shouldn't: $host" >&2; exit 1; fi
done
test "$(plutil -extract IOLITE_PAIR_HOST raw Info.plist)" = '$(IOLITE_PAIR_HOST)'
grep -qx 'IOLITE_PAIR_HOST =' Signing.xcconfig

project=UsualBotMobile.xcodeproj/project.pbxproj
plutil -lint -s Info.plist App/PrivacyInfo.xcprivacy "$project"
plutil -convert json -o "$out/project.json" "$project"
python3 - "$out/project.json" <<'PY'
import json, sys
from pathlib import Path
project = json.loads(Path(sys.argv[1]).read_text())
objects = project["objects"]
root = objects[project["rootObject"]]
app = next(objects[t] for t in root["targets"] if objects[t]["name"] == "UsualBotMobile")
products = set(app["packageProductDependencies"])
linked = {objects[f]["productRef"] for b in app["buildPhases"]
          if objects[b]["isa"] == "PBXFrameworksBuildPhase" for f in objects[b]["files"] if "productRef" in objects[f]}
if not products <= linked or not {"HermesKit", "UsualUI"} <= {objects[p]["productName"] for p in products}:
    raise SystemExit("Missing native package link")
for product in products:
    ref = objects[product]["package"]
    package = objects[ref]
    if ref not in root["packageReferences"] or package["isa"] != "XCLocalSwiftPackageReference":
        raise SystemExit("Expected a local package reference")
    path = Path(package["relativePath"])
    if path.name != objects[product]["productName"] or not (path / "Package.swift").is_file():
        raise SystemExit(f"Missing Swift package {path}")
for build in objects[app["buildConfigurationList"]]["buildConfigurations"]:
    if objects[build]["buildSettings"]["IPHONEOS_DEPLOYMENT_TARGET"] != "26.0":
        raise SystemExit("The client must target the same iOS baseline as its packages")
print("Verified HermesKit and UsualUI local product links and iOS 26 target.")
PY

# Parse every iOS-only branch without resolving UIKit or the Swift packages.
"$(xcrun --find swiftc)" -frontend -parse -swift-version 6 -target arm64-apple-ios26.0 App/*.swift
# The macOS SDK includes Catalyst UIKit, but it cannot stand in for iOS-only
# HermesKit/UsualUI APIs. Check the independent address and setup UI here.
sdk=$(xcrun --sdk macosx --show-sdk-path)
swiftc -typecheck -swift-version 6 -warnings-as-errors -target "$(uname -m)-apple-ios26.0-macabi" -sdk "$sdk" \
    -Fsystem "$sdk/System/iOSSupport/System/Library/Frameworks" \
    -I "$sdk/System/iOSSupport/usr/lib/swift" App/ServerAddress.swift App/PhonePairing.swift App/SetupController.swift
echo "Parsed the iOS sources and type-checked the standalone UIKit setup."
