#!/bin/sh
# Builds a release binary and wraps it in a double-clickable Fluxwiesel.app.
#
# Without further settings the app is signed ad hoc, which is enough to run it
# on this Mac. For a release that others can open without a Gatekeeper warning:
#
#   SIGN_IDENTITY="Developer ID Application: Name (TEAMID)" \
#   NOTARY_PROFILE=fluxwiesel ./Scripts/make-app.sh
#
# SIGN_IDENTITY   signs app and command line tool with the hardened runtime
# NOTARY_PROFILE  keychain profile made with "xcrun notarytool store-credentials";
#                 has both notarised by Apple and leaves the zip files in build/
# VERSION         release name, default below; the bundle gets it without suffix
set -eu
cd "$(dirname "$0")/.."
VERSION="${VERSION:-0.6.0}"
# Apple allows only digits and dots in the bundle version.
BUNDLE_VERSION="${VERSION%%-*}"
SIGN_IDENTITY="${SIGN_IDENTITY:-}"
NOTARY_PROFILE="${NOTARY_PROFILE:-}"
if [ -n "$NOTARY_PROFILE" ] && [ -z "$SIGN_IDENTITY" ]; then
    echo "NOTARY_PROFILE needs SIGN_IDENTITY: Apple notarises only Developer ID signed code." >&2
    exit 1
fi
swift build -c release --product Fluxwiesel
APP=build/Fluxwiesel.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp .build/release/Fluxwiesel "$APP/Contents/MacOS/Fluxwiesel"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>Fluxwiesel</string>
    <key>CFBundleDevelopmentRegion</key><string>de</string>
    <key>CFBundleLocalizations</key><array><string>de</string><string>en</string></array>
    <key>CFBundleAllowMixedLocalizations</key><true/>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleIdentifier</key><string>de.vonhof-hunold.fluxwiesel</string>
    <key>CFBundleName</key><string>Fluxwiesel</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$BUNDLE_VERSION</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>27.0</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSHumanReadableCopyright</key><string>© 2026 Lars Vonhof-Hunold. GPL 2.0.</string>
    <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST
if [ -z "$SIGN_IDENTITY" ]; then
    codesign --force --sign - "$APP"
    echo "Fertig: $APP (ad hoc signiert)"
    exit 0
fi

swift build -c release --product fluxwiesel-cli
CLI=build/fluxwiesel-cli
cp .build/release/fluxwiesel-cli "$CLI"
codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP"
codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" \
    --identifier de.vonhof-hunold.fluxwiesel-cli "$CLI"
codesign --verify --strict "$APP" "$CLI"

APP_ZIP="build/Fluxwiesel-$VERSION.zip"
CLI_ZIP="build/fluxwiesel-cli-$VERSION.zip"
rm -f "$APP_ZIP" "$CLI_ZIP"
if [ -n "$NOTARY_PROFILE" ]; then
    ditto -c -k --keepParent "$APP" "$APP_ZIP"
    xcrun notarytool submit "$APP_ZIP" --keychain-profile "$NOTARY_PROFILE" --wait
    # The ticket goes into the bundle, so the zip is made again afterwards.
    xcrun stapler staple "$APP"
    rm "$APP_ZIP"
fi
ditto -c -k --keepParent "$APP" "$APP_ZIP"
ditto -c -k "$CLI" "$CLI_ZIP"
if [ -n "$NOTARY_PROFILE" ]; then
    # A bare executable cannot carry a ticket; Gatekeeper looks it up online.
    xcrun notarytool submit "$CLI_ZIP" --keychain-profile "$NOTARY_PROFILE" --wait
    spctl --assess --type execute -vv "$APP"
    echo "Fertig, signiert und notarisiert: $APP_ZIP, $CLI_ZIP"
else
    echo "Fertig, signiert (nicht notarisiert): $APP_ZIP, $CLI_ZIP"
fi
