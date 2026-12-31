// @name "色調補正"
// @about "明るさ・コントラスト・彩度・色温度を整える"
// @category "基本"
//
// Adjusts brightness, contrast, saturation and color temperature. Also serves as an example of the simplest kind of filter.
//
// How to write a filter:
//   Write one float4 filter(float2 uv, Input in), and it is called for every pixel.
//     uv            … the position. (0, 0) is the top left and (1, 1) is the bottom right
//     in.source(uv) … the color there. Both rgb and a (opacity) are 0 to 1
//   The returned color becomes the new color as is.
//
// Sliders:
//   Write @param name "Label" minimum maximum default, as below, to get a slider on screen.
//   The name can be used directly in the code.

// @param brightness  "明るさ"       -0.5 0.5 0.0
// @param contrast    "コントラスト"  0.0 2.0 1.0
// @param saturation  "彩度"          0.0 2.0 1.0
// @param temperature "色温度"       -1.0 1.0 0.0
// @sample contrast 1.25
// @sample saturation 1.5
// @sample temperature 0.5

float4 filter(float2 uv, Input in) {
    float4 c = in.source(uv);

    // Brightness is added. Contrast widens the difference from middle gray (0.5)
    c.rgb = (c.rgb - 0.5) * contrast + 0.5 + brightness;

    // Saturation widens the difference from the black and white version
    float gray = dot(c.rgb, float3(0.2126, 0.7152, 0.0722));
    c.rgb = mix(float3(gray), c.rgb, saturation);

    // Higher color temperature is redder, and lower is bluer
    c.rgb += float3(0.1, 0.0, -0.1) * temperature;

    // Return a unchanged. Colors beyond 0 to 1 are clamped automatically
    return c;
}
