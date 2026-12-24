#!/usr/bin/env bash
set -euo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
BUILD_DIR="${BUILD_DIR:-$DIR/build}"
APP_NAME="3D Print"
APP_DIR="$BUILD_DIR/$APP_NAME.app"
CONTENTS="$APP_DIR/Contents"
MACOS="$CONTENTS/MacOS"
RESOURCES="$CONTENTS/Resources"
DMG_PATH="$BUILD_DIR/3D-Print.dmg"
SIGN_IDENTITY="${SIGN_IDENTITY:-Developer ID Application: VISIOSOFT TEKNOLOJI ANONIM SIRKETI (TJUL8932F9)}"
NOTARY_PROFILE="${NOTARY_PROFILE-visiosoft-notary}"
DEPLOYMENT_TARGET="27.0"

rm -rf "$APP_DIR" "$DMG_PATH"
mkdir -p "$MACOS" "$RESOURCES"

if [[ -f "$DIR/assets/AppIcon.icns" ]]; then
    cp "$DIR/assets/AppIcon.icns" "$RESOURCES/AppIcon.icns"
fi

cp -R "$DIR/Resources/"*.lproj "$RESOURCES/"

cat > "$CONTENTS/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>
    <string>3D Print</string>
    <key>CFBundleDisplayName</key>
    <string>3D Print</string>
    <key>CFBundleDevelopmentRegion</key>
    <string>tr</string>
    <key>CFBundleLocalizations</key>
    <array>
        <string>tr</string>
    </array>
    <key>CFBundleIdentifier</key>
    <string>com.visiosoft.3dprint</string>
    <key>CFBundleVersion</key>
    <string>2.0</string>
    <key>CFBundleShortVersionString</key>
    <string>2.0</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleExecutable</key>
    <string>3D Print</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>LSMinimumSystemVersion</key>
    <string>27.0</string>
    <key>CFBundleDocumentTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeName</key>
            <string>3D model or G-code</string>
            <key>CFBundleTypeRole</key>
            <string>Viewer</string>
            <key>LSHandlerRank</key>
            <string>Alternate</string>
            <key>CFBundleTypeExtensions</key>
            <array>
                <string>stl</string>
                <string>obj</string>
                <string>3mf</string>
                <string>gcode</string>
            </array>
        </dict>
    </array>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSLocalNetworkUsageDescription</key>
    <string>3D Print connects to your local camera and 3D printer on the LAN.</string>
    <key>NSAppTransportSecurity</key>
    <dict>
        <key>NSAllowsArbitraryLoads</key>
        <true/>
        <key>NSAllowsLocalNetworking</key>
        <true/>
    </dict>
</dict>
</plist>
EOF

SOURCES=()
while IFS= read -r source; do
    SOURCES+=("$source")
done < <(find "$DIR/Sources" -name '*.swift' | sort)

swiftc \
    -O \
    -swift-version 6 \
    -target "$(uname -m)-apple-macos$DEPLOYMENT_TARGET" \
    -framework AppKit \
    -framework SwiftUI \
    -framework Network \
    -framework CryptoKit \
    -framework UniformTypeIdentifiers \
    "${SOURCES[@]}" \
    -o "$MACOS/$APP_NAME"

CAN_SIGN=false
if security find-identity -v -p codesigning | grep -Fq "$SIGN_IDENTITY"; then
    CAN_SIGN=true
fi

if $CAN_SIGN; then
    codesign --force --deep --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP_DIR"
    codesign --verify --deep --strict "$APP_DIR"
    echo "Signed app with: $SIGN_IDENTITY"
else
    echo "Warning: Signing identity not found, skipping codesign."
fi

STAGING="$(mktemp -d)"
trap 'rm -rf "$STAGING"' EXIT
cp -R "$APP_DIR" "$STAGING/"
ln -s /Applications "$STAGING/Applications"

hdiutil create \
    -volname "$APP_NAME" \
    -srcfolder "$STAGING" \
    -ov \
    -format UDZO \
    "$DMG_PATH" >/dev/null

if $CAN_SIGN; then
    codesign --force --timestamp --sign "$SIGN_IDENTITY" "$DMG_PATH"
    codesign --verify --strict "$DMG_PATH"
    echo "Signed DMG with: $SIGN_IDENTITY"

    if [[ -n "$NOTARY_PROFILE" ]] && xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" >/dev/null 2>&1; then
        xcrun notarytool submit "$DMG_PATH" --keychain-profile "$NOTARY_PROFILE" --wait
        xcrun stapler staple "$DMG_PATH"
        xcrun stapler validate "$DMG_PATH"
        echo "Notarized and stapled DMG with profile: $NOTARY_PROFILE"
    fi
fi

echo "Built app: $APP_DIR"
echo "Built DMG: $DMG_PATH"
