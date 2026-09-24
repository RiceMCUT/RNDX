#!/usr/bin/env python3
# Sanity checks for the staged Kawase / acrylic backdrop shaders.
# Parses the kernels out of the real HLSL and verifies tap counts, weights and
# normalization, then checks the Lua<->shader flag contract and the alpha/skew contracts.
# Fails if a kernel stops being normalized or an option stops being reachable.
import math
import re

SRC = "src/"


def slurp(path):
    with open(SRC + path, "r", encoding="utf-8") as f:
        return f.read()


TAP = re.compile(r"tex2D\(TexBase,\s*(i\.uv(?:\s*\+\s*float2\([^)]*\))?)\)(?:\.rgb)?(?:\s*\*\s*([0-9.]+))?")
OFFSET = re.compile(r"^(-?)(?:off\.([xy])(?:\s*\*\s*([0-9.]+))?|0\.0)$")


def parse_kernel(text):
    """Return (taps, divisor) where taps is a list of (coefficient_x, coefficient_y, weight)."""
    taps = []
    for offset, weight in TAP.findall(text):
        offset = offset.strip()
        if offset == "i.uv":
            taps.append((0.0, 0.0, float(weight or 1.0)))
            continue
        m = re.match(r"i\.uv \+ float2\(([^,]+),\s*([^)]+)\)$", offset)
        assert m, "unparsable tap offset: " + offset
        axis = []
        for component in m.groups():
            component = component.strip()
            hit = OFFSET.match(component)
            assert hit, "unparsable tap component: " + component
            sign, name, scale = hit.groups()
            if name is None:  # 0.0
                axis.append(0.0)
                continue
            assert name in ("x", "y"), "tap component mixes axes: " + component
            assert (name == "x") == (len(axis) == 0), "tap component is on the wrong axis: " + component
            factor = -1.0 if sign == "-" else 1.0
            axis.append(factor if scale is None else factor * float(scale))
        taps.append((axis[0], axis[1], float(weight or 1.0)))

    divisor = float(re.search(r"sum / ([0-9.]+)", text).group(1))
    return taps, divisor


def symmetric(taps):
    keys = {(x, y, w) for x, y, w in taps}
    return all(((-x, -y, w) in keys) for x, y, w in taps)


down_taps, down_div = parse_kernel(slurp("rndx_kawase_down_psxx.hlsl"))
up_taps, up_div = parse_kernel(slurp("rndx_kawase_up_psxx.hlsl"))

# 1. down: 5 taps, center 4 + four unit diagonals, normalized by 8
assert len(down_taps) == 5, down_taps
assert down_div == 8.0
assert sum(w for _, _, w in down_taps) == down_div, "down kernel is not normalized"
assert sorted(w for _, _, w in down_taps) == [1.0, 1.0, 1.0, 1.0, 4.0]
assert (0.0, 0.0, 4.0) in down_taps
assert all(abs(x) == abs(y) == 1.0 for x, y, _ in down_taps if (x, y) != (0.0, 0.0))
assert symmetric(down_taps)

# 2. up: 8 taps, four axis taps (weight 1, offset 2) + four diagonals (weight 2), normalized by 12
assert len(up_taps) == 8, up_taps
assert up_div == 12.0
assert sum(w for _, _, w in up_taps) == up_div, "up kernel is not normalized"
assert sorted(w for _, _, w in up_taps) == [1.0, 1.0, 1.0, 1.0, 2.0, 2.0, 2.0, 2.0]
axis = [(x, y) for x, y, w in up_taps if w == 1.0]
diag = [(x, y) for x, y, w in up_taps if w == 2.0]
assert sorted(axis) == [(-2.0, 0.0), (0.0, -2.0), (0.0, 2.0), (2.0, 0.0)], axis
assert sorted(diag) == [(-1.0, -1.0), (-1.0, 1.0), (1.0, -1.0), (1.0, 1.0)], diag
assert symmetric(up_taps)

# 3. both kernels preserve a constant input: sum(weights) / divisor == 1
def blur_constant(taps, divisor, value=(0.25, 0.5, 0.75)):
    out = tuple(sum(w * value[c] for _, _, w in taps) / divisor for c in range(3))
    return out


for taps, divisor in ((down_taps, down_div), (up_taps, up_div)):
    assert all(math.isclose(a, b, rel_tol=0, abs_tol=1e-12)
               for a, b in zip(blur_constant(taps, divisor), (0.25, 0.5, 0.75)))

# 4. the offset multiplier is the radius ($c0.x) and the intermediates stay opaque
for path, divisor in (("rndx_kawase_down_psxx.hlsl", 8), ("rndx_kawase_up_psxx.hlsl", 12)):
    text = slurp(path)
    assert "float2 halfpixel = TexBaseSize * 0.5;" in text
    assert "float2 off = halfpixel * Constants0.x;" in text
    assert f"float4(sum / {divisor}.0, 1.0)" in text, "intermediate alpha must stay 1.0"

# 5. the x and y offsets use their own texel size (aspect ratio is not distorted)
up = slurp("rndx_kawase_up_psxx.hlsl")
assert "float2(0.0, off.y * 2.0)" in up and "float2(off.x * 2.0, 0.0)" in up

# 6. acrylic flag bits are distinct powers of two that cannot collide with FLAG_USE_TEXTURE/FLAG_SKEW
acrylic = slurp("rndx_acrylic_psxx.hlsl")
bits = {name: int(value) for name, value in
        re.findall(r"#define (FLAG_ACRYLIC_\w+) ([0-9]+)\.0", acrylic)}
assert len(bits) == 4, bits
assert len(set(bits.values())) == 4
assert all(v >= 64 and (v & (v - 1)) == 0 for v in bits.values()), bits
assert not any(v & 0b101 for v in bits.values()), "acrylic flags collide with FLAG_USE_TEXTURE/FLAG_SKEW"

lua = slurp("rndx.lua")
lua_bits = {name: int(value) for name, value in
            re.findall(r"if (ACRYLIC_\w+) then flags_f = flags_f \+ ([0-9]+)", lua)}
assert sorted(lua_bits.values()) == sorted(bits.values()), (lua_bits, bits)
for name, value in lua_bits.items():
    assert bits["FLAG_" + name] == value, (name, value)

# 7. constant slots: the composite reads the target texel size and the acrylic options
kawase = slurp("rndx_kawase_psxx.hlsl")
backdrop = slurp("backdrop.hlsl")
assert "#define TARGET_TEXEL_SIZE Constants0.xy" in backdrop
assert "#define FRESNEL_WIDTH BLUR_INTENSITY" in acrylic
assert "#define NOISE_INTENSITY Constants0.z" in acrylic
assert "#define NOISE_SCALE Constants0.w" in acrylic
assert "#define BURN_COLOR Constants1" in acrylic
assert "#define TINT_COLOR Constants2" in acrylic
assert "#define FRESNEL_COLOR Constants3" in acrylic

# 8. alpha contract: straight rgb, coverage * color alpha, no premultiply, KBlur honors :Alpha()
assert "return float4(col, alpha * i.color.a);" in acrylic
assert "col * i.color.a" not in acrylic, "acrylic double-multiplies alpha"
assert "return float4(col, alpha * i.color.a);" in kawase, "KBlur must honor the color alpha"
assert "rounded_alpha * fade" not in kawase

# 9. fresnel follows the same sdf as the alpha mask, skew and arcs included
assert "float inward = max(-sdf_dist, 0.0);" in acrylic
assert "exp(-inward * FRESNEL_WIDTH)" in acrylic
assert "has_flag(FLAG_SKEW)" in backdrop
assert "skew_box_point(centered_pos, rect_half_size, skew)" in backdrop
assert "skew_box_half_size(rect_half_size, skew)" in backdrop
assert "sdf_dist = rounded_box_sdf(sdf_pos, sdf_half_size, RADIUS);" in backdrop
assert "sdf_dist = rounded_arc_sdf(centered_pos, sdf_half_size, RADIUS);" in backdrop

# 10. adapted files carry the Mantle attribution and point at the full notice
for path in ("backdrop.hlsl", "rndx_kawase_psxx.hlsl", "rndx_kawase_down_psxx.hlsl",
             "rndx_kawase_up_psxx.hlsl", "rndx_acrylic_psxx.hlsl"):
    text = slurp(path)
    assert "https://github.com/darkfated/mantle" in text, path
    assert "815d08f" in text, path
    assert "Copyright (c) 2026 darkfated" in text, path
    assert "src/rndx.lua" in text, path

assert "MIT License\n\nCopyright (c) 2026 darkfated" in lua
assert "Copyright (c) 2025 Srlion" in lua

# Full MIT text must accompany individually copied shaders and standalone Lua too.
with open("THIRD_PARTY_NOTICES.md", encoding="utf-8") as f:
    notice = re.search(r"```text\n(.*?)```", f.read(), re.S).group(1)
notice = " ".join(notice.split())
for path in ("rndx.lua", "backdrop.hlsl", "rndx_kawase_psxx.hlsl",
             "rndx_kawase_down_psxx.hlsl", "rndx_kawase_up_psxx.hlsl", "rndx_acrylic_psxx.hlsl"):
    assert notice in " ".join(slurp(path).split()), f"incomplete MIT notice: {path}"

# 11. one-sided skew: the side bits are 8/16 in the shader and in the Lua flag plumbing
common = slurp("common_rounded.hlsl")
assert "#define FLAG_SKEW_NO_LEFT 8.0" in common
assert "#define FLAG_SKEW_NO_RIGHT 16.0" in common
assert "float2 skew_box_half_size(float2 rect_half_size, float skew)" in common
assert "float2 skew_box_point(float2 p, float2 rect_half_size, float skew)" in common
for name, value, public in (("SKEW_FLAT_LEFT", 8, "RNDX.SKEW_NO_LEFT"), ("SKEW_FLAT_RIGHT", 16, "RNDX.SKEW_NO_RIGHT")):
    assert f"if {name} then flags_f = flags_f + {value} end" in lua, name
    assert f"{public} = " in lua, public

# The geometry test mirrors this function, so pin its three exits in order: dropping the plain
# shear (or turning the second branch into an else) silently breaks every non-flat :Skew().
body = common[common.index("float2 skew_box_point("):]
body = body[:body.index("\n}")]
position = -1
for marker in (
    "if (has_flag(FLAG_SKEW_NO_LEFT) && has_flag(FLAG_SKEW_NO_RIGHT))",
    "return p;",
    "if (has_flag(FLAG_SKEW_NO_LEFT))",
    "if (has_flag(FLAG_SKEW_NO_RIGHT))",
    "return skew_point(p, skew);",
):
    position = body.find(marker, position + 1)
    assert position >= 0, f"skew_box_point lost this exit, in this order: {marker}"
assert "float2 box_pos = skew_box_point(centered_pos, rect_half_size, SKEW);" in slurp("rndx_ba_psxx.hlsl")
print("one-sided skew checks passed (shader bits, exits, lua flags, no-shear fallback)")
print("backdrop shader checks passed (normalized kawase kernels, option slots, alpha, skew, notices)")
