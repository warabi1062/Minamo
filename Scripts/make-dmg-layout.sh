#!/bin/bash
# Creates the background (background.tiff) and the icon layout (window.dsstore) of the DMG window from Design/dmg/background.svg.
# Run it locally after changing either one, and commit the results. Releases only use the committed files.
#
#   python3 -m venv .build/dmg-venv && .build/dmg-venv/bin/pip install dmgbuild==2.0.0
#   Scripts/make-dmg-layout.sh
set -euo pipefail
cd "$(dirname "$0")/.."

DMGBUILD="${DMGBUILD:-.build/dmg-venv/bin/dmgbuild}"
SOURCE=Design/dmg/background.svg
WORK=$(mktemp -d)
trap 'hdiutil detach -quiet "$WORK/mount" 2> /dev/null || true; rm -rf "$WORK"' EXIT

# Combine the standard and Retina versions into one file
sips -s format png "$SOURCE" --out "$WORK/background.png" > /dev/null
sed 's/<svg width="640" height="400"/<svg width="1280" height="800"/' "$SOURCE" > "$WORK/background@2x.svg"
sips -s format png "$WORK/background@2x.svg" --out "$WORK/background@2x.png" > /dev/null
[ "$(sips -g pixelWidth "$WORK/background@2x.png" | awk '/pixelWidth/ {print $2}')" = 1280 ]
tiffutil -cathidpicheck "$WORK/background.png" "$WORK/background@2x.png" -out Design/dmg/background.tiff

mkdir "$WORK/Minamo.app"
cat > "$WORK/settings.py" <<PY
files = ["$WORK/Minamo.app"]
symlinks = {"Applications": "/Applications"}
background = "$PWD/Design/dmg/background.tiff"
# The height includes the title bar
window_rect = ((200, 200), (640, 428))
icon_locations = {"Minamo.app": (170, 190), "Applications": (470, 190)}
icon_size = 128
text_size = 13
PY
# Finder locates the background by volume name and path, so use the same name as build.sh
"$DMGBUILD" -s "$WORK/settings.py" Minamo "$WORK/layout.dmg"
mkdir "$WORK/mount"
hdiutil attach -quiet -readonly -nobrowse -mountpoint "$WORK/mount" "$WORK/layout.dmg"
cp "$WORK/mount/.DS_Store" Design/dmg/window.dsstore
