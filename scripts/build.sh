#!/bin/zsh
set -eu
cd "${0:A:h:h}"
export CLANG_MODULE_CACHE_PATH="$PWD/.build/module-cache"
export SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.build/module-cache"
swift build --build-system native --disable-sandbox -c release --arch arm64
APP="$PWD/dist/GrooveDock.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
swift -module-cache-path "$PWD/.build/module-cache" scripts/icon.swift "$APP/Contents/Resources/AppIcon.icns"
cp .build/arm64-apple-macosx/release/GrooveDock "$APP/Contents/MacOS/GrooveDock"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>GrooveDock</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundleIdentifier</key><string>local.groovedock.app</string>
<key>CFBundleName</key><string>GrooveDock</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.1.0</string>
<key>CFBundleVersion</key><string>2</string>
<key>NSAppleMusicUsageDescription</key><string>GrooveDock reads your Music.app playlists, play counts, and star ratings so you can sync them with your Classic iPod.</string>
<key>NSAppleEventsUsageDescription</key><string>GrooveDock syncs star ratings and Click Wheel play counts with Music.app.</string>
<key>CFBundleURLTypes</key>
<array>
  <dict>
    <key>CFBundleURLName</key><string>local.groovedock.url</string>
    <key>CFBundleURLSchemes</key><array><string>groovedock</string></array>
  </dict>
</array>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
codesign --force --sign - "$APP"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP" >/dev/null 2>&1 || true
