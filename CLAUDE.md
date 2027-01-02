# CLAUDE.md

A virtual camera app for Mac, made of a Swift app and a camera extension (CoreMediaIO).

## Identifiers

| Item | Value |
|---|---|
| App bundle ID | `com.warabi1062.minamo` |
| Extension bundle ID | `com.warabi1062.minamo.CameraExtension` |
| App group | `B2YWFAZNR6.com.warabi1062.minamo` |

## Principles

- Write docs, comments and test names in English. Text shown in the app is Japanese
- Keep compositing and filters in the app. The extension only outputs the video it receives, so that it rarely needs updating and approving again
- Sign with a Developer ID and notarize during development too. Never disable SIP
- Never commit provisioning profiles or certificates
- Define the display name only as `MINAMO_DISPLAY_NAME` in `Config/Shared.xcconfig`
- When unsure how something should behave, follow OBS for the preview and Blender for the node editor. Sources are nodes too, so don't add a separate list for them
- Never use Japanese in file names, including files that the app creates. Filters get their display name from `@name`
- Changing the filter format (`docs/filters.md`) breaks people's own filters, so keep it compatible

## Commands

- Test: `swift test --package-path Packages/MinamoKit`
- See samples of all filters side by side: `swift run --package-path Packages/MinamoKit FilterGallery`
- Sign, notarize and install in `/Applications`: `Scripts/build.sh --install`
- Try changes without notarizing, when the extension hasn't changed: `Scripts/build.sh --install --skip-notarize`

## Notes

- All shaders are compiled at run time, so that building doesn't need the Metal toolchain. `.metal` files are bundled as resources
- `Packages/MinamoKit/Sources/Syphon/` is third-party code. Don't modify it
- In filter comments, don't start a line with `@` unless it is a directive
