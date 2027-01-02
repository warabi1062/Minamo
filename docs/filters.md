# Writing filters

A filter is a single file with the extension `.metal`. Put it in this folder, and it appears in the app. The video updates every time you save.

```
~/Library/Application Support/Minamo/Filters
```

- To start from a template, open the add menu (追加) in the node editor and choose 新しく作る… (New)
- To start from a built-in filter, right-click its node and choose コピーを作って編集… (Edit a Copy)
- To use a file from someone else, drop it on the node editor. It is copied to the folder

`.metal` files written for other apps or games don't work, even though they have the same extension.

## A minimal example

```metal
// @name "Invert"
// @param strength "Strength" 0.0 1.0 0.5

float4 filter(float2 uv, Input in) {
    float4 c = in.source(uv);
    c.rgb = mix(c.rgb, 1.0 - c.rgb, strength);
    return c;
}
```

`filter` is called for every pixel, and the color it returns becomes the new color. No `#include` or other setup is needed. Add helper functions freely.

## What you can use

| Code | Meaning |
|---|---|
| `uv` | The position. (0, 0) is the top left and (1, 1) is the bottom right |
| `in.source(uv)` | The color at that position. Transparent outside the image |
| `in.size` | The size of the original image in pixels. `offset / in.size` converts pixels to `uv` |
| `in.time` | Elapsed time in seconds |
| `in.depth` | How thick the image is, in pixels. 0 unless an earlier filter gave it a thickness |
| `in.round` | The radius of its rounded edges, in pixels. 0 if they are sharp |

Both `rgb` and `a` (opacity) are 0 to 1. `rgb` holds sRGB values, the same as in an image editor, and is not premultiplied by `a`. Return colors in the same form.

## Sliders: `@param`

```metal
// @param name "Label" minimum maximum default
```

This adds a slider to the node. Any function can use the name directly as a `float`. When you edit the file, parameters with the same name keep their values.

## Name and description: `@name`, `@about`, `@category`, `@sample`

```metal
// @name "Invert"
// @about "Inverts the colors"
// @category "Color"
// @sample strength 1.0
```

All of these are optional.

- `@name` is the name shown in the app. Without it, the file name is used. Settings are tied to the file name, so the name can change at any time
- `@about` is shown in the add menu, next to a moving sample of the filter
- `@category` is the section of the add menu. The built-in ones are 基本 (basic), 光 (light), 色と質感 (color and texture), 動きと変形 (motion and distortion) and 背景 (background). Any other name creates a new section
- `@sample` sets a value for the sample only, for when the defaults don't show what the filter does. Write one per line

## Drawing outside the image: `@padding`

Filters normally draw only within the size of the original image. For outlines, shadows and anything else that goes beyond it, write how many pixels to add.

```metal
// @padding 20
// @padding width
```

The name of a `@param` adds as much as its value. In the added area, `uv` is below 0 or above 1. The maximum is 256.

`// @padding diagonal` adds enough for the image to turn in any direction, up to 1024.

## Drawing behind the image: `@behind`

Use this to add something behind the original, such as a shadow. `filter` returns **only the addition**, and the app draws the original on top.

```metal
// @name "Simple shadow"
// @behind
// @padding 20

float4 filter(float2 uv, Input in) {
    return float4(0.0, 0.0, 0.0, in.source(uv - 20.0 / in.size).a * 0.5);
}
```

- The node gets a switch, 元の絵も重ねる (overlay the original). With it off, only the addition comes out, so other filters can be applied to the shadow alone. An effect set this way outputs nothing while it is switched off
- Fill the area hidden by the original too. Otherwise a hole shows when the addition is moved on its own
- Can't be combined with `@previous`
- Don't use it for filters that change the image itself

## Distance from the outline: `@distance`

With `// @distance`, `in.distance(uv)` returns how far a point is from the outline of the image, in pixels. It is positive inside, negative outside, and never beyond 150 inside the image. This is much faster than looking around each point yourself.

```metal
// @distance
// @param width "太さ" 1.0 50.0 10.0

float4 filter(float2 uv, Input in) {
    float4 c = in.source(uv);
    return in.distance(uv) < width ? float4(1.0, 1.0, 1.0, c.a) : c;
}
```

- The outline is where the opacity is 0.5. The edges of the image count as part of it
- It is measured anew in every frame, so leave it out of filters that don't need it

## Thickness: `@depth`, `@round`

An image is flat, but a filter can say how thick the object in it is. The filters after it read this as `in.depth`. The built-in 3D化 (extrude) and 回転 (rotate) work together this way.

```metal
// @depth 60
// @depth thickness
// @round 20
```

- The name of a `@param` uses its value
- `@round` is the radius of the edges, read as `in.round`. It works the same way
- Without `@depth`, the thickness passes through unchanged, so color filters can go in between
- A filter that draws the thickness itself should have `@depth 0`, because its result is flat
- Merging makes the image flat again

## Patterns: `@source`

A file with `// @source` draws a picture of its own, such as a moving background. It appears under 模様 (patterns) in the add menu, and is used as a source instead of an effect.

```metal
// @name "Stripes"
// @source
// @param speed "Speed" 0.0 2.0 0.5

float4 filter(float2 uv, Input in) {
    float stripe = step(0.5, fract(uv.x * 10.0 + in.time * speed));
    return float4(0.2, 0.4, 0.8, stripe);
}
```

- There is no image to read, so `in.source` and the directives about it (`@input`, `@padding`, `@behind`, `@distance`, `@depth` and `@round`) can't be used. `@previous` can
- `in.size` is the size of the output, 1920 x 1080. Samples are smaller, so express sizes as a part of `in.size.y`
- `@category` isn't used, because all patterns are in one section

## More inputs: `@input`

```metal
// @input name "Label"
```

This adds an input to the node, and `in.name(uv)` reads its color. Up to 4 can be added. The built-in mask filter (マスク) is an example.

- Images line up as they appear on screen, so use the same `uv` as for the first one
- While any input is unconnected, the whole filter passes the image through
- `source`, `size` and `time` can't be used as names

## The previous image: `@previous`

With this, `in.previous(uv)` reads the color this filter returned one frame ago. It makes effects that span time, such as trails.

```metal
// @name "Simple trail"
// @previous

float4 filter(float2 uv, Input in) {
    return mix(in.source(uv), in.previous(uv), 0.8);
}
```

- The returned image is read again in the next frame, so it fades a little each time. How fast depends on the frame rate, which is 30 or 60 fps
- `uv` means the same as in `in.source(uv)`, including the area added by `@padding`
- It starts out transparent. It also starts over after switching scenes, switching the filter back on, a change in the size of the image, or saving the file
- One image is kept for every video the filter applies to, so leave it out if you don't need it
- Can't be used in a file that has an `@input` named `previous`

## Effects that come and go

Every filter has a switch, so connecting an on/off cycle (オン・オフの周期) is enough. The file needs nothing for this.

To vary the strength each time, add a `strength` parameter and connect a number cycle (数値の周期). Built-in filters that have a `strength` return the original image when it is 0:

```metal
if (strength <= 0.0) { return in.source(uv); }
```

## Before and after a merge

- Before a merge node (レイヤー合成), a filter applies to the source at its original size, before it is positioned and scaled
- After a merge node, it always applies to a 1920×1080 image, which is scaled to the output size at the very end. `@padding` has no effect there
- Empty areas after a merge are still transparent. The black background is added by the final output, so shadows and outlines follow the combined shape

## Mistakes and limits

If the file has an error, the app shows the reason with a line number and keeps using the last version that worked.

- A filter draws once per frame, so effects that need several passes aren't possible
- `constant` values can't be declared at the top level of the file. Use `#define` instead
