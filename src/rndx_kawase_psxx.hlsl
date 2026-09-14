// Final Kawase composite: SDF-clipped blurred backdrop, one pass.
// RGB stays straight (not premultiplied), final opacity is the shape coverage times the
// surface draw color alpha - which :Alpha() drives. So :Alpha() is honoured here, and the
// intermediate down/up passes stay opaque and independent of it.
//
// Adapted from Mantle (https://github.com/darkfated/mantle, commit 815d08f)
// mantle_kawase_psxx.hlsl (which returned coverage only and dropped the color alpha).
// MIT, Copyright (c) 2026 darkfated - full notice in src/rndx.lua (and THIRD_PARTY_NOTICES.md).

#include "backdrop.hlsl"

float4 main(PS_INPUT i) : COLOR
{
    float2 centered_pos;
    float sdf_dist;
    float alpha = backdrop_shape_alpha(i, centered_pos, sdf_dist);

    if (alpha <= 0.0)
        discard;

    float3 col = backdrop_sample(i);

    return float4(col, alpha * i.color.a);
}

/*
MIT License
Copyright (c) 2026 darkfated

Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
*/
