// @name "帯ずらし"
// @about "帯の下へ行くほど映像が遅れ、動くと体がぐにゃりと伸びる"
// @category "動きと変形"
//
// 動いたときだけ効く。じっとしていると、元の絵と同じに見える。
//
// ■ しくみ
//   絵を上から下へなぞる線があり、線が通ったところだけを今の絵に描き替える。
//   ほかは前に出した絵のままなので、線が通ってからの時間だけ遅れて見える。

// @previous
// @param strength "強さ"       0.0 1.0 1.0
// @param delay    "遅れ（秒）" 0.1 3.0 1.0
// @param count    "帯の数"     1.0 12.0 2.0
// @sample delay 1.0

float4 filter(float2 uv, Input in) {
    float wait = delay * strength;
    // 1 コマで描き替わるほど短い遅れなら、元の絵と変わらない
    if (wait < 0.07) { return in.source(uv); }

    float since = fract(in.time / wait - uv.y * floor(count + 0.5));
    // コマの間隔が少しゆれても描き残さないように、2 コマ分の幅を描き替える
    if (since * wait < 2.0 / 30.0) { return in.source(uv); }
    return in.previous(uv);
}
