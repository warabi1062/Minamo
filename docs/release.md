# Building and releasing

## Build the app

macOS only loads camera extensions that are signed and notarized, so this needs a paid Apple Developer account. System Integrity Protection can stay on.

The repository is set up for the maintainer's account. To use your own, replace the team ID `B2YWFAZNR6` and the bundle ID `com.warabi1062.minamo` everywhere they appear, then prepare these:

| What | Where |
|---|---|
| Developer ID Application certificate | Keychain. Set its name in `MINAMO_IDENTITY` |
| Developer ID provisioning profile for the app, with the System Extension and App Groups capabilities | `Config/Minamo_Developer_ID.provisionprofile`, or a path in `MINAMO_PROFILE`. Never commit it |
| Notarization credentials saved with `xcrun notarytool store-credentials` | Keychain. Set the profile name in `MINAMO_NOTARY_PROFILE` |

```bash
Scripts/build.sh --install
```

This builds, signs and notarizes the app, installs it in `/Applications`, and opens it. Without `--install`, it only creates the app in `dist/`. Add `--dmg` to create a DMG as well.

Notarization is only needed to install the extension. If the extension hasn't changed since the installed version, this takes a few seconds:

```bash
Scripts/build.sh --install --skip-notarize
```

## Release

Run the Release workflow on `main` with a version number. It tests, builds, signs and notarizes the app, and creates a draft release with the DMG.

```bash
gh workflow run release.yml -f version=0.2.0
```

Then download the DMG from the draft, try it, and publish the release. Publishing adds the tag `v0.2.0` to the commit that was built.

- To redo a draft, delete the old one first. The workflow stops if the version already exists
- Don't change `MARKETING_VERSION` in `Config/Shared.xcconfig` for a release. It is for local builds, and changing it counts as a change to the extension

### Secrets

The workflow needs these GitHub secrets.

| Name | Contents |
|---|---|
| `CERTIFICATE_P12_BASE64` | The Developer ID Application certificate with its private key, exported as .p12 and encoded in base64 |
| `CERTIFICATE_PASSWORD` | The password chosen when exporting the .p12 |
| `PROVISIONING_PROFILE_BASE64` | The provisioning profile, encoded in base64 |
| `NOTARY_KEY_P8` | The contents of an App Store Connect API key (.p8). A team key with the Developer role is enough |
| `NOTARY_KEY_ID` | The key ID of that API key |
| `NOTARY_ISSUER_ID` | The issuer ID shown on the same page |

If one of them may have leaked, revoke the API key in App Store Connect or the certificate in Apple Developer, and register a new one. Revoking the certificate can also keep apps already signed with it from opening.

## The extension's version

macOS replaces the camera extension whenever its version (`CFBundleVersion`) changes. To avoid needless replacements, the version is the time of the last commit that touched its source files, which are listed as `EXT_SOURCES` in `Scripts/build.sh`.

During a replacement, the camera disappears for a few seconds, and some meeting apps switch to the Mac's real camera. If a release changes the extension, tell people in the release notes not to update during a call.

### Why the app shuts down the old extension first

macOS starts the new extension without waiting for the old one to exit. If the old one is too slow, the launch is refused and never retried, but the extension is still recorded as enabled. The camera then stays missing until the Mac restarts (seen on macOS 27.2).

To prevent this, the app signals the old extension to exit before replacing it (`ExtensionRetirement`). The old extension is the one that receives the signal, so changing the signal's name or how versions are encoded would break updates from earlier versions.

## The DMG window

`Design/dmg/` holds the background and the icon layout of the DMG window. To change them, edit `background.svg` or `Scripts/make-dmg-layout.sh`, run the script locally, and commit the resulting `background.tiff` and `window.dsstore`.
