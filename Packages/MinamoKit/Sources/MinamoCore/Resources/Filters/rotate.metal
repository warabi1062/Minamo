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
//   The distance to the outline tells how far the line can go without touching anything, so it gets there in a few leaps.
//   Rounded edges follow from the same distance: near the front and back, the object gets thinner toward its outline.

// @depth 0
// @round 0
// @distance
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

// How far a point is from the surface of the object, at most. Negative inside
float gap(float3 point, float radius, Input in) {
    float2 over = float2(radius - in.distance(point.xy / in.size + 0.5), abs(point.z) - in.depth / 2.0 + radius);
    return min(max(over.x, over.y), 0.0) + length(max(over, 0.0)) - radius;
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

// A line of sight, and the part of it inside the box around the object
struct Sight {
    float3 from, along;
    float enter, leave;
    bool meetsFront;
};

Sight sight(float2 pixel, float3 axisOfTurn, float radians, Input in) {
    // x goes right, y down, and z away from the camera
    float away = max(in.size.x, in.size.y) * 1.2 / max(perspective, 0.01);
    Sight s;
    s.from = turned(float3(0.0, 0.0, -away), axisOfTurn, -radians);
    s.along = turned(normalize(float3(pixel, away)), axisOfTurn, -radians);
    s.along = select(s.along, float3(1e-6), abs(s.along) < 1e-6);

    float3 box = float3(in.size, max(in.depth, 0.02)) / 2.0;
    float3 a = (-box - s.from) / s.along, b = (box - s.from) / s.along;
    float3 nearest = min(a, b), farthest = max(a, b);
    s.enter = max(max(nearest.x, nearest.y), nearest.z);
    s.leave = min(min(farthest.x, farthest.y), farthest.z);
    s.meetsFront = nearest.z >= max(nearest.x, nearest.y);
    return s;
}

// Goes along the line until the surface is closer than `near`, and returns how far that is. Negative if it never is
float reach(Sight s, float start, float near, float radius, Input in) {
    float here = start, free = 0.0;
    for (int i = 0; i < 128; i++) {
        if (here > s.leave) { return -1.0; }
        free = gap(s.from + s.along * here, radius, in);
        // The shortest step may have gone a little too far
        if (free < near) { return max(here + min(free, 0.0), start); }
        here += max(free, 0.75);
    }
    // Still going along a surface that is almost parallel to the line
    return free < 2.0 ? here : -1.0;
}

// Premultiplied color seen along one line of sight
float4 look(float2 pixel, float start, float radius, float3 axisOfTurn, float radians, Input in) {
    Sight s = sight(pixel, axisOfTurn, radians, in);
    if (s.enter >= s.leave) { return float4(0.0); }

    float4 result = float4(0.0);
    if (s.meetsFront && radius <= 0.0) {
        // The flat front or back keeps the opacity of the image
        float4 c = in.source((s.from + s.along * s.enter).xy / in.size + 0.5);
        result = float4(c.rgb * c.a, c.a);
        if (result.a > 0.99) { return result; }
    }
    if (in.depth <= 0.0) { return result; }

    float here = reach(s, max(s.enter, start), 0.05, radius, in);
    if (here < 0.0) { return result; }
    float3 color = surface(s.from + s.along * here, s.along.xy, radius, axisOfTurn, radians, in);
    return result + float4(color, 1.0) * (1.0 - result.a);
}

float4 filter(float2 uv, Input in) {
    float radians = (angle + fract(in.time * speed) * 360.0) * 0.0174533;
    float direction = axis * 0.0174533, lean = tilt * 0.0174533;
    float3 axisOfTurn = float3(sin(direction) * cos(lean), cos(direction) * cos(lean), sin(lean));

    float2 pixel = (uv - 0.5) * in.size;
    float radius = min(in.round, in.depth / 2.0), start = 0.0;
    if (in.depth > 0.0) {
        // Most of the image is usually empty. One line tells whether any of the four could meet something, and from where on
        Sight s = sight(pixel, axisOfTurn, radians, in);
        s.enter -= 2.0;
        s.leave += 2.0;
        start = reach(s, s.enter, 1.5, radius, in);
        if (start < 0.0) { return float4(0.0); }
    }

    // Look through four points in each pixel for smooth edges
    float4 sum = float4(0.0);
    for (int i = 0; i < 4; i++) {
        float2 shift = float2(i % 2 == 0 ? -0.125 : 0.375, i == 0 ? -0.375 : i == 1 ? -0.125 : i == 2 ? 0.375 : 0.125);
        sum += look(pixel + shift, start, radius, axisOfTurn, radians, in) / 4.0;
    }
    return sum.a > 0.0 ? float4(sum.rgb / sum.a, sum.a) : float4(0.0);
}
