-- Run: luajit test_shadow_skew.lua (GMod API stubs; executes the real Lua builder).
bit = require("bit")
local draws, current = {}, nil
local function noop() end
local mat_methods = {
    SetTexture = noop,
    SetMatrix = function(self, _, matrix) self.matrix = matrix end,
    SetFloat = function(self, key, value) self[key] = value end,
    -- create_shader_mat caches the create-time mapping size; the engine always exposes both getters
    Width = function(self) return self.mapping_w or 32 end,
    Height = function(self) return self.mapping_h or 32 end,
}
function Matrix()
    return {SetUnpacked = function(self, ...) self.values = {...} end}
end
function CreateMaterial(_, _, opts)
    return setmetatable({shader = opts["$pixshader"]}, {__index = mat_methods})
end
local function capture(x, y, w, h)
    draws[#draws + 1] = {x = x, y = y, w = w, h = h, mat = current, m = current.matrix.values}
end
surface = {SetDrawColor = noop, SetMaterial = function(mat) current = mat end,
    DrawTexturedRect = capture, DrawTexturedRectUV = capture}
render = {CopyRenderTargetToTexture = noop, SetScissorRect = noop, PushRenderTarget = noop,
    PopRenderTarget = noop, GetRenderTarget = function() end}
cam = {Start2D = noop, End2D = noop}
function ScrW() return 1920 end
function ScrH() return 1080 end
util = {Base64Decode = function() return "test" end, KeyValuesToTable = function() return {} end}
file = {Write = noop}
game = {MountGMA = noop}
function GetRenderTargetEx() return {GetName = function() return "test_rt" end} end
function SysTime() return 0 end
function DisableClipping() return false end
function Color(r, g, b, a) return {r = r or 0, g = g or 0, b = b or 0, a = a or 255} end
function isstring(x) return type(x) == "string" end
function tobool(x) return not not x end
local R = assert(loadfile(arg[1] or "src/rndx.lua"))()
local function near(a, b) assert(math.abs(a - b) < 1e-7, a .. " ~= " .. b) end
local function rotate(x, y, a)
    return x * math.cos(a) - y * math.sin(a), x * math.sin(a) + y * math.cos(a)
end

-- Source contract: guard the shared shader plumbing exercised by the math below.
local f = assert(io.open("src/shadows.hlsl"))
local shader = f:read("*a")
f:close()
for _, text in ipairs({
    "has_flag(FLAG_SKEW) ? START_ANGLE : 0.0",
    "elem_half = skew_half_size(elem_half, skew)",
    "box_half = max(elem_half + s, 0.0)",
    "p.x + skew * (p.y - y)",
    "rounded_box_sdf(skew_point(elem_p, skew), elem_half, RADIUS)",
    "if (has_flag(FLAG_SKEW_NO_LEFT) || has_flag(FLAG_SKEW_NO_RIGHT))",
    "p = skew_box_point(p, box_half, skew);",
}) do assert(shader:find(text, 1, true), "missing shadow contract: " .. text) end

for _, k in ipairs({0, 0.4, -0.4, 1.5, -1.5}) do
    for _, spread in ipairs({-100, -8, 0, 12}) do
        for _, angle in ipairs({0, 30, 90, 145}) do
            draws = {}
            R.Rect(100, 200, 200, 50):Rad(6):Skew(k):Rotation(angle):Shadow(20, spread, 7, -5):Draw()
            assert(#draws == 1)
            local d, m = draws[1], draws[1].m
            assert(d.mat.shader:find("rndx_shadows_ps30", 1, true))
            near(m[14], k == 0 and 0 or 4) -- FLAGS, not the start-angle value, selects skew.
            near(m[15], k)
            near(m[4], -1)
            local base_x, base_y = math.max(100 - math.abs(k) * 25, 0), 25
            near(m[12], math.max(spread, -math.min(base_x, base_y)))
            near(d.x + d.w / 2, 207)
            near(d.y + d.h / 2, 220)
            near(m[2], d.w)
            near(m[6], d.h)

            -- Recover the ORIGINAL cutout before applying shear: spread/pad must cancel.
            local ex = (m[2] / 2 - m[16]) - m[12]
            local ey = (m[6] / 2 - m[16]) - m[12]
            near(math.max(ex - math.abs(k) * ey, 0), base_x)
            near(ey, base_y)
            local px, py = rotate(23 - 7, -11 + 5, m[8])
            local ox, oy = rotate(7, -5, m[8])
            local rx, ry = rotate(23, -11, m[8])
            near(px + ox + k * (py + oy), rx + k * ry)
            near(py + oy, ry)

            -- Rotated, spread parallelogram plus the 3-sigma kernel fits the actual quad.
            for _, sx in ipairs({-1, 1}) do
                for _, sy in ipairs({-1, 1}) do
                    local y = sy * math.max(base_y + m[12], 0)
                    local x = sx * math.max(base_x + m[12], 0) - k * y
                    x, y = rotate(x, y, -m[8])
                    assert(math.abs(x) + 3 * m[7] <= d.w / 2 + 1e-7)
                    assert(math.abs(y) + 3 * m[7] <= d.h / 2 + 1e-7)
                end
            end
        end
    end
end

-- Nonzero arc starts must NEVER be interpreted as skew; Circle resets prior state.
draws = {}
R.Circle(30, 40, 20):Angles(45, 150):Shadow(10):Draw()
near(draws[1].m[14], 0)
near(draws[1].m[15], math.rad(45))
near(draws[1].m[4], math.rad(105))
assert(R.Circle(0, 0, 1).Skew == nil)

-- Skewed shapes ignore arcs consistently, including the equal-angle early-return path.
draws = {}
R.Rect(0, 0, 200, 50):Skew(-0.4):Angles(10, 10):Shadow(20):Draw()
assert(#draws == 1)
near(draws[1].m[4], -1)

-- Backdrop-blurred shadows use the same skew constants in both blur passes.
draws = {}
R.Rect(0, 0, 200, 50):Skew(0.4):Shadow(20, 8):Blur():Draw()
assert(#draws == 3)
for _, d in ipairs(draws) do near(d.m[14], 4); near(d.m[15], 0.4) end
assert(draws[1].mat.shader:find("rndx_shadows_blur_ps30", 1, true))

-- Outlined sharp shadows preserve per-corner normalization and nonzero sigma.
draws = {}
R.Rect(0, 0, 200, 50):Radii(8, 4, 0, 2):Outline(3):Skew(-0.4):Shadow(0):Draw()
local m = draws[1].m
near(m[1], 0); near(m[5], 2); near(m[9], 4); near(m[13], 8)
near(m[3], 3); near(m[7], 0.0001); near(m[16], 1)

-- Normal draws/GetMaterial remain BA-shaped; the next rectangle resets skew and padding.
local mat = R.Rect(0, 0, 200, 50):Skew(0.4):GetMaterial()
assert(mat.shader:find("rndx_ba_ps30", 1, true))
mat = R.Rect(0, 0, 200, 50):GetMaterial()
near(mat.matrix.values[14], 0)
near(mat.matrix.values[15], 0)
near(mat.matrix.values[16], 0)
-- One-sided skew: the side flags ride along with FLAG_SKEW and reset with the next rect.
assert(R.SKEW_NO_LEFT ~= R.SKEW_NO_RIGHT)
for _, case in ipairs({
    {side = R.SKEW_NO_LEFT, flags = 4 + 8},
    {side = R.SKEW_NO_RIGHT, flags = 4 + 16},
    {side = R.SKEW_NO_LEFT + R.SKEW_NO_RIGHT, flags = 4 + 8 + 16},
}) do
    draws = {}
    R.Rect(0, 0, 200, 50):Rad(6):Skew(0.4, case.side):Shadow(20, 8):Draw()
    assert(#draws == 1)
    near(draws[1].m[14], case.flags)
    near(draws[1].m[15], 0.4)
end

-- :Flags() reaches the same state, and neither route leaks into the next draw.
draws = {}
R.Rect(0, 0, 200, 50):Skew(0.4):Flags(R.SKEW_NO_RIGHT):Draw()
near(draws[1].m[14], 4 + 16)
draws = {}
R.Rect(0, 0, 200, 50):Skew(0.4):Draw()
near(draws[1].m[14], 4)
draws = {}
R.Rect(0, 0, 200, 50):Flags(R.SKEW_NO_LEFT):Draw()
near(draws[1].m[14], 0) -- no skew: the side flags are inert

print("shadow skew checks passed (builder, flags, spread, rotation, offset, padding, arcs, blur)")
