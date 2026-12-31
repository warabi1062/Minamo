#!/bin/bash
# ビルド → 署名 → 公証 → （--install なら）/Applications へ配置
#
#   Scripts/build.sh                 公証済みのアプリを dist/ に作る
#   Scripts/build.sh --install       さらに /Applications に入れて起動する
#   Scripts/build.sh --install --skip-notarize
#                                    公証を省いて素早く試す（拡張に変更がないときだけ使える）
#   Scripts/build.sh --dmg --version 0.2.0
#                                    配布用の DMG も dist/ に作る（CI が使う）
set -euo pipefail
cd "$(dirname "$0")/.."

APP_ID=com.warabi1062.minamo
EXT_ID=$APP_ID.CameraExtension
TEAM_ID=B2YWFAZNR6
IDENTITY="${MINAMO_IDENTITY:-Developer ID Application: Kohei Miura ($TEAM_ID)}"
PROFILE="${MINAMO_PROFILE:-Config/Minamo_Developer_ID.provisionprofile}"
# 公証の認証情報。CI では API キー、手元ではキーチェーンに保存したものを使う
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
    --version) APP_VERSION="${2:?--version の後にバージョンを書いてください}"; shift ;;
    *) echo "使い方: $0 [--install] [--dmg] [--skip-notarize] [--version バージョン]" >&2; exit 2 ;;
  esac
  shift
done

fail() { echo "エラー: $*" >&2; exit 1; }
step() { echo "==> $*"; }

# notarize <送るファイル> <結果を付けるもの>
notarize() {
  # notarytool は不合格でも成功扱いで終わるので、結果の文字を確かめる
  xcrun notarytool submit "$1" "${NOTARY_AUTH[@]}" --wait 2>&1 | tee .build/notary.log
  if ! grep -q 'status: Accepted' .build/notary.log; then
    ID=$(awk '/^ *id:/ {print $2; exit}' .build/notary.log)
    [ -z "$ID" ] || xcrun notarytool log "$ID" "${NOTARY_AUTH[@]}" >&2 || true
    fail "公証に通りませんでした"
  fi
  for attempt in 1 2 3 4 5; do
    xcrun stapler staple "$2" && break
    [ "$attempt" = 5 ] && fail "公証の結果を付けられませんでした: $2"
    sleep 15
  done
}

[ -f "$PROFILE" ] || fail "プロビジョニングプロファイルがありません: $PROFILE"

INSTALLED=/Applications/Minamo.app
DERIVED=.build/release
BUILT=$DERIVED/Build/Products/Release/Minamo.app
APP=dist/Minamo.app
EXT_PATH=Contents/Library/SystemExtensions/$EXT_ID.systemextension
VERSION=$(date -u +%Y%m%d.%H%M%S)

# 拡張は、番号が変わると使う人の Mac で入れ替わる。中身が同じなら、どこで作っても同じ番号になるように、
# もとになるファイルを最後にコミットした日時を使う。コミットしていない変更があるときは、今の日時にする
EXT_SOURCES=(CameraExtension Packages/MinamoKit/Sources/MinamoShared Config/CameraExtension-Info.plist
  Config/CameraExtension.entitlements Config/Shared.xcconfig Minamo.xcodeproj/project.pbxproj)
[ "$(git rev-parse --is-shallow-repository)" = false ] || fail "Git の履歴が途中までしかないため、拡張の番号を決められません"
EXT_VERSION=$VERSION
if [ -z "$(git status --porcelain -- "${EXT_SOURCES[@]}")" ]; then
  EXT_VERSION=$(TZ=UTC git log -1 --format=%cd --date=format-local:%Y%m%d.%H%M%S -- "${EXT_SOURCES[@]}")
fi

step "ビルド（${VERSION}、拡張は ${EXT_VERSION}）"
mkdir -p .build dist
xcodebuild -project Minamo.xcodeproj -scheme Minamo -configuration Release \
  -destination 'generic/platform=macOS' -derivedDataPath "$DERIVED" \
  CURRENT_PROJECT_VERSION="$VERSION" ${APP_VERSION:+MARKETING_VERSION="$APP_VERSION"} build > .build/build.log 2>&1 \
  || { grep -E 'error:' .build/build.log >&2 || tail -20 .build/build.log >&2; fail "ビルドに失敗しました（.build/build.log）"; }

rm -rf "$APP"
ditto "$BUILT" "$APP"

# 同じ番号の拡張が入っていれば、公証を待たずに試せるように、それをそのまま使う。
INSTALLED_EXT_VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$INSTALLED/$EXT_PATH/Contents/Info.plist" 2>/dev/null || true)
if [ "$EXT_VERSION" = "$INSTALLED_EXT_VERSION" ]; then
  step "拡張は変更がないので、入っているものを使います"
  rm -rf "${APP:?}/$EXT_PATH"
  ditto "$INSTALLED/$EXT_PATH" "$APP/$EXT_PATH"
else
  $NOTARIZE || fail "拡張に変更があるため、公証を省けません（--skip-notarize を外してください）"
  /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $EXT_VERSION" "$APP/$EXT_PATH/Contents/Info.plist"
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
  notarize .build/Minamo.zip "$APP"
  spctl --assess --type execute --verbose=2 "$APP"
fi

if $DMG; then
  DMG_PATH=dist/Minamo-$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist").dmg
  step "DMG（${DMG_PATH}）"
  # 開いた窓に、アプリと「アプリケーション」を並べる。背景と並びは Scripts/make-dmg-layout.sh で作ったもの
  rm -rf .build/dmg
  mkdir .build/dmg
  ditto "$APP" .build/dmg/Minamo.app
  ln -s /Applications .build/dmg/Applications
  cp Design/dmg/background.tiff .build/dmg/.background.tiff
  cp Design/dmg/window.dsstore .build/dmg/.DS_Store
  # 背景は「ボリューム名と場所」で探されるので、ボリューム名にバージョンを入れない
  hdiutil create -quiet -ov -volname Minamo -fs HFS+ -format UDZO -srcfolder .build/dmg "$DMG_PATH"
  hdiutil verify -quiet "$DMG_PATH"
  codesign --force --timestamp --sign "$IDENTITY" --identifier "$APP_ID.dmg" "$DMG_PATH"
  if $NOTARIZE; then
    # 中のアプリにも結果を付けてあるので、取り出した後はネットにつながっていなくても開ける
    step "DMG の公証（数分かかります）"
    notarize "$DMG_PATH" "$DMG_PATH"
    spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG_PATH"
  fi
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
step "できました: $($INSTALL && echo "$INSTALLED" || echo "$APP")${DMG_PATH:+ と $DMG_PATH}"
