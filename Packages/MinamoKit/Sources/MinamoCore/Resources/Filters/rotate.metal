// @name "回転"
// @about "奥行きのある空間で回す。「3D化」の後につなぐと、厚みも見える"
// @category "動きと変形"
//
// Turns the image around its center in space. An image with a thickness turns as a solid object, and others as a thin card.
// From behind, the image is mirrored, like a sign seen from the back.
//
// Axis:
//   At 0 degrees it is vertical, like a revolving door (the y axis). At 90 it is horizontal, like a wheel rolling toward
//   you (the x axis). Tilting it all the way back points it at you, and the image spins like a clock hand (the z axis).
//
// How it works:
//   Follows the line of sight from the camera through each pixel. Instead of turning the object, turns the line the other
//   way, and looks for where it first meets the front, the back or a side.
//   Rounded edges make the object thinner toward its outline. At a height near the front or back, a point is inside only
//   if it is far enough from the outline, which is checked with a ring of points around it.

// @depth 0
// @round 0
// @padding diagonal
// @param speed       "速さ（回転/秒）"     -3.0   3.0   0.25
// @param angle       "角度（度）"          -180.0 180.0 0.0
// @param axis        "軸の向き（度）"      0.0    180.0 0.0
// @param tilt        "軸を奥へ倒す（度）"  0.0    90.0  0.0
// @param perspective "遠近感"              0.0    1.0   0.3
// @param side        "側面の明るさ"        0.0    1.0   0.5

// Turns v around the axis n
float3 turned(float3 v, float3 n, float radians) {
    return v * cos(radians) + cross(n, v) * sin(radians) + n * dot(n, v) * (1.0 - cos(radians));
}

// The opacity at a point of the object, whose center is 0
float opacity(float2 point, Input in) {
    return in.source(point / in.size + 0.5).a;
}

// How far the outline is cut back at this height, for rounded edges
float cut(float z, float radius, Input in) {
    float over = abs(z) - (in.depth / 2.0 - radius);
    return over > 0.0 ? radius - sqrt(max(radius * radius - over * over, 0.0)) : 0.0;
}

bool isInside(float3 point, float radius, Input in) {
    if (opacity(point.xy, in) < 0.5) { return false; }
    float back = cut(point.z, radius, in);
    if (back < 0.25) { return true; }
    for (int i = 0; i < 12; i++) {
        float turn = float(i) * 0.5236;
        if (opacity(point.xy + float2(cos(turn), sin(turn)) * back, in) < 0.5) { return false; }
    }
    return true;
}

// The color of the surface at a point, lit from the upper left on the camera's side
float3 surface(float3 point, float2 along, float radius, float3 axisOfTurn, float radians, Input in) {
    // The side faces the way in which the opacity falls
    float back = cut(point.z, radius, in);
    float2 outward = float2(0.0);
    for (int i = 0; i < 16; i++) {
        float turn = float(i) * 0.3927;
        float2 direction = float2(cos(turn), sin(turn));
        outward -= direction * opacity(point.xy + direction * (back + 1.5), in);
    }
    outward = length(outward) > 0.01 ? normalize(outward) : -normalize(along);

    // On a rounded edge, the surface turns from the side toward the front or back
    float over = max(abs(point.z) - (in.depth / 2.0 - radius), 0.0);
    float forward = radius > 0.0 ? min(over / radius, 1.0) : 0.0;
    float3 normal = float3(outward * sqrt(1.0 - forward * forward), sign(point.z) * forward);
    float3 seen = turned(normal, axisOfTurn, radians);

    float4 c = in.source((point.xy - outward * 2.0) / in.size + 0.5);
    if (c.a <= 0.0) { c = in.source(point.xy / in.size + 0.5); }
    float3 light = normalize(float3(-0.5, -0.6, -0.6));
    // The front and back keep the colors of the image
    float shade = mix(side * (0.5 + max(dot(seen, light), 0.0)), 1.0, forward * forward);
    float shine = pow(max(dot(seen, normalize(light + float3(0.0, 0.0, -1.0))), 0.0), 20.0) * (1.0 - forward * forward) * side;
    return saturate(mix(c.rgb * shade, float3(1.0), radius > 0.0 ? shine : 0.0));
}

// Premultiplied color seen along one line of sight
float4 look(float2 pixel, float3 axisOfTurn, float radians, Input in) {
    // x goes right, y down, and z away from the camera
    float away = max(in.size.x, in.size.y) * 1.2 / max(perspective, 0.01);
    float3 from = turned(float3(0.0, 0.0, -away), axisOfTurn, -radians);
    float3 along = turned(normalize(float3(pixel, away)), axisOfTurn, -radians);
    along = select(along, float3(1e-6), abs(along) < 1e-6);

    // Where the line enters and leaves the box around the object
    float3 box = float3(in.size, max(in.depth, 0.02)) / 2.0;
    float3 a = (-box - from) / along, b = (box - from) / along;
    float3 nearest = min(a, b), farthest = max(a, b);
    float enter = max(max(nearest.x, nearest.y), nearest.z), leave = min(min(farthest.x, farthest.y), farthest.z);
    if (enter >= leave) { return float4(0.0); }

    float radius = min(in.round, in.depth / 2.0);
    float4 result = float4(0.0);
    if (nearest.z >= max(nearest.x, nearest.y)) {
        // The flat part of the front or back
        float3 point = from + along * enter;
        float4 c = in.source(point.xy / in.size + 0.5);
        if (radius <= 0.0) { result = float4(c.rgb * c.a, c.a); } else if (isInside(point, radius, in)) { return float4(c.rgb * c.a, c.a); }
        if (in.depth <= 0.0 || result.a > 0.99) { return result; }
    }
    if (in.depth <= 0.0) { return result; }

    // Go through the inside until something is there, in steps of at most 2 pixels along the image,
    // and small enough not to skip a rounded edge
    float distance = leave - enter;
    float needed = max(length(along.xy) * distance / 2.0, radius > 0.0 ? abs(along.z) * distance / max(radius / 4.0, 1.0) : 0.0);
    int steps = int(clamp(needed, 2.0, 160.0));
    float stride = distance / float(steps), empty = enter;
    for (int i = 0; i < steps; i++) {
        float here = enter + stride * (float(i) + 0.5);
        if (!isInside(from + along * here, radius, in)) { empty = here; continue; }
        // Narrow down where the surface is. The steps are already small on rounded edges
        float solid = here;
        for (int j = 0; j < (radius > 0.0 ? 4 : 5); j++) {
            float middle = (empty + solid) / 2.0;
            if (isInside(from + along * middle, radius, in)) { solid = middle; } else { empty = middle; }
        }
        float3 color = surface(from + along * solid, along.xy, radius, axisOfTurn, radians, in);
        return result + float4(color, 1.0) * (1.0 - result.a);
    }
    return result;
}

float4 filter(float2 uv, Input in) {
    float radians = (angle + fract(in.time * speed) * 360.0) * 0.0174533;
    float direction = axis * 0.0174533, lean = tilt * 0.0174533;
    float3 axisOfTurn = float3(sin(direction) * cos(lean), cos(direction) * cos(lean), sin(lean));

    float2 pixel = (uv - 0.5) * in.size;
    // Look through four points in each pixel for smooth edges
    float4 sum = float4(0.0);
    for (int i = 0; i < 4; i++) {
        float2 shift = float2(i % 2 == 0 ? -0.125 : 0.375, i == 0 ? -0.375 : i == 1 ? -0.125 : i == 2 ? 0.375 : 0.125);
        sum += look(pixel + shift, axisOfTurn, radians, in) / 4.0;
    }
    return sum.a > 0.0 ? float4(sum.rgb / sum.a, sum.a) : float4(0.0);
}
