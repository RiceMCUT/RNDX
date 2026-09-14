// Dual Kawase upsample: 8 taps, four axis taps (weight 1) at twice the offset and four
// diagonal taps (weight 2), normalized by 12. A constant input stays constant.
//
// Adapted from Mantle (https://github.com/darkfated/mantle, commit 815d08f)
// mantle_kawase_up_psxx.hlsl. MIT, Copyright (c) 2026 darkfated - full notice in
// src/rndx.lua (and THIRD_PARTY_NOTICES.md).

#include "common.hlsl"

float4 main(PS_INPUT i) : COLOR
{
    float2 halfpixel = TexBaseSize * 0.5;
    float2 off = halfpixel * Constants0.x;

    float3 sum = tex2D(TexBase, i.uv + float2(-off.x * 2.0, 0.0)).rgb;
    sum += tex2D(TexBase, i.uv + float2(0.0, -off.y * 2.0)).rgb;
    sum += tex2D(TexBase, i.uv + float2(off.x * 2.0, 0.0)).rgb;
    sum += tex2D(TexBase, i.uv + float2(0.0, off.y * 2.0)).rgb;

    sum += tex2D(TexBase, i.uv + float2(-off.x, -off.y)).rgb * 2.0;
    sum += tex2D(TexBase, i.uv + float2(off.x, -off.y)).rgb * 2.0;
    sum += tex2D(TexBase, i.uv + float2(-off.x, off.y)).rgb * 2.0;
    sum += tex2D(TexBase, i.uv + float2(off.x, off.y)).rgb * 2.0;

    // opaque: intermediate levels never inherit the final :Alpha()
    return float4(sum / 12.0, 1.0);
}

/*
MIT License
Copyright (c) 2026 darkfated

Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
*/
