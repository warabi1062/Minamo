// @name "波打ち"
// @about "水面のように、絵をゆらゆらとゆがめる"
// @category "動きと変形"
//
// Distorts the image gently, like the surface of water.
//
// Distorting an image:
//   Shifting where colors are read from, instead of changing the colors, changes the shape of the image.
// Handling the edges:
//   Reading outside the image gives transparent, so fold back at the edges and read the inside like a mirror.

// @param strength "強さ"     0.0 1.0   0.5
// @param width    "ゆれ幅"   0.0 100.0 30.0
// @param count    "波の数"   0.5 20.0  3.0
// @param speed    "速さ"     0.0 3.0   0.4

float4 filter(float2 uv, Input in) {
    float time = fract(in.time * speed);
    float2 offset;
    offset.x = sin((uv.y * count + time) * 2.0 * M_PI_F);
    offset.y = cos((uv.x * count + time) * 2.0 * M_PI_F) * 0.5;
    float2 position = uv + offset * width * strength / in.size;
    return in.source(1.0 - abs(1.0 - abs(position)));
}
