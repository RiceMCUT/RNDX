#!/usr/bin/env python3
# Sanity check for the parallelogram SDF used in rndx_ba_psxx.hlsl.
# Mirrors the shader math; fails if classification/footprint is wrong.
import math

def rounded_box_sdf(px, py, bx, by, r):
    qx, qy = abs(px) - bx + r, abs(py) - by + r
    qcx, qcy = max(qx, 0.0), max(qy, 0.0)
    return min(max(qx, qy), 0.0) + math.hypot(qcx, qcy) - r

def ba_sdf(px, py, w, h, skew, r):
    hw, hh = w / 2, h / 2
    cx, cy = px - hw, py - hh
    sx, sy = cx + skew * cy, cy
    ehw = max(hw - abs(skew) * hh, 0.0)
    return rounded_box_sdf(sx, sy, ehw, hh, r)

def inside(px, py, w, h, skew, r):
    return ba_sdf(px, py, w, h, skew, r) < 0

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

print("ba sdf checks passed")
