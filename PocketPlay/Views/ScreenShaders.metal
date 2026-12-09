// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

// Draws the game screen: nearest-neighbour scaling, plus the optional
// display effects from Settings › Display. Written for PocketPlay.

#include <metal_stdlib>
using namespace metal;

struct ScreenVertexOut {
    float4 position [[position]];
    float2 uv;
};

// Matches ScreenParams in MetalScreenView.swift.
struct ScreenParams {
    float2 sourceSize;   // game pixels
    float2 outputSize;   // drawable pixels
    int lcdGrid;         // 1 = draw gaps between game pixels
    int correction;      // 0 none, 1 colour handheld LCD, 2 advance handheld LCD
    float ghosting;      // share of the previous frame mixed in (LCD response)
    int smooth;          // 1 = blend between game pixels instead of keeping them square
    int scanlines;       // 1 = dark lines between the picture's rows, as on a CRT
    float crt;           // 1 = the CRT look: curved glass, phosphor mask, scanlines
    float2 pad1;
    float4 uvRect;       // the part of the frame drawn: origin, size (0...1)
};

vertex ScreenVertexOut screen_vertex(uint vid [[vertex_id]]) {
    const float2 positions[4] = { float2(-1, -1), float2(1, -1), float2(-1, 1), float2(1, 1) };
    const float2 uvs[4] = { float2(0, 1), float2(1, 1), float2(0, 0), float2(1, 0) };
    ScreenVertexOut out;
    out.position = float4(positions[vid], 0, 1);
    out.uv = uvs[vid];
    return out;
}

// Handheld LCDs show less saturated, darker colours than the values games
// write. Each curve linearises the colour, blends some of each channel into
// the others (the panel's colour filters overlap), then re-encodes it.
static float3 mix_channels(float3 c, float3 r, float3 g, float3 b) {
    return float3(dot(c, r), dot(c, g), dot(c, b));
}

static float3 correct_color_handheld(float3 c) {
    float3 lin = pow(c, 2.2);
    lin = mix_channels(lin, float3(0.80, 0.14, 0.06), float3(0.09, 0.74, 0.17), float3(0.07, 0.17, 0.76));
    return pow(saturate(lin), 1.0 / 2.2);
}

static float3 correct_advance_handheld(float3 c) {
    // This panel is darker, so games were drawn brighter to compensate.
    float3 lin = pow(c, 2.6);
    lin = mix_channels(lin, float3(0.78, 0.18, 0.04), float3(0.11, 0.71, 0.18), float3(0.07, 0.20, 0.73));
    return pow(saturate(lin * 0.95), 1.0 / 2.2);
}

fragment float4 screen_fragment(ScreenVertexOut in [[stage_in]],
                                texture2d<float> current [[texture(0)]],
                                texture2d<float> previous [[texture(1)]],
                                constant ScreenParams &p [[buffer(0)]]) {
    constexpr sampler nearest(filter::nearest, address::clamp_to_edge);
    constexpr sampler linear(filter::linear, address::clamp_to_edge);
    float2 local = in.uv;
    float edge = 1.0;
    if (p.crt > 0) {
        // Curved glass: points pushed outward the further they are from the middle.
        float2 d = local * 2.0 - 1.0;
        d *= 1.0 + 0.045 * dot(d, d);
        local = d * 0.5 + 0.5;
        if (any(local < 0.0) || any(local > 1.0)) return float4(0, 0, 0, 1);
        // Darker towards the rounded corners.
        float2 v = local * (1.0 - local);
        edge = saturate(pow(v.x * v.y * 18.0, 0.22));
    }
    float2 uv = p.uvRect.xy + local * p.uvRect.zw;
    float3 c;
    if (p.smooth != 0) {
        // Blended, but never with the other piece of the frame (the DS's other screen).
        float2 half_texel = 0.5 / p.sourceSize;
        float2 lo = p.uvRect.xy + half_texel, hi = p.uvRect.xy + p.uvRect.zw - half_texel;
        float2 suv = clamp(uv, lo, hi);
        c = current.sample(linear, suv).rgb;
        if (p.ghosting > 0) c = mix(c, previous.sample(linear, suv).rgb, p.ghosting);
    } else {
        c = current.sample(nearest, uv).rgb;
        if (p.ghosting > 0) c = mix(c, previous.sample(nearest, uv).rgb, p.ghosting);
    }
    if (p.correction == 1) {
        c = correct_color_handheld(c);
    } else if (p.correction == 2) {
        c = correct_advance_handheld(c);
    }
    if (p.lcdGrid != 0) {
        float scale = p.outputSize.x / p.sourceSize.x;   // screen pixels per game pixel
        float2 f = fract(uv * p.sourceSize);
        // About one screen pixel of gap, never more than a fifth of a game pixel.
        float gap = clamp(1.0 / scale, 0.02, 0.2);
        float2 inside = smoothstep(0.0, gap, f) * smoothstep(0.0, gap, 1.0 - f);
        float grid = mix(0.7, 1.0, inside.x * inside.y);
        // Fade the effect out when game pixels are too small to show it cleanly.
        grid = mix(1.0, grid, saturate((scale - 1.5) / 1.5));
        // A faint red/green/blue column structure once pixels are large.
        if (scale >= 4.0) {
            float third = f.x * 3.0;
            float3 mask = third < 1.0 ? float3(1.0, 0.92, 0.92)
                        : third < 2.0 ? float3(0.92, 1.0, 0.92)
                                      : float3(0.92, 0.92, 1.0);
            c *= mask * 1.06;
        }
        c *= grid;
    }
    if (p.crt > 0) {
        float rows = p.outputSize.y / p.sourceSize.y;
        float fy = fract(uv.y * p.sourceSize.y);
        // Bright in the middle of each row, dark between rows; brighter colours bloom wider.
        float luma = dot(c, float3(0.3, 0.59, 0.11));
        float width = mix(0.28, 0.45, luma);
        float beam = exp(-pow((fy - 0.5) / width, 2.0) * 2.0);
        c *= mix(1.0, mix(0.35, 1.0, beam), saturate((rows - 1.5) / 1.5));
        // A red/green/blue phosphor stripe for each column of screen pixels.
        uint column = uint(in.position.x) % 3;
        float3 mask = column == 0 ? float3(1.0, 0.75, 0.75) : column == 1 ? float3(0.75, 1.0, 0.75) : float3(0.75, 0.75, 1.0);
        c *= mask * 1.45 * edge;
    }
    if (p.scanlines != 0) {
        float rows = p.outputSize.y / p.sourceSize.y;   // screen pixels per game row
        float fy = fract(uv.y * p.sourceSize.y);
        // The lower part of each row darkened, softly, fading out when rows are too thin to show it.
        float line = 1.0 - 0.45 * smoothstep(0.5, 0.8, fy) * (1.0 - smoothstep(0.92, 1.0, fy) * 0.5);
        c *= mix(1.0, line, saturate((rows - 1.5) / 1.5));
    }
    return float4(saturate(c), 1.0);
}
