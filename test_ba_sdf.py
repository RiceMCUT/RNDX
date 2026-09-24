#!/usr/bin/env python3
# Sanity check for the parallelogram SDF used in rndx_ba_psxx.hlsl.
# Mirrors the shader math; fails if classification/footprint is wrong.
import math

def rounded_box_sdf(px, py, bx, by, r):
    qx, qy = abs(px) - bx + r, abs(py) - by + r
    qcx, qcy = max(qx, 0.0), max(qy, 0.0)
    return min(max(qx, qy), 0.0) + math.hypot(qcx, qcy) - r

def skew_box_point(px, py, w, h, skew, flat_left, flat_right):
    """Mirrors skew_box_point() in common_rounded.hlsl."""
    hw, hh = w / 2, h / 2

    if flat_left and flat_right:
        return px, py  # both edges vertical: plain box

    reach = min(abs(skew) * hh, hw)
    full = 2 * hw

    if flat_left:
        denom = max(full - reach - skew * py, 1e-3)
        return -hw + (px + hw) * full / denom, py

    if flat_right:
        denom = max(full - reach + skew * py, 1e-3)
        return hw - (hw - px) * full / denom, py

    return px + skew * py, py


def skew_box_half_size(w, h, skew, flat_left, flat_right):
    """Mirrors skew_box_half_size() in common_rounded.hlsl."""
    hw, hh = w / 2, h / 2

    if flat_left or flat_right:
        return hw, hh

    return max(hw - abs(skew) * hh, 0.0), hh


def ba_sdf(px, py, w, h, skew, r, flat_left=False, flat_right=False):
    hw, hh = w / 2, h / 2
    cx, cy = px - hw, py - hh
    bx, by = skew_box_point(cx, cy, w, h, skew, flat_left, flat_right)
    ehw, ehh = skew_box_half_size(w, h, skew, flat_left, flat_right)

    return rounded_box_sdf(bx, by, ehw, ehh, r)


def inside(px, py, w, h, skew, r, flat_left=False, flat_right=False):
    return ba_sdf(px, py, w, h, skew, r, flat_left, flat_right) < 0

W, H, SKEW, R = 200.0, 50.0, 0.4, 6.0

# 1. skew=0 degenerates to a rounded box
assert abs(ba_sdf(120, 10, W, H, 0.0, R) - rounded_box_sdf(20, -15, 100, 25, R)) < 1e-9

# 2. shape stays inside the requested footprint
assert all(not inside(-0.5, y, W, H, SKEW, R) for y in range(0, int(H) + 1, 5))
assert all(not inside(W + 0.5, y, W, H, SKEW, R) for y in range(0, int(H) + 1, 5))
assert all(not inside(x, -0.5, W, H, SKEW, R) for x in range(0, int(W) + 1, 5))
assert all(not inside(x, H + 0.5, W, H, SKEW, R) for x in range(0, int(W) + 1, 5))

# 3. slant direction: bottom edge reaches further left than the top edge (skew > 0)
def left_edge(y):
    for ix in range(int(W) + 1):
        if inside(ix, y, W, H, SKEW, R):
            return ix
    return None
top, bottom = left_edge(2), left_edge(int(H) - 2)
assert top is not None and bottom is not None
# 3. slant direction: positive skew leans the top edge right ("/")
assert top > bottom, f"expected top edge right of bottom edge, got bottom={bottom} top={top}"
# expected offset ~= skew * H = 20px
assert abs((top - bottom) - SKEW * H) < 3, f"slant offset {top - bottom}, expected ~{SKEW * H}"

# 4. corners are rounded: the extreme bounding-box corner is outside,
#    while the middle of the slanted edge (x=15 at half height) is inside
assert not inside(bottom - 1, int(H) - 1, W, H, SKEW, R)
assert inside(15, H / 2, W, H, SKEW, R)

# 5. center is always inside
assert inside(W / 2, H / 2, W, H, SKEW, R)

# 6. negative skew mirrors the slant
def left_edge_n(y):
    for ix in range(int(W) + 1):
        if inside(ix, y, W, H, -SKEW, R):
            return ix
tn, bn = left_edge_n(2), left_edge_n(int(H) - 2)
assert tn < bn, "negative skew should slant the other way"

def edge(y, left=True, **kw):
    rng = range(int(W) + 1) if left else range(int(W), -1, -1)
    for ix in rng:
        if inside(ix, y, W, H, SKEW, R, **kw):
            return ix

    return None


# 7. one edge vertical: the flat edge stays straight over the full height
for kw, flat_left in (({"flat_left": True}, True), ({"flat_right": True}, False)):
    for values in ((SKEW, kw), (-SKEW, kw)):
        k, flags = values
        xs = [edge(y, flat_left, **flags) for y in (2, int(H) / 2, int(H) - 2)]
        assert all(x is not None for x in xs), f"flat edge missing: {k} {flags}"
        assert max(xs) - min(xs) <= 1, f"flat edge is not vertical: {xs} for {k} {flags}"
        for y in range(0, int(H) + 1, 5):
            for x in (-0.5, W + 0.5):
                assert not inside(x, y, W, H, k, R, **flags), f"escapes the rect at {x},{y}"

    # 8. the slanted edge keeps the parallelogram's line and its run
    slant_left = not flat_left
    top = edge(2, slant_left, **kw)
    bottom = edge(int(H) - 2, slant_left, **kw)
    assert abs(abs(top - bottom) - SKEW * (H - 4)) < 3, f"slant run {top - bottom}"

    # 9. corners stay rounded on the flat edge: the bbox corner is outside, the row below is in
    corner_x = 0 if flat_left else int(W) - 1
    assert not inside(corner_x, 0, W, H, SKEW, R, **kw), "bbox corner should be outside"
    assert inside(W / 2, H / 2, W, H, SKEW, R, **kw)

# 10. both edges flat degenerates to the plain rounded box
assert abs(ba_sdf(120, 10, W, H, SKEW, R, True, True)
           - rounded_box_sdf(20, -15, 100, 25, R)) < 1e-9

# 11. degenerate skew (|k|*h/2 >= w/2, the shader's reach clamp): the box collapses in x, so the
#     surviving line may leave the rect. On screen the draw quad clips that; what must hold here is
#     that the guarded denominators stay finite instead of producing inf/nan.
for k in (4.0, -4.0, 8.0, -8.0):
    for flags in ({}, {"flat_left": True}, {"flat_right": True}):
        for y in range(0, int(H) + 1, 5):
            for x in (0, int(W / 2), int(W)):
                d = ba_sdf(x, y, W, H, k, R, **flags)
                assert math.isfinite(d), f"non-finite sdf at {x},{y} k={k} {flags}"

# 12. a strong but still non-degenerate skew keeps the containment invariant on both variants
for k in (1.9, -1.9):
    for flags in ({"flat_left": True}, {"flat_right": True}):
        for y in range(0, int(H) + 1, 5):
            for x in (-0.5, W + 0.5):
                assert not inside(x, y, W, H, k, R, **flags), f"escapes the rect at {x},{y} k={k}"

# 13. the slanted edge must sit on the parallelogram's line, not merely run at the right slope:
#     at half height it crosses hx - reach (right edge) / reach - hx (left edge)
reach = min(abs(SKEW) * H / 2, W / 2)
assert abs(edge(int(H) / 2, left=False, flat_left=True) - (W - reach)) <= 2, "flat-left slant line"
assert abs(edge(int(H) / 2, left=True, flat_right=True) - reach) <= 2, "flat-right slant line"

print("ba sdf checks passed")
