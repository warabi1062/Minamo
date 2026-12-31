# リリースの手順

`v0.2.0` のようなタグを push すると、GitHub Actions（`.github/workflows/release.yml`）がテスト・ビルド・署名・公証をして、アプリの zip を付けた下書きを Releases に作る。公開は、中身を確かめてから手で行う。

## リリースする

main を最新にしてから、タグを付けて push する。

```bash
git switch main && git pull
git tag v0.2.0
git push origin v0.2.0
```

終わったら、Releases の下書きから zip をダウンロードして動かし、問題がなければ「Publish release」を押す。

- アプリのバージョンはタグから決まる。`Config/Shared.xcconfig` の `MARKETING_VERSION` は手元のビルド用なので、リリースのために書き換えない（書き換えると、拡張も変わったことになる）
- main にないコミットのタグや、`v0.2.0` の形でないタグは、エラーで止まる

## 拡張の番号

カメラの拡張は、番号（`CFBundleVersion`）が変わると、使う人の Mac で入れ替わる。中身が同じなら入れ替わらないように、番号には拡張のもとになるファイルを最後にコミットした日時（UTC）を使う。対象のファイルは `Scripts/build.sh` の `EXT_SOURCES` にある。

拡張を変えたリリースでは、入れ替えた後に Mac の再起動が必要になることがある。macOS が古い拡張の終了を待たずに新しい拡張を起動しようとして失敗し、カメラが一覧から消えるため（macOS 27.2.1 で確認）。リリースノートに書いておく。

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
