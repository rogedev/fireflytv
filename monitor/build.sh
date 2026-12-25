#!/bin/bash
# Tests and builds "Fire TV Monitor.app" in this folder.
set -euo pipefail
cd "$(dirname "$0")"
unset SDKROOT
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
swiftc="xcrun --sdk macosx swiftc -swift-version 5 -target $(uname -m)-apple-macosx14.0"
app="$tmp/Fire TV Monitor.app/Contents"; mkdir -p "$app/MacOS"
$swiftc Core.swift Fixes.swift Discovery.swift Tests.swift -parse-as-library -o "$tmp/tests" & t=$!
$swiftc -O Core.swift Fixes.swift Discovery.swift Sheets.swift App.swift -parse-as-library -o "$app/MacOS/FireTVMonitor" & b=$!
wait $t; wait $b
"$tmp/tests"
cat > "$app/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>FireTVMonitor</string>
<key>CFBundleIdentifier</key><string>local.firefly.monitor</string>
<key>CFBundleName</key><string>Fire TV Monitor</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSLocalNetworkUsageDescription</key><string>Finds and connects to Fire TVs on this Wi-Fi.</string>
<key>NSBonjourServices</key><array><string>_amzn-wplay._tcp</string></array>
</dict></plist>
P
codesign --force --sign - "$tmp/Fire TV Monitor.app"
rm -rf "Fire TV Monitor.app"; mv "$tmp/Fire TV Monitor.app" .
echo "Built: $PWD/Fire TV Monitor.app"
