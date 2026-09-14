// Geometry shared by the backdrop-effect compositing passes (:KBlur() / :Acrylic()).
// The blurred backdrop is clipped by the exact same SDF the regular rect / circle / BA
// shaders use, so radii, Shape, Outline, Angles, Rotation and Skew all behave the same.
//
// Adapted from Mantle (https://github.com/darkfated/mantle, commit 815d08f) acrylic/kawase
// compositing. MIT, Copyright (c) 2026 darkfated - full notice in src/rndx.lua
// (and THIRD_PARTY_NOTICES.md).

#ifndef __BACKDROP_HLSL__
#define __BACKDROP_HLSL__

#include "common_rounded.hlsl"

// The base pyramid level holds a stretched copy of the whole current render target, so the
// composite maps target pixels straight onto it: uv = i.pos * (1 / target w, 1 / target h).
// $c0.xy is free in these passes ($c0.yz only carries shadow offsets, and Shadow() is
// rejected for KBlur/Acrylic).
#define TARGET_TEXEL_SIZE Constants0.xy

float3 backdrop_sample(PS_INPUT i)
{
    return tex2D(TexBase, i.pos * TARGET_TEXEL_SIZE).rgb;
}

// Coverage of the shape, plus the OUTER sdf distance so the acrylic fresnel highlight follows
// skew / rotation / arc geometry exactly. Mirrors rndx_rounded_psxx.hlsl and rndx_ba_psxx.hlsl.
float backdrop_shape_alpha(PS_INPUT i, out float2 centered_pos, out float sdf_dist)
{
    float2 screen_pos = i.uv.xy * SIZE - PAD;
    float2 rect_half_size = SIZE * 0.5 - PAD;

    centered_pos = rotate_point(screen_pos - rect_half_size);

    float2 sdf_pos = centered_pos;
    float2 sdf_half_size = rect_half_size;

    if (has_flag(FLAG_SKEW))
    {
        // BA path: shear first, and shrink x so the shape stays inside the requested rect.
        // ponytail: distances are sheared-space, so AA/edge distance is slightly non-euclidean
        // on slanted edges (same caveat as rndx_ba_psxx.hlsl).
        float skew = START_ANGLE;
        sdf_pos = skew_point(centered_pos, skew);
        sdf_half_size = skew_half_size(rect_half_size, skew);
        sdf_dist = rounded_box_sdf(sdf_pos, sdf_half_size, RADIUS);
    }
    else
    {
        // arcs and per-corner radii only exist on the rounded path (same as the BA shader)
        sdf_dist = rounded_arc_sdf(centered_pos, sdf_half_size, RADIUS);
    }

    float alpha = blended_AA(sdf_dist, screen_pos);

    if (OUTLINE_THICKNESS >= 0.0)
    {
        float2 inner_half_size = max(sdf_half_size - OUTLINE_THICKNESS, 0.0);
        float4 inner_radius = max(RADIUS - OUTLINE_THICKNESS, 0.0);
        float inner_dist = rounded_box_sdf(sdf_pos, inner_half_size, inner_radius);
        alpha *= 1.0 - blended_AA(inner_dist, screen_pos);
    }

    return alpha;
}

#endif // __BACKDROP_HLSL__

/*
MIT License
Copyright (c) 2026 darkfated

Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
*/
