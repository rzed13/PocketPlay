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
    float padding;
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
    float2 uv = p.uvRect.xy + in.uv * p.uvRect.zw;
    float3 c = current.sample(nearest, uv).rgb;
    if (p.ghosting > 0) {
        c = mix(c, previous.sample(nearest, uv).rgb, p.ghosting);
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
    return float4(saturate(c), 1.0);
}
