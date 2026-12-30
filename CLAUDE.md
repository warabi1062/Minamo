# CLAUDE.md

## プロジェクト

Mac 用の仮想カメラアプリ。Swift のアプリと Camera Extension（CoreMediaIO）で構成する。仕様とタスクは Linear のプロジェクト「Minamo」で管理する。

## 識別子

| 項目 | 値 |
|---|---|
| アプリの Bundle ID | `com.warabi1062.minamo` |
| 拡張の Bundle ID | `com.warabi1062.minamo.CameraExtension` |
| App Group | `B2YWFAZNR6.com.warabi1062.minamo` |

## 方針

- 合成とフィルターはアプリ側に置き、拡張は受け取った映像を出すだけにする（拡張の更新・再承認を減らすため）
- 開発中も Developer ID で署名して公証する。SIP は無効にしない
- プロビジョニングプロファイルや証明書はコミットしない
- 表示名は `Config/Shared.xcconfig` の `MINAMO_DISPLAY_NAME` だけで定義する
- 操作に迷ったら、プレビューは OBS に、ノード編集は Blender に合わせる。ソースもノードとして扱い、別の一覧は作らない
- ファイル名に日本語を使わない。アプリが作るファイルも同じ。フィルターの画面上の名前は `@name` で付ける
- フィルターの書式（`docs/filters.md`）を変えると自作フィルターが壊れるので、互換性に注意する

## コマンド

- テスト: `cd Packages/MinamoKit && swift test`
- 署名・公証して `/Applications` に入れる: `Scripts/build.sh --install`
- 拡張に変更がないとき、公証を省いて試す: `Scripts/build.sh --install --skip-notarize`

## 注意

- Metal ツールチェーンを入れなくてもビルドできるように、シェーダーはすべて実行時にコンパイルする（`.metal` は Resources として同梱する）
- `Packages/MinamoKit/Sources/Syphon/` は取り込んだ外部コードなので書き換えない
