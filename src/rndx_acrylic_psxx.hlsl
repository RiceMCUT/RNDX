// Acrylic composite: SDF-clipped blurred backdrop plus four independently toggled layers.
//
//   burn    col = lerp(col, saturate(col + burn_color - 1), burn_amount)     linear burn (darkening)
//   tint    col = lerp(col, col * tint_color, tint_amount)                    multiply
//   noise   col = lerp(col, value_noise(centered_pos * scale), n * intensity) value noise
//   fresnel col = lerp(col, fresnel_color, edge * amount)
//           edge = exp(-inward * fresnel_width), inward = how far the pixel is inside the
//           shape edge (faux 2D fresnel: an exponential edge highlight, no view vector)
//
// The fresnel uses the SAME outer sdf as the alpha mask (backdrop.hlsl), so the highlight
// follows radii / skew / rotation / arc geometry exactly.
//
// Alpha: rgb stays straight and is NOT multiplied by alpha (that would double-multiply with
// the surface's src-alpha blending); the final alpha is coverage * color alpha only.
//
// Adapted from Mantle (https://github.com/darkfated/mantle, commit 815d08f)
// mantle_acrylic_psxx.hlsl. MIT, Copyright (c) 2026 darkfated - full notice in src/rndx.lua
// (and THIRD_PARTY_NOTICES.md).

#include "backdrop.hlsl"

// matrix[2].z, shared with the legacy blur kernel slot (shadow draws use their own constants
// and are rejected for the backdrop effects, so the slot is free here)
#define FRESNEL_WIDTH BLUR_INTENSITY
// $c0.zw (shadow offset slots, free here)
#define NOISE_INTENSITY Constants0.z
#define NOISE_SCALE Constants0.w
#define BURN_COLOR Constants1
#define TINT_COLOR Constants2
#define FRESNEL_COLOR Constants3

#define FLAG_ACRYLIC_BURN 64.0
#define FLAG_ACRYLIC_TINT 128.0
#define FLAG_ACRYLIC_NOISE 256.0
#define FLAG_ACRYLIC_FRESNEL 512.0

float3 acrylic_burn(float3 base, float3 burn)
{
    return saturate(base + burn - 1.0);
}

float hash12(float2 p)
{
    float3 p3 = frac(float3(p.xyx) * 0.1031);
    p3 += dot(p3, p3.yzx + 33.33);
    return frac((p3.x + p3.y) * p3.z);
}

float value_noise(float2 p)
{
    float2 i = floor(p);
    float2 f = frac(p);
    f = f * f * (3.0 - 2.0 * f);

    float a = hash12(i);
    float b = hash12(i + float2(1.0, 0.0));
    float c = hash12(i + float2(0.0, 1.0));
    float d = hash12(i + float2(1.0, 1.0));

    return lerp(lerp(a, b, f.x), lerp(c, d, f.x), f.y);
}

float4 main(PS_INPUT i) : COLOR
{
    float2 centered_pos;
    float sdf_dist;
    float alpha = backdrop_shape_alpha(i, centered_pos, sdf_dist);

    if (alpha <= 0.0)
        discard;

    float3 col = backdrop_sample(i);

    if (has_flag(FLAG_ACRYLIC_BURN))
    {
        float3 burned = acrylic_burn(col, BURN_COLOR.rgb);
        col = lerp(col, burned, BURN_COLOR.a);
    }

    if (has_flag(FLAG_ACRYLIC_TINT))
    {
        col = lerp(col, col * TINT_COLOR.rgb, TINT_COLOR.a);
    }

    if (has_flag(FLAG_ACRYLIC_NOISE))
    {
        float n = value_noise(centered_pos * NOISE_SCALE);
        col = lerp(col, float3(n, n, n), n * NOISE_INTENSITY);
    }

    if (has_flag(FLAG_ACRYLIC_FRESNEL))
    {
        float inward = max(-sdf_dist, 0.0);
        float edge = exp(-inward * FRESNEL_WIDTH);
        col = lerp(col, FRESNEL_COLOR.rgb, edge * FRESNEL_COLOR.a);
    }

    return float4(col, alpha * i.color.a);
}

/*
MIT License
Copyright (c) 2026 darkfated

Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
*/
