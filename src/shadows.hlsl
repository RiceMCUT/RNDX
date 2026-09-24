// Based on https://madebyevan.com/shaders/fast-rounded-rectangle-shadows/

#ifndef __SHADOWS_HLSL__
#define __SHADOWS_HLSL__

#include "common_rounded.hlsl"

#define SHADOW_SIGMA g_viewProjMatrix[2].y // aliases AA (shadows don't AA)
#define SHADOW_SPREAD g_viewProjMatrix[3].z
#define SHADOW_OX Constants0.y
#define SHADOW_OY Constants0.z

float2 erf2(float2 x)
{
    float2 s = sign(x), a = abs(x);
    x = 1.0 + (0.278393 + (0.230389 + 0.078108 * (a * a)) * a) * a;
    x *= x;
    return s - s / (x * x);
}

float gaussian(float x, float sigma)
{
    return 0.39894228 / sigma * exp(-(x * x) / (2.0 * sigma * sigma));
}

float rounded_shadow_x(float x, float y, float sigma, float corner, float2 half_size)
{
    float delta = min(half_size.y - corner - abs(y), 0.0);
    float curved = half_size.x - corner + sqrt(max(0.0, corner * corner - delta * delta));
    float2 integral = 0.5 + 0.5 * erf2((x + float2(-curved, curved)) * (0.70710678 / sigma));
    return integral.y - integral.x;
}

float pick_corner_radius(float2 p, float4 r)
{
    float2 quadrant = step(0.0, p);
    return lerp(
        lerp(r.w, r.x, quadrant.y),
        lerp(r.z, r.y, quadrant.y),
        quadrant.x);
}

float grow_radius(float r, float s)
{
    if (r <= 0.0)
        return 0.0;
    if (s <= 0.0 || r >= s)
        return max(r + s, 0.0);
    float t = r / s - 1.0;
    return r + s * (1.0 + t * t * t);
}

float rounded_shadow(float2 p, float2 half_size, float4 radius, float sigma, float skew)
{
    float corner = min(pick_corner_radius(skew_point(p, skew), radius), min(half_size.x, half_size.y));

    float low = p.y - half_size.y;
    float high = p.y + half_size.y;
    float start = clamp(-3.0 * sigma, low, high);
    float end = clamp(3.0 * sigma, low, high);

    float step = (end - start) / 4.0;
    float y = start + step * 0.5;
    float value = 0.0;

    [unroll]
    for (int i = 0; i < 4; i++)
    {
        // Shear each sampled row, not the Gaussian kernel: blur stays isotropic.
        float sample_x = p.x + skew * (p.y - y);
        value += rounded_shadow_x(sample_x, p.y - y, sigma, corner, half_size) * gaussian(y, sigma) * step;
        y += step;
    }

    return value;
}

float calculate_shadow(PS_INPUT i)
{
    float2 screen_pos = i.uv * SIZE;
    float2 p = rotate_point(screen_pos - SIZE * 0.5);

    float sigma = max(SHADOW_SIGMA, 0.0001);
    float s = SHADOW_SPREAD;

    float skew = has_flag(FLAG_SKEW) ? START_ANGLE : 0.0;
    bool skewed = skew != 0.0;
    float2 box_half = max(SIZE * 0.5 - PAD, 0.0);
    float2 elem_half = max(box_half - s, 0.0);
    if (skewed)
    {
        if (has_flag(FLAG_SKEW_NO_LEFT) || has_flag(FLAG_SKEW_NO_RIGHT))
        {
            // One edge stays vertical: the fan map turns the trapezoid back into the rect box, so
            // the row math below runs on that box (the blur's x extent stays off by the fan's
            // scale, which is what keeps this cheap). skew is zeroed but `skewed` stays true, so
            // the cutout below keeps using the per-corner radii like a two-sided skew does.
            p = skew_box_point(p, box_half, skew);
            skew = 0.0;
        }
        else
        {
            // Fit the original shape first, then spread. The cutout never grows.
            elem_half = skew_half_size(elem_half, skew);
            box_half = max(elem_half + s, 0.0);
        }
    }

    float4 grown_radius = float4(
        grow_radius(RADIUS.x, s), grow_radius(RADIUS.y, s),
        grow_radius(RADIUS.z, s), grow_radius(RADIUS.w, s));

    float shadow = rounded_shadow(p, box_half, grown_radius, sigma, skew);

    // outlined shadows: subtract the blurred inner box -> soft ring
    if (OUTLINE_THICKNESS >= 0)
    {
        float2 inner_half = max(box_half - OUTLINE_THICKNESS, 0.0);
        float4 inner_radius = max(grown_radius - OUTLINE_THICKNESS, 0.0);
        shadow -= rounded_shadow(p, inner_half, inner_radius, sigma, skew);
    }

    if (SWEEP_ANGLE >= 0.0)
    {
        float rel = fmod(atan2(p.y, p.x) - START_ANGLE + TWO_PI * 2.0, TWO_PI);

        float angular_dist;
        if (rel <= SWEEP_ANGLE)
            angular_dist = -min(rel, SWEEP_ANGLE - rel) * length(p);
        else
            angular_dist = min(TWO_PI - rel, rel - SWEEP_ANGLE) * length(p);

        shadow *= 0.5 - 0.5 * erf2(float2(angular_dist, 0) * (0.70710678 / sigma)).x;
    }

    float2 elem_p = p + rotate_point(float2(SHADOW_OX, SHADOW_OY));
    float4 elem_r = min(RADIUS, min(elem_half.x, elem_half.y));

    float d;
    if (skewed)
        d = rounded_box_sdf(skew_point(elem_p, skew), elem_half, RADIUS);
    else
        d = rounded_arc_sdf(elem_p, elem_half, elem_r);
    shadow *= 1.0 - blended_AA(d + 1.0, screen_pos);

    return saturate(shadow);
}

#endif // __SHADOWS_HLSL__
