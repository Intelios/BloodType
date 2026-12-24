#!/bin/bash
# Builds BloodType.app and installs it in /Applications. `--no-install` leaves it in build/.
# Your session and files are never touched. Quit BloodType first if it is running.
set -euo pipefail
cd "$(dirname "$0")/.."
BLOOD="${BLOOD:-$HOME/.blood/bin/blood}"
APP="build/BloodType.app"
DEST="/Applications/BloodType.app"

if [[ "${1:-}" != "--no-install" ]] && pgrep -f "^$DEST/Contents/MacOS/BloodType" >/dev/null; then
    echo "BloodType is running. Quit it first: replacing it now would leave its terminals on the old copy." >&2
    exit 1
fi

"$BLOOD" build --opt 3 bloodtype.main -o build/bloodtype
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp build/bloodtype "$APP/Contents/MacOS/BloodType"
cp native/icon.icns native/icons.pack "$APP/Contents/Resources/"
cp THIRD-PARTY.md "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
    <key>CFBundleIdentifier</key><string>local.bloodtype</string>
    <key>CFBundleName</key><string>BloodType</string>
    <key>CFBundleExecutable</key><string>BloodType</string>
    <key>CFBundleIconFile</key><string>icon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.1</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>15.0</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSSupportsAutomaticGraphicsSwitching</key><true/>
</dict></plist>
PLIST

# A real identity keeps folder permissions between rebuilds. Without one, macOS asks again each time.
ID="$(security find-identity -v -p codesigning | awk '/Apple Development|Developer ID Application/ {print $2; exit}')"
codesign --force --sign "${ID:--}" "$APP"
codesign --verify --strict "$APP"

if [[ "${1:-}" == "--no-install" ]]; then echo "Built $APP"; exit; fi
rm -rf "$DEST"
cp -R "$APP" "$DEST"
echo "Installed $DEST ($(du -sh "$DEST" | cut -f1 | tr -d ' '))"
