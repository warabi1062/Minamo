// @name "3D化"
// @about "絵に厚みと丸みを付ける。後ろに「回転」をつなぐと、立体として見える"
// @category "動きと変形"
//
// Makes the image a solid object of the same shape all the way through. This filter only decides the shape. The rotation
// filter draws it, so connect that one after this.
//
// How it works:
//   The depth and round directives pass the values on to the filters after this one, which read them as in.depth and in.round.

// @depth thickness
// @round radius
// @param thickness "厚み"  0.0 300.0 60.0
// @param radius    "丸み"  0.0 150.0 20.0

float4 filter(float2 uv, Input in) {
    return in.source(uv);
}
