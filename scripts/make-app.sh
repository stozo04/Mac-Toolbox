#!/bin/bash
# Builds dist/Toolbox.app with yt-dlp, ffmpeg and ffprobe inside, plus dist/Toolbox.dmg (the app beside an Applications
# link, what scripts/release.sh publishes).
#
#   scripts/fetch-tools.sh && scripts/make-app.sh
#   SIGN_IDENTITY="Developer ID Application: Name (TEAMID)" scripts/make-app.sh
#   SIGN_IDENTITY=- scripts/make-app.sh    # ad-hoc, what scripts/release.sh publishes
#
# Without SIGN_IDENTITY the app is signed with the first valid "Toolbox Local Signing" or "Apple Development"
# certificate in the keychain, and ad-hoc when there is none. macOS ties Screen Recording and Microphone permission to
# the signature; an ad-hoc signature changes with every build, so each rebuild would have to be allowed again.
# For distribution also notarize: xcrun notarytool submit dist/Toolbox.dmg --wait ... ; xcrun stapler staple dist/Toolbox.dmg
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TOOLS="${TOOLS_DIR:-$ROOT/build/tools}"
# Version comes from AppVersion.current in ReleaseNotes.swift (override with VERSION=... only for experiments).
VERSION="${VERSION:-$(sed -n 's/^ *static let current = "\(.*\)".*/\1/p' "$ROOT/Sources/Toolbox/Support/ReleaseNotes.swift" | head -1)}"
[ -n "$VERSION" ] || { echo "Could not read the version from ReleaseNotes.swift"; exit 1; }
BUILD="${BUILD:-$VERSION}"   # CFBundleVersion
LOCAL_IDENTITY_NAMES=("Toolbox Local Signing" "Apple Development")
ADHOC="-"

local_identity() {
  local identities name hash
  identities="$(security find-identity -v -p codesigning 2>/dev/null)" || return 0
  for name in "${LOCAL_IDENTITY_NAMES[@]}"; do
    hash="$(awk -v name="\"$name" 'index($0, name) { print $2; exit }' <<< "$identities")"
    [ -n "$hash" ] && { echo "$hash"; return 0; }
  done
  return 0
}

IDENTITY="${SIGN_IDENTITY:-$(local_identity)}"
IDENTITY="${IDENTITY:-$ADHOC}"
ARCH_FLAGS=(--arch arm64)
if [ -n "${ARCHS:-}" ]; then
  ARCH_FLAGS=()
  for a in $ARCHS; do ARCH_FLAGS+=(--arch "$a"); done
fi
APP="$ROOT/dist/Toolbox.app"
configuration=release
bundle_id=com.toolbox.app
display_name=Toolbox
# A separately registered, locally signed bundle for interactive checks with debug flags.
# Never sign the mac-check app for reuse or write a test DMG over the release.
if [[ "${1:-}" == --debug ]]; then
  configuration=debug
  APP="$ROOT/.build/interactive/Toolbox.app"
  bundle_id=com.toolbox.app.interactive
  display_name="Toolbox Preview"
fi

for t in yt-dlp ffmpeg ffprobe; do
  [ -x "$TOOLS/$t" ] || { echo "Missing $TOOLS/$t. Run scripts/fetch-tools.sh first."; exit 1; }
done

cd "$ROOT"
echo "==> llama.cpp (Vault search)"
scripts/build-llama.sh

echo "==> swift build ($configuration)"
swift build -c "$configuration" "${ARCH_FLAGS[@]}"
BIN="$(swift build -c "$configuration" "${ARCH_FLAGS[@]}" --show-bin-path)/Toolbox"

echo "==> assembling $APP"
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/Licenses"
cp "$BIN" "$APP/Contents/MacOS/Toolbox"
for t in yt-dlp ffmpeg ffprobe; do cp "$TOOLS/$t" "$APP/Contents/Resources/$t"; done
cp "$ROOT/scripts/icon/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
cp "$ROOT/THIRD_PARTY_NOTICES.md" "$APP/Contents/Resources/Licenses/"

scripts/build-meeting-speech.sh "$APP/Contents"
sparkle="$ROOT/.build/artifacts/sparkle/Sparkle"
framework="$APP/Contents/Frameworks/Sparkle.framework"
ditto "$sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework" "$framework"
cp "$sparkle/LICENSE" "$APP/Contents/Resources/Licenses/Sparkle.txt"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Toolbox</string>
  <key>CFBundleDisplayName</key><string>$display_name</string>
  <key>CFBundleIdentifier</key><string>$bundle_id</string>
  <key>CFBundleExecutable</key><string>Toolbox</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD</string>
  <key>SUFeedURL</key><string>https://github.com/stozo04/Mac-Toolbox/releases/latest/download/appcast.xml</string>
  <key>SUPublicEDKey</key><string>6XmikDMfsApfUA34McLlyz4DPEzrPL7vvyusdC3pkWM=</string>
  <key>SURequireSignedFeed</key><true/>
  <key>SUSignedFeedFailureExpirationInterval</key><integer>0</integer>
  <key>SURequireFeedBundleIdentifier</key><true/>
  <key>SUVerifyUpdateBeforeExtraction</key><true/>
  <key>SUAllowsKeyRotationBeforeExtraction</key><false/>
  <key>SUEnableAutomaticChecks</key><false/>
  <key>SUAllowsAutomaticUpdates</key><false/>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSMicrophoneUsageDescription</key><string>Toolbox uses your microphone when you start a meeting, check your mic or record a screen with sound.</string>
  <key>NSSpeechRecognitionUsageDescription</key><string>Toolbox transcribes meetings and video captions on this Mac. Audio stays on your Mac.</string>
  <key>NSAudioCaptureUsageDescription</key><string>$display_name listens to other apps when you check system audio or include it in a meeting. Audio stays on this Mac.</string>
  <key>NSCalendarsFullAccessUsageDescription</key><string>Toolbox reads upcoming meetings from the calendar you select to suggest titles and invitees. It never changes events.</string>
</dict>
</plist>
PLIST
if [[ "$configuration" == debug ]]; then
  plutil -remove SUFeedURL "$APP/Contents/Info.plist"
fi

echo "==> signing ($IDENTITY)"
sign() { codesign --force --sign "$IDENTITY" --options runtime ${TIMESTAMP:+--timestamp} "$@"; }
[[ "$IDENTITY" == "Developer ID"* ]] && TIMESTAMP=1
sign --entitlements "$ROOT/scripts/helpers.entitlements" "$APP/Contents/Resources/yt-dlp"
sign "$APP/Contents/Resources/ffmpeg"
sign "$APP/Contents/Resources/ffprobe"
for lib in "$APP"/Contents/Frameworks/*.dylib; do sign "$lib"; done
for service in "$framework"/Versions/Current/XPCServices/*.xpc; do sign --preserve-metadata=entitlements "$service"; done
sign "$framework/Versions/Current/Autoupdate"
sign "$framework/Versions/Current/Updater.app"
sign "$framework"
signature="$(codesign --display --verbose=2 "$framework" 2>&1)"
exception='com\.apple\.security\.cs\.disable-library-validation'
if grep -qx 'TeamIdentifier=not set' <<< "$signature"; then
  (
    entitlements="$(mktemp)"
    trap 'rm -f "$entitlements"' EXIT
    plutil -insert "$exception" -bool YES -o "$entitlements" "$ROOT/scripts/app.entitlements"
    sign --entitlements "$entitlements" "$APP"
  )
  codesign --display --entitlements - --xml "$APP" | plutil -extract "$exception" raw - | grep -x true > /dev/null
else
  sign --entitlements "$ROOT/scripts/app.entitlements" "$APP"
fi
codesign --verify --deep --strict "$APP"
# A usage description alone won't let a hardened app request Calendar access.
# Check the actual signature in both the local preview and the packaged app.
if [[ "$(codesign --display --entitlements - --xml "$APP" | plutil -extract 'com\.apple\.security\.personal-information\.calendars' raw -)" != true ]] ||
   [[ -z "$(plutil -extract NSCalendarsFullAccessUsageDescription raw "$APP/Contents/Info.plist")" ]]; then
  echo "The signed Toolbox app is missing Calendar access or its usage description." >&2
  exit 1
fi

if [[ "$configuration" == debug ]]; then
  echo "Signed development app: $APP"
  exit 0
fi

DMG="$ROOT/dist/Toolbox.dmg"
DMG_CREATE_ATTEMPTS=3
echo "==> disk image $DMG"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
ditto "$APP" "$STAGE/Toolbox.app"
ln -s /Applications "$STAGE/Applications"
rm -f "$DMG"
# hdiutil create fails now and then with "Resource busy" while something still holds the staged files; a retry gets past it.
for attempt in $(seq "$DMG_CREATE_ATTEMPTS"); do
  hdiutil create -quiet -volname Toolbox -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG" && break
  [ "$attempt" -lt "$DMG_CREATE_ATTEMPTS" ] || { echo "hdiutil create failed $DMG_CREATE_ATTEMPTS times"; exit 1; }
  echo "hdiutil create failed (attempt $attempt), trying again"
  sleep 5
done
hdiutil verify -quiet "$DMG"

echo "==> done"
du -sh "$APP" "$DMG"
echo "Open with: open dist/Toolbox.app"
