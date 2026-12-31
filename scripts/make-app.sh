#!/bin/bash
# Builds universal release binaries and assembles the downloadable artifacts in dist/:
#
#   dist/Neon Usage.app                    the Mac app
#   dist/NeonUsage-<version>-macos.zip     the app, zipped for a GitHub release
#   dist/neon-usage-<version>-macos.zip    the command-line tool
#   dist/SHA256SUMS.txt
#
# By default the app is ad-hoc signed, which is enough to run on the Mac that built it;
# people who download it must approve it once in System Settings > Privacy & Security.
#
# For a build that opens without that step, sign with a Developer ID and notarize.
# This path is written from Apple's documentation and has not been exercised yet:
#
#   SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" \
#   NOTARY_PROFILE="a profile saved with: xcrun notarytool store-credentials" \
#   ./scripts/make-app.sh
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="$(sed -n 's/.*current = "\(.*\)".*/\1/p' Sources/NeonUsageCore/Version.swift)"
[ -n "$VERSION" ] || { echo "Could not read the version from Version.swift" >&2; exit 1; }
BUNDLE_ID="${BUNDLE_ID:-io.github.geniuscd.neon-usage-gui}"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
APP="dist/Neon Usage.app"
APP_ZIP="dist/NeonUsage-${VERSION}-macos.zip"
CLI_ZIP="dist/neon-usage-${VERSION}-macos.zip"

echo "Building neon-usage ${VERSION} (arm64 + x86_64)…"
swift build -c release --arch arm64 --arch x86_64
BIN="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)"

rm -rf dist
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/NeonUsageApp" "$APP/Contents/MacOS/NeonUsageApp"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp "$BIN/neon-usage" dist/neon-usage

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Neon Usage</string>
    <key>CFBundleDisplayName</key><string>Neon Usage</string>
    <key>CFBundleIdentifier</key><string>${BUNDLE_ID}</string>
    <key>CFBundleExecutable</key><string>NeonUsageApp</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>${VERSION}</string>
    <key>CFBundleVersion</key><string>${VERSION}</string>
    <key>LSMinimumSystemVersion</key><string>15.0</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
    <key>NSHumanReadableCopyright</key><string>Copyright © 2026 Charles Daccache. MIT License.</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST

if [ "$SIGN_IDENTITY" = "-" ]; then
    codesign --force --sign - dist/neon-usage
    codesign --force --sign - "$APP"
else
    # The hardened runtime and a secure timestamp are required for notarization.
    codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" dist/neon-usage
    codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP"
fi
codesign --verify --strict "$APP"

# ditto keeps the bundle's signature and extended attributes intact; plain zip may not.
ditto -c -k --keepParent "$APP" "$APP_ZIP"

ditto -c -k dist/neon-usage "$CLI_ZIP"

# Sends one zip to Apple and waits for the verdict. notarytool exits 0 even when Apple
# rejects the upload, so the status line is what decides.
notarize() {
    local output
    output="$(xcrun notarytool submit "$1" --keychain-profile "$NOTARY_PROFILE" --wait 2>&1)" || {
        echo "$output" >&2
        exit 1
    }
    echo "$output" | grep -E "^ *(id|status):" | tail -n 2
    if ! echo "$output" | grep -q "status: Accepted"; then
        echo "Apple did not accept $1. For the reasons, run:" >&2
        echo "  xcrun notarytool log <id above> --keychain-profile $NOTARY_PROFILE" >&2
        exit 1
    fi
}

if [ -n "${NOTARY_PROFILE:-}" ] && [ "$SIGN_IDENTITY" != "-" ]; then
    notarize "$APP_ZIP"
    # The ticket is attached to the app itself, so the zip is made again afterwards.
    xcrun stapler staple "$APP"
    rm "$APP_ZIP"
    ditto -c -k --keepParent "$APP" "$APP_ZIP"
    # A bare executable cannot carry a stapled ticket; Gatekeeper looks it up online.
    notarize "$CLI_ZIP"
elif [ -n "${NOTARY_PROFILE:-}" ]; then
    echo "NOTARY_PROFILE is set but SIGN_IDENTITY is not: skipping notarization." >&2
fi

(cd dist && shasum -a 256 "$(basename "$APP_ZIP")" "$(basename "$CLI_ZIP")" > SHA256SUMS.txt)

echo
echo "Built for $(lipo -archs "$APP/Contents/MacOS/NeonUsageApp"):"
ls -lh "$APP_ZIP" "$CLI_ZIP" | awk '{print "  " $5 "  " $9 " " $10}'
sed 's/^/  /' dist/SHA256SUMS.txt
