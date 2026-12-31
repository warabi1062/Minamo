#!/bin/bash
# Builds, signs and notarizes the app, and optionally installs it in /Applications. See docs/release.md for the setup.
#
#   Scripts/build.sh                 Create a notarized app in dist/
#   Scripts/build.sh --install       Also install it in /Applications and open it
#   Scripts/build.sh --install --skip-notarize
#                                    Try changes quickly (only if the extension has not changed)
#   Scripts/build.sh --dmg --version 0.2.0
#                                    Also create a DMG in dist/ (used by CI)
set -euo pipefail
cd "$(dirname "$0")/.."

APP_ID=com.warabi1062.minamo
EXT_ID=$APP_ID.CameraExtension
TEAM_ID=B2YWFAZNR6
IDENTITY="${MINAMO_IDENTITY:-Developer ID Application: Kohei Miura ($TEAM_ID)}"
PROFILE="${MINAMO_PROFILE:-Config/Minamo_Developer_ID.provisionprofile}"
# Notarization credentials: an API key on CI, or a profile saved in the keychain locally
if [ -n "${MINAMO_NOTARY_KEY:-}" ]; then
  NOTARY_AUTH=(--key "$MINAMO_NOTARY_KEY" --key-id "$MINAMO_NOTARY_KEY_ID" --issuer "$MINAMO_NOTARY_ISSUER")
else
  NOTARY_AUTH=(--keychain-profile "${MINAMO_NOTARY_PROFILE:-Glemir}")
fi

INSTALL=false
DMG=false
DMG_PATH=
NOTARIZE=true
APP_VERSION=
while [ $# -gt 0 ]; do
  case "$1" in
    --install) INSTALL=true ;;
    --dmg) DMG=true ;;
    --skip-notarize) NOTARIZE=false ;;
    --version) APP_VERSION="${2:?--version needs a value}"; shift ;;
    *) echo "Usage: $0 [--install] [--dmg] [--skip-notarize] [--version VERSION]" >&2; exit 2 ;;
  esac
  shift
done

fail() { echo "Error: $*" >&2; exit 1; }
step() { echo "==> $*"; }

# notarize <file to submit> <item to staple the ticket to>
notarize() {
  # notarytool exits successfully even when the submission is rejected, so check the status it prints
  xcrun notarytool submit "$1" "${NOTARY_AUTH[@]}" --wait 2>&1 | tee .build/notary.log
  if ! grep -q 'status: Accepted' .build/notary.log; then
    ID=$(awk '/^ *id:/ {print $2; exit}' .build/notary.log)
    [ -z "$ID" ] || xcrun notarytool log "$ID" "${NOTARY_AUTH[@]}" >&2 || true
    fail "Notarization was rejected"
  fi
  for attempt in 1 2 3 4 5; do
    xcrun stapler staple "$2" && break
    [ "$attempt" = 5 ] && fail "Could not staple the ticket: $2"
    sleep 15
  done
}

[ -f "$PROFILE" ] || fail "Provisioning profile not found: $PROFILE"

INSTALLED=/Applications/Minamo.app
DERIVED=.build/release
BUILT=$DERIVED/Build/Products/Release/Minamo.app
APP=dist/Minamo.app
EXT_PATH=Contents/Library/SystemExtensions/$EXT_ID.systemextension
VERSION=$(date -u +%Y%m%d.%H%M%S)

# A new version makes macOS replace the extension. To give the same contents the same version wherever they are built,
# use the time of the last commit that touched the source files. With uncommitted changes, use the current time
EXT_SOURCES=(CameraExtension Packages/MinamoKit/Sources/MinamoShared Config/CameraExtension-Info.plist
  Config/CameraExtension.entitlements Config/Shared.xcconfig Minamo.xcodeproj/project.pbxproj)
[ "$(git rev-parse --is-shallow-repository)" = false ] || fail "The extension version needs the full Git history, but this is a shallow clone"
EXT_VERSION=$VERSION
if [ -z "$(git status --porcelain -- "${EXT_SOURCES[@]}")" ]; then
  EXT_VERSION=$(TZ=UTC git log -1 --format=%cd --date=format-local:%Y%m%d.%H%M%S -- "${EXT_SOURCES[@]}")
fi

step "Building ${VERSION} (extension ${EXT_VERSION})"
mkdir -p .build dist
xcodebuild -project Minamo.xcodeproj -scheme Minamo -configuration Release \
  -destination 'generic/platform=macOS' -derivedDataPath "$DERIVED" \
  CURRENT_PROJECT_VERSION="$VERSION" ${APP_VERSION:+MARKETING_VERSION="$APP_VERSION"} build > .build/build.log 2>&1 \
  || { grep -E 'error:' .build/build.log >&2 || tail -20 .build/build.log >&2; fail "Build failed (see .build/build.log)"; }

rm -rf "$APP"
ditto "$BUILT" "$APP"

# If the installed extension has the same version, reuse it, so that changes can be tried without notarizing
INSTALLED_EXT_VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$INSTALLED/$EXT_PATH/Contents/Info.plist" 2>/dev/null || true)
if [ "$EXT_VERSION" = "$INSTALLED_EXT_VERSION" ]; then
  step "The extension has not changed, so using the installed one"
  rm -rf "${APP:?}/$EXT_PATH"
  ditto "$INSTALLED/$EXT_PATH" "$APP/$EXT_PATH"
else
  $NOTARIZE || fail "The extension has changed, so it has to be notarized (remove --skip-notarize)"
  /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $EXT_VERSION" "$APP/$EXT_PATH/Contents/Info.plist"
  step "Signing the extension"
  codesign --force --options runtime --timestamp --sign "$IDENTITY" \
    --entitlements Config/CameraExtension.entitlements "$APP/$EXT_PATH"
fi

step "Signing the app"
cp "$PROFILE" "$APP/Contents/embedded.provisionprofile"
xattr -cr "$APP"
codesign --force --options runtime --timestamp --sign "$IDENTITY" --entitlements Config/App.entitlements "$APP"
codesign --verify --deep --strict "$APP"

if $NOTARIZE; then
  step "Notarizing (takes a few minutes)"
  ditto -c -k --keepParent "$APP" .build/Minamo.zip
  notarize .build/Minamo.zip "$APP"
  spctl --assess --type execute --verbose=2 "$APP"
fi

if $DMG; then
  DMG_PATH=dist/Minamo-$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist").dmg
  step "Creating ${DMG_PATH}"
  # The window shows the app next to Applications. The background and layout come from Scripts/make-dmg-layout.sh
  rm -rf .build/dmg
  mkdir .build/dmg
  ditto "$APP" .build/dmg/Minamo.app
  ln -s /Applications .build/dmg/Applications
  cp Design/dmg/background.tiff .build/dmg/.background.tiff
  cp Design/dmg/window.dsstore .build/dmg/.DS_Store
  # Finder locates the background by volume name and path, so keep the version out of the volume name
  hdiutil create -quiet -ov -volname Minamo -fs HFS+ -format UDZO -srcfolder .build/dmg "$DMG_PATH"
  hdiutil verify -quiet "$DMG_PATH"
  codesign --force --timestamp --sign "$IDENTITY" --identifier "$APP_ID.dmg" "$DMG_PATH"
  if $NOTARIZE; then
    # The app inside has its own ticket too, so it opens offline after being copied out
    step "Notarizing the DMG (takes a few minutes)"
    notarize "$DMG_PATH" "$DMG_PATH"
    spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG_PATH"
  fi
fi

if $INSTALL; then
  step "Installing $INSTALLED"
  pkill -x Minamo || true
  while pgrep -x Minamo > /dev/null; do sleep 0.2; done
  rm -rf "$INSTALLED"
  ditto "$APP" "$INSTALLED"
  # ditto keeps the modification date. Update it, or Finder may keep showing an old icon
  touch "$INSTALLED"
  open "$INSTALLED"
fi
step "Done: $($INSTALL && echo "$INSTALLED" || echo "$APP")${DMG_PATH:+ and $DMG_PATH}"
