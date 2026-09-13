// Blue Archive style slanted parallelogram with rounded corners.
// Reuses the rounded-box constants; the arc START_ANGLE slot (g_viewProjMatrix[2].w)
// carries SKEW instead, parallelograms don't do arcs.
// SKEW is a ratio: the box is sheared by SKEW * y in x.
#include "common_rounded.hlsl"

#define SKEW g_viewProjMatrix[2].w

float4 main(PS_INPUT i) : COLOR
{
    float2 screen_pos = i.uv.xy * SIZE - PAD;
    float2 rect_half_size = SIZE * 0.5 - PAD;

    float2 centered_pos = screen_pos - rect_half_size;
    centered_pos = rotate_point(centered_pos);

    // sheared space: x' = x + skew * y turns a box into a parallelogram
    // (screen y points down, so positive skew leans the top edge right, "/")
    // ponytail: distance is evaluated in sheared space, so AA/radii are slightly
    // non-euclidean on slanted edges; imperceptible for ui skews, exact SDF if ever needed
    float2 sheared = skew_point(centered_pos, SKEW);

    // shrink the box in x so the slanted shape stays inside the requested rect
    float2 half_size = skew_half_size(rect_half_size, SKEW);

    float dist_outer = rounded_box_sdf(sheared, half_size, RADIUS);
    float alpha = blended_AA(dist_outer, screen_pos);

    if (OUTLINE_THICKNESS >= 0.0)
    {
        float2 inner_half_size = max(half_size - OUTLINE_THICKNESS, 0.0);
        float4 inner_radius = max(RADIUS - OUTLINE_THICKNESS, 0.0);
        float dist_inner = rounded_box_sdf(sheared, inner_half_size, inner_radius);
        alpha *= 1.0 - blended_AA(dist_inner, screen_pos);
    }

    if (alpha <= 0.0f)
        discard;

    float4 rect_color;
    if (has_flag(FLAG_USE_TEXTURE))
    {
        // unskewed uv so the texture isn't sheared with the shape
        float2 tex_uv = screen_pos / (SIZE - 2.0 * PAD);
        rect_color = tex2D(TexBase, tex_uv) * i.color;
    }
    else
    {
        rect_color = i.color;
    }

    return float4(rect_color.rgb, rect_color.a * alpha);
}
