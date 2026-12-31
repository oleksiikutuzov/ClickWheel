#!/bin/zsh
set -eu
cd "${0:A:h:h}"
export CLANG_MODULE_CACHE_PATH="$PWD/.build/module-cache"
export SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.build/module-cache"
for architecture in arm64 x86_64; do
    swift build --build-system native --disable-sandbox -c release --arch "$architecture"
done
APP="$PWD/dist/ClickWheel.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
swift -module-cache-path "$PWD/.build/module-cache" scripts/icon.swift "$APP/Contents/Resources/AppIcon.icns"
lipo -create .build/{arm64,x86_64}-apple-macosx/release/ClickWheel -output "$APP/Contents/MacOS/ClickWheel"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>ClickWheel</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundleIdentifier</key><string>local.clickwheel.app</string>
<key>CFBundleName</key><string>ClickWheel</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.3.1</string>
<key>CFBundleVersion</key><string>10</string>
<key>NSAppleMusicUsageDescription</key><string>ClickWheel reads your Music.app playlists, play counts, and star ratings so you can sync them with your Classic iPod.</string>
<key>NSAppleEventsUsageDescription</key><string>ClickWheel syncs star ratings and Click Wheel play counts with Music.app.</string>
<key>CFBundleURLTypes</key>
<array>
  <dict>
    <key>CFBundleURLName</key><string>local.clickwheel.url</string>
    <key>CFBundleURLSchemes</key><array><string>clickwheel</string><string>groovedock</string></array>
  </dict>
</array>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
codesign --force --sign - "$APP"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP" >/dev/null 2>&1 || true
