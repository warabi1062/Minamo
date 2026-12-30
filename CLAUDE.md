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
- 表示名は後から差し替えられるように、1 か所で定義する
- 操作に迷ったら OBS に合わせる
