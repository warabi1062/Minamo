# Minamo

OBS から仮想カメラに要らないものを抜き、フィルターの自作を楽にした Mac 用の仮想カメラアプリ。

[Glemir](https://github.com/warabi1062/Glemir) のアバター映像を、社内 MTG や友達との通話で使うために作っている。名前は「水面（みなも）」から。

> 開発中。

## できること

- **出力**: 1920×1080 / 30fps 固定。アプリの起動中は常に映像を出す
- **ソース**: Syphon・画像・単色。複数置けて、移動・拡大縮小・前後の入れ替えが自由
- **フィルター**: Metal の 1 ファイル。ソースごと・シーンごとに重ねがけでき、保存で即反映する
- **シーン**: ソースとそのフィルターは全シーンで共有し、配置はシーンごとに持つ
- **操作感**: 迷ったら OBS と同じ。普段はメニューバーに常駐する

配信・録画・音声・トランジションは扱わない。

## 仕組み

```
ソース → [フィルター…] → 位置・サイズ → 重ねる → [シーンフィルター…] → Camera Extension → Zoom / Meet
```

合成とフィルターはアプリ側で行い、Camera Extension は受け取った映像を出すだけにする。

## 使い方

1. 「アプリケーション」フォルダの Minamo を開き、「仮想カメラを入れる」を押す
2. システム設定の「一般」→「ログイン項目と機能拡張」→「カメラ機能拡張」で Minamo をオンにする
3. 会議アプリのカメラで Minamo を選ぶ

プレビューの操作は OBS に合わせている。

| 操作 | 動き |
|---|---|
| ドラッグ | 移動。端と中央に吸着する |
| 四隅・辺をドラッグ | 拡大縮小。Shift で縦横比を保たない |
| Command を押しながら | 吸着しない |
| 矢印キー | 1 ピクセルずつ移動。Shift で 10 ピクセル |
| 右クリック | 画面に合わせる・中央に置く・リセットなど |

フィルターの作り方は [docs/filters.md](docs/filters.md) を参照。

## ビルド

Xcode と次の 3 つが必要。

- Developer ID Application 証明書
- プロビジョニングプロファイル。`Config/Minamo_Developer_ID.provisionprofile` に置く（コミットしない）
- 公証の認証情報。`xcrun notarytool store-credentials` で `Glemir` の名前で保存したもの

```bash
Scripts/build.sh --install
```

ビルド・署名・公証をして `/Applications` に入れ、起動する。`--install` を外すと `dist/` に作るだけになる。別の証明書などを使うときは、環境変数 `MINAMO_IDENTITY` / `MINAMO_PROFILE` / `MINAMO_NOTARY_PROFILE` で指定する。SIP は有効のままでよい。

### 公証を待たずに試す

```bash
Scripts/build.sh --install --skip-notarize
```

作った Mac で動かすだけなら、アプリ本体に公証はいらない。公証が必要なのは拡張を入れるときなので、拡張（`CameraExtension/`、`MinamoShared`、`Config/` の関連ファイル）に変更がなければ、このコマンドで数秒で試せる。変更があるときはエラーで止まる。拡張に変更がない間は、公証する場合も含めて入っている拡張をそのまま使うので、入れ替えは起きない。

### テスト

```bash
cd Packages/MinamoKit && swift test
```

## 構成

| 場所 | 内容 |
|---|---|
| `App/` | 画面、メニューバー、ホットキー、拡張のインストール |
| `CameraExtension/` | 仮想カメラ。受け取った映像を出し、途切れたら待機画像を出す |
| `Packages/MinamoKit/Sources/MinamoCore/` | ソース・合成・フィルター・設定の保存・拡張への送信 |
| `Packages/MinamoKit/Sources/MinamoShared/` | アプリと拡張で共有する ID と映像の大きさ |
| `Packages/MinamoKit/Sources/Syphon/` | [Syphon](https://github.com/Syphon/Syphon-Framework) の受信部分（同じフォルダの License.txt に従う） |
| `Config/` | 表示名、Info.plist、権限 |

設定は `~/Library/Application Support/Minamo/document.json` に保存する。
