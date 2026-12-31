#!/bin/bash
# ビルド → 署名 → 公証 → （--install なら）/Applications へ配置
#
#   Scripts/build.sh                 公証済みのアプリを dist/ に作る
#   Scripts/build.sh --install       さらに /Applications に入れて起動する
#   Scripts/build.sh --install --skip-notarize
#                                    公証を省いて素早く試す（拡張に変更がないときだけ使える）
set -euo pipefail
cd "$(dirname "$0")/.."

APP_ID=com.warabi1062.minamo
EXT_ID=$APP_ID.CameraExtension
TEAM_ID=B2YWFAZNR6
IDENTITY="${MINAMO_IDENTITY:-Developer ID Application: Kohei Miura ($TEAM_ID)}"
PROFILE="${MINAMO_PROFILE:-Config/Minamo_Developer_ID.provisionprofile}"
NOTARY_PROFILE="${MINAMO_NOTARY_PROFILE:-Glemir}"

INSTALL=false
NOTARIZE=true
for argument in "$@"; do
  case "$argument" in
    --install) INSTALL=true ;;
    --skip-notarize) NOTARIZE=false ;;
    *) echo "使い方: $0 [--install] [--skip-notarize]" >&2; exit 2 ;;
  esac
done

fail() { echo "エラー: $*" >&2; exit 1; }
step() { echo "==> $*"; }

[ -f "$PROFILE" ] || fail "プロビジョニングプロファイルがありません: $PROFILE"

INSTALLED=/Applications/Minamo.app
DERIVED=.build/release
BUILT=$DERIVED/Build/Products/Release/Minamo.app
APP=dist/Minamo.app
EXT_PATH=Contents/Library/SystemExtensions/$EXT_ID.systemextension
VERSION=$(date +%Y%m%d.%H%M%S)

step "ビルド（$VERSION）"
mkdir -p .build dist
xcodebuild -project Minamo.xcodeproj -scheme Minamo -configuration Release \
  -destination 'generic/platform=macOS' -derivedDataPath "$DERIVED" \
  CURRENT_PROJECT_VERSION="$VERSION" build > .build/build.log 2>&1 \
  || { grep -E 'error:' .build/build.log >&2 || tail -20 .build/build.log >&2; fail "ビルドに失敗しました（.build/build.log）"; }

rm -rf "$APP"
ditto "$BUILT" "$APP"

# 拡張のもとになるファイルが前回と同じなら、入っている拡張をそのまま使う。
# 拡張の入れ替えを減らし、公証を待たずに試せるようにするため。
EXT_HASH=$(cat $(find CameraExtension Packages/MinamoKit/Sources/MinamoShared -name '*.swift' | sort) \
  Config/CameraExtension-Info.plist Config/CameraExtension.entitlements Config/Shared.xcconfig Minamo.xcodeproj/project.pbxproj \
  | shasum -a 256 | cut -c1-16)
INSTALLED_HASH=$(/usr/libexec/PlistBuddy -c 'Print :MinamoSourceHash' "$INSTALLED/$EXT_PATH/Contents/Info.plist" 2>/dev/null || true)
if [ "$EXT_HASH" = "$INSTALLED_HASH" ]; then
  step "拡張は変更がないので、入っているものを使います"
  rm -rf "${APP:?}/$EXT_PATH"
  ditto "$INSTALLED/$EXT_PATH" "$APP/$EXT_PATH"
else
  $NOTARIZE || fail "拡張に変更があるため、公証を省けません（--skip-notarize を外してください）"
  /usr/libexec/PlistBuddy -c "Add :MinamoSourceHash string $EXT_HASH" "$APP/$EXT_PATH/Contents/Info.plist"
  step "署名（拡張）"
  codesign --force --options runtime --timestamp --sign "$IDENTITY" \
    --entitlements Config/CameraExtension.entitlements "$APP/$EXT_PATH"
fi

step "署名（アプリ）"
cp "$PROFILE" "$APP/Contents/embedded.provisionprofile"
xattr -cr "$APP"
codesign --force --options runtime --timestamp --sign "$IDENTITY" --entitlements Config/App.entitlements "$APP"
codesign --verify --deep --strict "$APP"

if $NOTARIZE; then
  step "公証（数分かかります）"
  ditto -c -k --keepParent "$APP" .build/Minamo.zip
  # notarytool は不合格でも成功扱いで終わるので、結果の文字を確かめる
  xcrun notarytool submit .build/Minamo.zip --keychain-profile "$NOTARY_PROFILE" --wait 2>&1 | tee .build/notary.log
  if ! grep -q 'status: Accepted' .build/notary.log; then
    ID=$(awk '/^ *id:/ {print $2; exit}' .build/notary.log)
    fail "公証に通りませんでした。詳細: xcrun notarytool log $ID --keychain-profile $NOTARY_PROFILE"
  fi
  for attempt in 1 2 3 4 5; do
    xcrun stapler staple "$APP" && break
    [ "$attempt" = 5 ] && fail "公証の結果をアプリに付けられませんでした"
    sleep 15
  done
  spctl --assess --type execute --verbose=2 "$APP"
fi

if $INSTALL; then
  step "$INSTALLED に入れます"
  pkill -x Minamo || true
  while pgrep -x Minamo > /dev/null; do sleep 0.2; done
  rm -rf "$INSTALLED"
  ditto "$APP" "$INSTALLED"
  # ditto は元の更新日時を引き継ぐ。新しくしないと、Finder などに古いアイコンが残ることがある
  touch "$INSTALLED"
  open "$INSTALLED"
fi
step "できました: $($INSTALL && echo "$INSTALLED" || echo "$APP")"
