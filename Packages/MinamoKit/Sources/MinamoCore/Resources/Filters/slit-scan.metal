// @name "帯ずらし"
// @about "帯の下へ行くほど映像が遅れ、動くと体がぐにゃりと伸びる"
// @category "動きと変形"
//
// Only shows when something moves. While still, it looks the same as the original.
//
// How it works:
//   A line sweeps the image from top to bottom, and only where it passes is updated to the current image.
//   The rest stays as it was in the previous output, so it lags by the time since the line passed.

// @previous
// @param strength "強さ"       0.0 1.0 1.0
// @param delay    "遅れ（秒）" 0.1 3.0 1.0
// @param count    "帯の数"     1.0 12.0 2.0
// @sample delay 1.0

float4 filter(float2 uv, Input in) {
    float wait = delay * strength;
    // If the delay is so short that one frame updates everything, it is the same as the original
    if (wait < 0.07) { return in.source(uv); }

    float since = fract(in.time / wait - uv.y * floor(count + 0.5));
    // Update two frames' worth, so that nothing is left out when the frame interval varies a little
    if (since * wait < 2.0 / 30.0) { return in.source(uv); }
    return in.previous(uv);
}
