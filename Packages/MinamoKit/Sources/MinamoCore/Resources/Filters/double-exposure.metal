// @name "多重露光"
// @about "体の中に、街や星空など別の映像が浮かび上がる"
// @category "色と質感"
//
// How it works:
//   The same piece of film is exposed twice, and the light adds up. What was already bright stays bright, so the second
//   picture only shows in the dark parts of the first. Photographers use that: the shadows of a portrait hold a landscape.
//   Here the portrait is underexposed first and loses most of its color, to leave room for the second picture.

// @padding 1
// @input second "重ねる映像"
// @param under  "体の暗さ"     0.0 1.0 0.85
// @param gray   "体の色を抜く" 0.0 1.0 0.9
// @param zoom   "映像の大きさ" 0.3 4.0 0.7
// @param drift  "映像の動き"   0.0 1.0 0.5

float brightness(float3 c) { return dot(c, float3(0.2126, 0.7152, 0.0722)); }

float4 filter(float2 uv, Input in) {
    float4 c = in.source(uv);
    if (c.a <= 0.0) { return c; }
    float value = brightness(c.rgb);
    float3 first = mix(c.rgb, float3(value) * float3(1.06, 1.0, 0.92), gray);
    // More contrast, so that there are real shadows
    first = pow(first, float3(1.0 + under * 2.2)) * (1.0 - under * 0.3);

    float2 move = float2(sin(in.time * 0.45), cos(in.time * 0.33)) * drift * 0.16;
    // Fold back at the edges instead of running out of the picture
    float2 at = (uv - 0.5 + move) / zoom + 0.5;
    at = 1.0 - abs(1.0 - fmod(abs(at), 2.0));
    float4 s = in.second(clamp(at, 0.002, 0.998));
    float3 second = s.rgb * s.a;
    // Light adds up in linear values, and film runs out of silver slowly
    float3 light = pow(first, float3(2.2)) + pow(second, float3(2.2)) * (1.35 - 0.9 * value);
    float3 color = pow(1.0 - exp(-light * 1.5), float3(1.0 / 2.2));
    return float4(saturate(color), c.a);
}
