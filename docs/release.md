# リリースの手順

GitHub Actions の「Release」（`.github/workflows/release.yml`）を、バージョンを指定して実行する。テスト・ビルド・署名・公証をして、DMG を付けた下書きを Releases に作る。公開は、中身を確かめてから手で行う。

## リリースする

1. GitHub の「Actions」→「Release」→「Run workflow」を開く
2. ブランチは main のまま、バージョンに `0.2.0` のように入れて実行する
3. 終わったら、Releases の下書きから DMG をダウンロードし、Minamo を「アプリケーション」にドラッグして動かす
4. 問題がなければ「Publish release」を押す。このとき、ビルドしたコミットに `v0.2.0` のタグが付く

ターミナルから実行するときは、次のようにする。

```bash
gh workflow run release.yml -f version=0.2.0
```

- `Config/Shared.xcconfig` の `MARKETING_VERSION` は手元のビルド用なので、リリースのために書き換えない（書き換えると、拡張も変わったことになる）
- main 以外での実行、`0.2.0` の形でないバージョン、もうあるバージョンは、エラーで止まる。下書きを作り直すときは、先に前の下書きを消す

## DMG の窓

開いた窓の背景とアイコンの並びは、`Design/dmg/` にある。CI では Finder を使わず、できあがったファイルをそのまま入れる。

- 変えるときは、`background.svg` か `Scripts/make-dmg-layout.sh` を直し、手元でこのスクリプトを実行して、できた `background.tiff` と `window.dsstore` をコミットする
- 背景はボリューム名と場所で探されるので、ボリューム名（`Minamo`）と背景のファイル名を変えるときは、`Scripts/build.sh` も合わせる
- 公証は、アプリと DMG の 2 回行う。取り出した後のアプリが、ネットにつながっていなくても開けるようにするため

## 拡張の番号

カメラの拡張は、番号（`CFBundleVersion`）が変わると、使う人の Mac で入れ替わる。中身が同じなら入れ替わらないように、番号には拡張のもとになるファイルを最後にコミットした日時（UTC）を使う。対象のファイルは `Scripts/build.sh` の `EXT_SOURCES` にある。

### 入れ替えの失敗を防ぐ仕組み

macOS は、古い拡張の終了を待たずに新しい拡張を起動する。間に合わないと起動は断られ、やり直されないまま「有効」と記録されるので、カメラが一覧から消える（macOS 27.2 で確認）。アプリを開き直しても、同じ番号の拡張を入れ直しても戻らず、Mac の再起動がいる。

これを防ぐため、アプリは先に古い拡張へ合図を送り、終わらせてから入れ替える（`ExtensionRetirement`）。

- 合図を受け取るのは古い拡張なので、合図の仕組みがない拡張（番号が 20261230.114330 以前）からの入れ替えでは防げない
- `ExtensionRetirement` の合図の名前や番号の表し方を変えると、前の拡張に伝わらなくなる
- 入れ替えの間は、カメラが数秒消える。会議アプリによっては、その間に Mac の本物のカメラへ自動で切り替わる（Photo Booth で確認）。拡張を変えたリリースのノートには「通話中に更新しないでください」と書く
- それでもカメラが見えないとき、アプリは 1 回だけ自動で開き直し、だめなら Mac の再起動を案内する

## 初めに 1 回だけ行う準備

GitHub の Secrets に、次の 6 つを登録する。値はこのリポジトリにコミットしない。

| 名前 | 中身 |
|---|---|
| `CERTIFICATE_P12_BASE64` | Developer ID Application 証明書（秘密鍵を含む .p12）を base64 にしたもの |
| `CERTIFICATE_PASSWORD` | .p12 を書き出すときに決めたパスワード |
| `PROVISIONING_PROFILE_BASE64` | `Config/Minamo_Developer_ID.provisionprofile` を base64 にしたもの |
| `NOTARY_KEY_P8` | App Store Connect の API キー（.p8）の中身 |
| `NOTARY_KEY_ID` | その API キーのキー ID |
| `NOTARY_ISSUER_ID` | Issuer ID |

### 1. 証明書

1. 「キーチェーンアクセス」の「ログイン」→「自分の証明書」で、`Developer ID Application: …` を右クリックして書き出す
2. 形式は「個人情報交換（.p12）」、保存先はリポジトリの外にし、パスワードを決める
3. 登録する。2 つめのコマンドは、パスワードの入力を求められる

```bash
base64 -i ~/Desktop/minamo.p12 | gh secret set CERTIFICATE_P12_BASE64
```

```bash
gh secret set CERTIFICATE_PASSWORD
```

登録したら、.p12 は消すか、パスワードマネージャーに移す。

### 2. プロビジョニングプロファイル

```bash
base64 -i Config/Minamo_Developer_ID.provisionprofile | gh secret set PROVISIONING_PROFILE_BASE64
```

### 3. 公証用の API キー

1. [App Store Connect](https://appstoreconnect.apple.com/access/integrations/api) の「ユーザとアクセス」→「統合」→「App Store Connect API」→「チームキー」で、キーを作る。アクセス権は「デベロッパ」にする
2. .p8 をダウンロードする。ダウンロードは 1 回しかできない
3. 登録する。`XXXXXXXXXX` はファイル名に合わせる。後の 2 つは、同じ画面に出ている値の入力を求められる

```bash
gh secret set NOTARY_KEY_P8 < ~/Downloads/AuthKey_XXXXXXXXXX.p8
```

```bash
gh secret set NOTARY_KEY_ID
```

```bash
gh secret set NOTARY_ISSUER_ID
```

## 漏れたかもしれないとき

- API キーは、App Store Connect の同じ画面で取り消し、作り直して登録する
- 証明書は、[Apple Developer](https://developer.apple.com/account/resources/certificates/list) で取り消しを申請する。それまでに署名したアプリも開けなくなることがある
