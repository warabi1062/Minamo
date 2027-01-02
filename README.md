# Minamo

A virtual camera for Mac. Arrange your sources, connect effects as nodes, and pick Minamo as the camera in Zoom, Google Meet and other apps.

It does one thing: make the picture your camera shows. There is no streaming, recording or audio.

> The app's interface is in Japanese only for now.

## Features

- **Sources**: video from any app that supports [Syphon](https://syphon.info), images, text, solid colors, and 13 moving patterns such as hexagons, cubes and overlapping waves
- **Node editor**: chain, branch and share effects, and let them switch on or change over time
- **61 built-in filters**: from blur, shadow and chroma key to glitch, hologram and rotating 3D text
- **Your own filters**: a single Metal file each, applied to the live video every time you save
- **Scenes**: switch between setups without interrupting the call

## Install

Requires macOS 14 or later.

1. Open the DMG from [Releases](https://github.com/warabi1062/Minamo/releases) and drag Minamo to Applications
2. Open Minamo and click 仮想カメラをインストール (Install Virtual Camera)
3. In System Settings → General → Login Items & Extensions, turn on the camera extension for Minamo
4. Choose Minamo as the camera in your meeting app

Then press <kbd>Shift</kbd> + <kbd>A</kbd> in the node editor to add a source or a filter. The [usage guide](docs/usage.md) covers the rest.

## Write a filter

This is a complete filter. `@param` becomes a slider in the app.

```metal
// @name "Invert"
// @param strength "Strength" 0.0 1.0 0.5

float4 filter(float2 uv, Input in) {
    float4 c = in.source(uv);
    c.rgb = mix(c.rgb, 1.0 - c.rgb, strength);
    return c;
}
```

See [Writing filters](docs/filters.md) for everything a filter can do.

## Build

Compositing and filters live in a Swift package, which you can test without a signing certificate:

```bash
swift test --package-path Packages/MinamoKit
```

Running the virtual camera needs an app signed with a Developer ID, because macOS only loads signed and notarized camera extensions. See [Building and releasing](docs/release.md).

## License

Minamo is available under the [MIT License](LICENSE).

It includes the receiving part of [Syphon](https://github.com/Syphon/Syphon-Framework), which is under [its own license](Packages/MinamoKit/Sources/Syphon/License.txt).
