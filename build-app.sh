#!/bin/bash
# Build WayLook as a macOS .app (release, ad-hoc signed). This script deletes, installs and registers nothing; the app
# adds itself to the login items the first time it opens, and Settings can turn that off.
# The program inside keeps its build name, BoardApp; the app itself is WayLook.app.
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release 2>&1 | grep -E "error|warning: unre|Compiling|Build complete" | tail -20
APP=build/WayLook.app
mkdir -p "$APP/Contents/MacOS"
cp .build/release/BoardApp "$APP/Contents/MacOS/BoardApp"
# The word list (nine languages) and the icon belong in Contents/Resources; anywhere else the signature does not hold.
mkdir -p "$APP/Contents/Resources"
ditto .build/release/BoardApp_BoardApp.bundle "$APP/Contents/Resources/BoardApp_BoardApp.bundle"
cp assets/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# SwiftPM records the deployment target (14.0) as the SDK the binary was built against, so macOS treats the
# app as an old one and keeps an older look for the sidebar, toolbar and controls instead of the one of the SDK
# it was built with. Record the real SDK.
SDKV=$(xcrun --sdk macosx --show-sdk-version)
xcrun vtool -set-build-version macos 14.0 "$SDKV" -replace -output "$APP/Contents/MacOS/BoardApp" "$APP/Contents/MacOS/BoardApp"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>io.wayjet.waylook</string>
<key>CFBundleName</key><string>WayLook</string>
<key>CFBundleDisplayName</key><string>WayLook</string>
<key>CFBundleExecutable</key><string>BoardApp</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>NSHumanReadableCopyright</key><string>Copyright © 2026 xcodethink. Code under the MIT License; the WayLook name and icon are not licensed.</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1.2</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleDevelopmentRegion</key><string>zh_CN</string>
<key>CFBundleLocalizations</key><array><string>zh-Hans</string><string>en</string><string>zh-Hant</string><string>ja</string><string>ko</string><string>es</string><string>fr</string><string>hi</string><string>ar</string></array>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
# The scripts the app runs go inside it, so the app keeps working once it is moved out of this folder.
bin/pack-app "$APP"
codesign --force --sign - "$APP" >/dev/null 2>&1
echo "built $PWD/$APP"
