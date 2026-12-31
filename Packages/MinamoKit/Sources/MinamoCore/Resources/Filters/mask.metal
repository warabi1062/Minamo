// @name "マスク"
// @about "「マスク」につないだ絵の形で切り抜く"
// @category "基本"
//
// 「マスク」につないだ絵の形で切り抜く。
//
// ■ 2 本目の入力
//   「@input 名前 "ラベル"」と書くと、ノードに入力が増え、in.名前(uv) でその絵の色を読める。
//   位置は画面で見たとおりに重なるので、マスクのソースを動かすと切り抜く場所も動く。
//   つながっていない間は、フィルター全体が素通しになる。

// @input mask "マスク"
// @param invert     "反転"         0.0 1.0 0.0
// @param brightness "明るさも使う" 0.0 1.0 0.0

float4 filter(float2 uv, Input in) {
    float4 c = in.source(uv);
    float4 m = in.mask(uv);
    // ふつうは不透明なところを残す。「明るさも使う」を上げると、白いところほど残す
    float amount = m.a * mix(1.0, dot(m.rgb, float3(0.2126, 0.7152, 0.0722)), brightness);
    c.a *= mix(amount, 1.0 - amount, invert);
    return c;
}
