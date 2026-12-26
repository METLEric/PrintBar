#!/bin/bash
# Builds PrintBar.app next to this script. CONFIG=debug makes a build that can use Tools/fake_cloud.py.
set -euo pipefail
cd "$(dirname "$0")"
config=${CONFIG:-release}
scratch=.build/$config-app
app=${APP:-PrintBar.app}
swift build -c "$config" --product PrintBar --scratch-path "$scratch"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swift Tools/make_icon.swift "$work/PrintBar.iconset"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
iconutil -c icns "$work/PrintBar.iconset" -o "$app/Contents/Resources/PrintBar.icns"
cp "$(swift build -c "$config" --scratch-path "$scratch" --show-bin-path)/PrintBar" "$app/Contents/MacOS/PrintBar"
cat > "$app/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.printbar.PrintBar</string>
<key>CFBundleName</key><string>PrintBar</string>
<key>CFBundleExecutable</key><string>PrintBar</string>
<key>CFBundleIconFile</key><string>PrintBar</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>LSUIElement</key><true/>
</dict></plist>
P
# A stable signature lets the Keychain recognise the app after a rebuild.
identity=$(security find-identity -v -p codesigning | awk '/[0-9]+\)/ {print $2; exit}')
codesign --force --options runtime --sign "${identity:--}" "$app"
echo "Built $app"
