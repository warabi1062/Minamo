// @name "色調補正"
// @about "明るさ・コントラスト・彩度・色温度を整える"
// @category "基本"
//
// 明るさ・コントラスト・彩度・色温度を整える。いちばん簡単な形の見本でもある。
//
// ■ 書き方
//   float4 filter(float2 uv, Input in) を 1 つ書くと、1 ピクセルごとに呼ばれる。
//     uv            … 位置。左上が (0, 0)、右下が (1, 1)
//     in.source(uv) … その位置の色。rgb も a（不透明度）も 0〜1
//   返した色が、そのまま新しい色になる。
//
// ■ スライダー
//   下のように「@param 名前 "ラベル" 最小 最大 初期値」と書くと、画面にスライダーが出て、
//   コードの中でその名前をそのまま使える。

// @param brightness  "明るさ"       -0.5 0.5 0.0
// @param contrast    "コントラスト"  0.0 2.0 1.0
// @param saturation  "彩度"          0.0 2.0 1.0
// @param temperature "色温度"       -1.0 1.0 0.0
// @sample contrast 1.25
// @sample saturation 1.5
// @sample temperature 0.5

float4 filter(float2 uv, Input in) {
    float4 c = in.source(uv);

    // 明るさは足す。コントラストは、真ん中の灰色（0.5）からの差を広げる
    c.rgb = (c.rgb - 0.5) * contrast + 0.5 + brightness;

    // 彩度は、白黒にした色との差を広げる
    float gray = dot(c.rgb, float3(0.2126, 0.7152, 0.0722));
    c.rgb = mix(float3(gray), c.rgb, saturation);

    // 色温度は、上げると赤寄り、下げると青寄り
    c.rgb += float3(0.1, 0.0, -0.1) * temperature;

    // a は変えずに返す。0〜1 をはみ出した色は、自動で範囲に収まる
    return c;
}
