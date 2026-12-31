// @name "反射"
// @about "床に映ったような、逆さの絵を下に足す"
// @category "基本"
//
// Shows a faint upside-down image below `floorHeight`. Adding `ripple` makes it look like water.

// @behind
// @param floorHeight "床の高さ" 0.0  1.0   1.0
// @param reach       "映る長さ" 20.0 256.0 200.0
// @param opacity     "濃さ"     0.0  1.0   0.5
// @param ripple      "揺れ"     0.0  1.0   0.2
// @param blur        "ぼかし"   0.0  1.0   0.3
// @padding reach
// @sample reach   90
// @sample opacity 0.8

// Premultiply so that colors of transparent areas don't bleed in
float4 read(float2 uv, Input in) {
    float4 c = in.source(uv);
    return float4(c.rgb * c.a, c.a);
}

// Undo the premultiplication
float4 straight(float4 c) {
    return c.a > 0.0 ? float4(c.rgb / c.a, c.a) : float4(0.0);
}

float4 filter(float2 uv, Input in) {
    float below = (uv.y - floorHeight) * in.size.y;
    if (below < 0.0 || below > reach) { return float4(0.0); }

    float wave = sin(below * 0.12 - in.time * 2.0) + 0.5 * sin(below * 0.31 + in.time * 3.1);
    float2 position = float2(uv.x + wave * ripple * 8.0 / in.size.x, floorHeight - below / in.size.y);
    // Gets blurrier and fainter away from the floor
    float spread = blur * 12.0 * below / reach;
    float4 sum = float4(0.0);
    for (int i = 0; i < 16; i++) {
        float angle = float(i) * 2.3999632, r = sqrt((float(i) + 0.5) / 16.0) * spread;
        sum += read(position + float2(cos(angle), sin(angle)) * r / in.size, in);
    }
    float4 c = straight(sum / 16.0);
    c.a *= opacity * (1.0 - below / reach);
    return c;
}
