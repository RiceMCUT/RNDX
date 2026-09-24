-- Run: luajit test_backdrop.lua [path-to-rndx.lua] (GMod API stubs; executes the real Lua builder).
-- Covers :KBlur() / :Blur() / the :Acrylic*() layers / :Alpha(): pass order and count, render
-- target reuse and dimensions, clamps and defaults, blur and layer selection, flags, clip
-- ordering, render state balance and the source contracts of the compositing shaders.
bit = require("bit")

local events, draws, rt_creations = {}, {}, {}
local current_mat, current_color, current_rt, current_push
local clipping = false

local function log(event) events[#events + 1] = event end
local function noop() end
local function copy(t)
    local out = {}
    if t then for k, v in pairs(t) do out[k] = v end end
    return out
end

-- A material's live mapping size follows $basetexture (what MAT:Width() reports), while the
-- engine's DrawTexturedRectUV half-texel correction keeps using the size the material had when
-- it was created. Model both, so reading the wrong one shows up as a geometry offset.
local CREATE_MAPPING_SIZE = 32 -- CreateMaterial placeholder ($basetexture "loveyoumom")
local mat_methods = {
    SetTexture = function(self, key, value)
        self.tex[key] = value
        if key == "$basetexture" and type(value) == "table" and value.Width then
            self.current_w, self.current_h = value:Width(), value:Height()
        end
    end,
    SetMatrix = function(self, _, matrix) self.matrix = matrix end,
    SetFloat = function(self, key, value) self.floats[key] = value end,
    Width = function(self) return self.current_w end,
    Height = function(self) return self.current_h end,
}

function Matrix()
    return {SetUnpacked = function(self, ...) self.values = {...} end}
end
function CreateMaterial(_, _, opts)
    return setmetatable({
        shader = opts["$pixshader"], floats = {}, tex = {},
        mapping_w = CREATE_MAPPING_SIZE, mapping_h = CREATE_MAPPING_SIZE,
        current_w = CREATE_MAPPING_SIZE, current_h = CREATE_MAPPING_SIZE,
    }, {__index = mat_methods})
end
local function fake_rt(name, w, h)
    return {GetName = function() return name end, Width = function() return w end, Height = function() return h end}
end
local named_rts = {}
MATERIAL_RT_DEPTH_NONE = 2
function GetRenderTargetEx(name, w, h, _, depth)
    -- The engine caches by name (discarding extensions), not by dimensions.
    name = name:gsub("%.[^/]*$", "")
    if named_rts[name] then
        assert(named_rts[name]:Width() == w and named_rts[name]:Height() == h, "RT name reused at a different size")

        return named_rts[name]
    end

    if name:find("RNDX_KB_", 1, true) then assert(depth == MATERIAL_RT_DEPTH_NONE) end
    rt_creations[#rt_creations + 1] = {name = name, w = w, h = h}
    named_rts[name] = fake_rt(name, w, h)

    return named_rts[name]
end
local clock = 0
function SysTime() clock = clock + 1.123456; return clock end
function DisableClipping(disable)
    local old = clipping
    clipping = disable and true or false
    log({kind = "clipping", value = clipping})
    return old
end
function isstring(x) return type(x) == "string" end
function tobool(x) return not not x end
function Color(r, g, b, a) return {r = r or 0, g = g or 0, b = b or 0, a = a or 255} end
local vector_count = 0
function Vector(x, y, z)
    vector_count = vector_count + 1
    return {x = x, y = y, z = z}
end
function ScrW() return 1920 end
function ScrH() return 1080 end

render = {
    CopyRenderTargetToTexture = function(t) log({kind = "copy", rt = t:GetName()}) end,
    PushRenderTarget = function(t, _, _, w, h)
        current_push = {rt = t:GetName(), w = w, h = h}
        log({kind = "push", rt = t:GetName(), w = w, h = h})
    end,
    PopRenderTarget = function() current_push = nil log({kind = "pop"}) end,
    GetRenderTarget = function() return current_rt end,
    SetScissorRect = function(_, _, _, _, enabled) log({kind = "scissor", enabled = enabled}) end,
    SetMaterial = function(mat) current_mat = mat end,
    DrawScreenQuadEx = function() error("screen-space quad is incompatible with the custom MVP vertex shader") end,
    DrawQuad = function(tl, tr, br, bl)
        assert(current_push)
        local x, y, w, h = tl.x, tl.y, tr.x, bl.y
        assert(x == 0 and y == 0 and w == current_push.w and h == current_push.h
            and tr.y == 0 and br.x == w and br.y == h and bl.x == 0
            and tl.z == 0 and tr.z == 0 and br.z == 0 and bl.z == 0,
            "pixel-space vertices must cover the entire level under cam.Start2D's MVP")
        draws[#draws + 1] = {
            x = x, y = y, w = w, h = h,
            mat = current_mat, color = copy(current_color),
            floats = copy(current_mat.floats), tex = copy(current_mat.tex),
            m = current_mat.matrix and current_mat.matrix.values,
        }
        log({kind = "quad", rt = current_push and current_push.rt})
    end,
}
cam = {
    Start2D = function() log({kind = "cam2d"}) end,
    End2D = noop,
}
surface = {
    SetDrawColor = function(r, g, b, a)
        current_color = {r = r, g = g, b = b, a = a}
        log({kind = "drawcolor", a = a})
    end,
    SetMaterial = function(mat) current_mat = mat end,
    DrawTexturedRect = function(x, y, w, h) draws[#draws + 1] = {
        x = x, y = y, w = w, h = h, mat = current_mat, color = copy(current_color),
        floats = copy(current_mat.floats), tex = copy(current_mat.tex),
        m = current_mat.matrix and current_mat.matrix.values,
    }
        log({kind = "draw", w = w, h = h})
    end,
    DrawTexturedRectUV = function(x, y, w, h, u0, v0, u1, v1)
        surface.DrawTexturedRect(x, y, w, h)
        -- the engine pre-corrects with the CREATE-time mapping size, not the live one
        local du, dv = 0.5 / current_mat.mapping_w, 0.5 / current_mat.mapping_h
        draws[#draws].uv = {u0 * (1 - 2 * du) + du, v0 * (1 - 2 * dv) + dv,
            u1 * (1 - 2 * du) + du, v1 * (1 - 2 * dv) + dv}
    end,
}
util = {Base64Decode = function() return "test" end, KeyValuesToTable = function() return {} end}
file = {Write = noop}
game = {MountGMA = noop}
local PANEL = {LocalToScreen = function() return 10, 20 end, GetSize = function() return 100, 50 end}

local R = assert(loadfile(arg[1] or "src/rndx.lua"))()
local function near(a, b) assert(math.abs(a - b) < 1e-7, a .. " ~= " .. b) end
local function same_color(a, b)
    return a and b and a.r == b.r and a.g == b.g and a.b == b.b and a.a == b.a
end
-- works for both the placeholder template and the generated file (versioned names)
local function tex_width(rt) return rt:Width() end
local function named(kind) local out = {} for _, e in ipairs(events) do if e.kind == kind then out[#out + 1] = e end end return out end
local function last_index(kind) for i = #events, 1, -1 do if events[i].kind == kind then return i end end end
local function fresh() draws, events = {}, {} end
local function shader_of(draw) return (draw.mat.shader:gsub("^%d+_", "")):gsub("^SHADERS_VERSION_PLACEHOLDER_", "") end

---------------------------------------------------------------------------
-- 1. existing flag numbers are untouched, the new one is appended
---------------------------------------------------------------------------
near(R.NO_TL, 1); near(R.NO_TR, 2); near(R.NO_BL, 4); near(R.NO_BR, 8)
near(R.SHAPE_CIRCLE, 16); near(R.SHAPE_FIGMA, 32); near(R.SHAPE_IOS, 64)
near(R.BLUR, 128); near(R.MANUAL_COLOR, 256); near(R.KBLUR, 512)

---------------------------------------------------------------------------
-- 2. Kawase pass order, count and dimensions (lazily allocated pyramid)
---------------------------------------------------------------------------
fresh()
local before = #rt_creations
R.Rect(0, 0, 300, 200):KBlur(2):Draw()
assert(#rt_creations - before == 5, "pyramid levels allocated on first use")
near(rt_creations[before + 1].w, 1024); near(rt_creations[before + 1].h, 576) -- 1920x1080 capped at 1024, aspect kept
near(rt_creations[before + 5].w, 64); near(rt_creations[before + 5].h, 36)

-- one copy into the base level, down/up per iteration, then a single compositing draw
local kinds = {}
for _, e in ipairs(events) do kinds[#kinds + 1] = e.kind end
assert(table.concat(kinds, ",") == "clipping,copy"
    .. ",push,cam2d,quad,pop" .. ",push,cam2d,quad,pop"
    .. ",push,cam2d,quad,pop" .. ",push,cam2d,quad,pop"
    .. ",clipping,drawcolor,draw",
    "unexpected pass order: " .. table.concat(kinds, ","))
assert(#named("push") == 4 and #named("pop") == 4, "down + up passes push/pop one target each")
assert(#named("quad") == 4, "intermediate passes use explicit pixel-space render.DrawQuad")
assert(named("quad")[1].rt and named("quad")[1].rt ~= "", "each quad runs inside its pushed target")
assert(#named("drawcolor") == 1, "only the composite touches the surface color")
assert(events[3].w == 512 and events[7].w == 256 and events[11].w == 512 and events[15].w == 1024,
    "down goes 1->2->3, up goes 3->2->1")
near(events[3].w, 512); near(events[3].h, 288)
near(events[7].w, 256); near(events[7].h, 144)
assert(#draws == 5, "4 pyramid passes + 1 composite")
assert(shader_of(draws[1]) == "rndx_kawase_down_ps30")
assert(shader_of(draws[2]) == "rndx_kawase_down_ps30")
assert(shader_of(draws[3]) == "rndx_kawase_up_ps30")
assert(shader_of(draws[4]) == "rndx_kawase_up_ps30")
assert(shader_of(draws[5]) == "rndx_kawase_ps30")
near(tex_width(draws[1].tex["$basetexture"]), 1024, "down samples level 1")
near(tex_width(draws[2].tex["$basetexture"]), 512, "down samples level 2")
near(tex_width(draws[3].tex["$basetexture"]), 256, "up samples level 3")
near(tex_width(draws[4].tex["$basetexture"]), 512, "up samples level 2")
near(tex_width(draws[5].tex["$basetexture"]), 1024, "composite samples the base level")
near(draws[5].floats["$c0_x"], 1 / 1920, "composite maps target pixels, not the pyramid texel size")
near(draws[5].floats["$c0_y"], 1 / 1080)
near(draws[1].floats["$c0_x"], 1, "radius drives the tap offset")

---------------------------------------------------------------------------
-- 3. render target reuse, resolution scale, custom render target sizing
---------------------------------------------------------------------------
fresh()
before = #rt_creations
local vectors_before = vector_count
for _ = 1, 5 do R.Rect(0, 0, 10, 10):KBlur():Draw() end
assert(#rt_creations == before, "same target size reuses the pyramid")
assert(vector_count == vectors_before, "steady-state passes reuse quad vertices")

R.SetBackdropResolutionScale(0.5)
near(R.GetBackdropResolutionScale(), 0.5)
fresh()
R.Rect(0, 0, 10, 10):KBlur():Draw()
assert(#rt_creations == before + 5, "scale change reallocates")
near(rt_creations[#rt_creations].w, 32) -- 1024 * 0.5 / 2^4
R.SetBackdropResolutionScale("nope")
near(R.GetBackdropResolutionScale(), 1, "invalid scale falls back to 1")
R.SetBackdropResolutionScale(0.01)
near(R.GetBackdropResolutionScale(), 0.25, "scale is clamped to 0.25")
R.SetBackdropResolutionScale(1)

current_rt = fake_rt("custom", 512, 256)
fresh()
before = #rt_creations
R.Rect(0, 0, 10, 10):KBlur():Draw()
near(rt_creations[before + 1].w, 512)
near(rt_creations[before + 1].h, 256)
near(draws[#draws].floats["$c0_x"], 1 / 512, "custom render target sizing is respected")
near(draws[#draws].floats["$c0_y"], 1 / 256)
current_rt = nil

-- Returning to earlier sizes reuses the engine-owned RTs even as SysTime advances.
before = #rt_creations
for _ = 1, 8 do
    R.Rect(0, 0, 10, 10):KBlur():Draw()
    current_rt = fake_rt("custom", 512, 256)
    R.Rect(0, 0, 10, 10):KBlur():Draw()
    current_rt = nil
    R.SetBackdropResolutionScale(0.5)
    R.Rect(0, 0, 10, 10):KBlur():Draw()
    R.SetBackdropResolutionScale(1)
end
assert(#rt_creations == before, "resize/quality round trips must reuse existing named RTs")

-- legacy :Blur() + layers needs one target-sized scratch (the shipped blur shader samples
-- i.pos * Tex1Size, so it can only render into a target-sized target) and nothing else.
fresh()
before = #rt_creations
R.Rect(0, 0, 10, 10):Blur():AcrylicTint():Draw()
assert(#rt_creations == before + 1, "legacy Blur + layers allocates exactly one scratch")
near(rt_creations[#rt_creations].w, 1920)
near(rt_creations[#rt_creations].h, 1080)
assert(rt_creations[#rt_creations].name:find("RNDX_KB_BLUR_", 1, true), "scratch is a named Kawase-blur RT")
for _ = 1, 3 do R.Rect(0, 0, 10, 10):Blur():AcrylicTint():Draw() end
assert(#rt_creations == before + 1, "the scratch is reused across draws")
before = #rt_creations
R.Rect(0, 0, 10, 10):KBlur():AcrylicTint():Draw()
assert(#rt_creations == before, "KBlur + layers does not allocate the legacy scratch")

---------------------------------------------------------------------------
-- 4. :Alpha() only drives the final pass, never the intermediates
---------------------------------------------------------------------------
fresh()
local before_draws = #draws
R.Rect(0, 0, 10, 10):KBlur(2):Draw()
local opaque = draws[before_draws + 1].color
near(draws[#draws].color.a, 255, "default Alpha is 1")

fresh()
before_draws = #draws
R.Rect(0, 0, 10, 10):KBlur(2):Alpha(0.5):Draw()
assert(same_color(draws[before_draws + 1].color, opaque), "intermediate passes ignore Alpha")
near(draws[#draws].color.a, 127, "Alpha(0.5) halves the final opacity")

fresh()
R.Rect(0, 0, 10, 10):AcrylicTint():Alpha(2):Draw()
near(draws[#draws].color.a, 255, "Alpha is clamped to 1")
R.Rect(0, 0, 10, 10):AcrylicTint():Alpha("x"):Draw()
near(draws[#draws].color.a, 255, "invalid Alpha falls back to 1")
R.Rect(0, 0, 10, 10):AcrylicTint():Alpha(-1):Draw()
near(draws[#draws].color.a, 0, "Alpha is clamped to 0")

-- legacy :Blur() keeps its old opacity, and :Color() never tints a backdrop effect
fresh()
before_draws = #draws
R.Rect(0, 0, 10, 10):Blur():Alpha(0.3):Draw()
near(draws[before_draws + 1].color.a, 255)
near(draws[#draws].color.a, 255)
fresh()
R.Rect(0, 0, 10, 10):Color(255, 0, 0):KBlur():Draw()
near(draws[#draws].color.r, 255)
near(draws[#draws].color.g, 255)
near(draws[#draws].color.b, 255)

---------------------------------------------------------------------------
-- 5. blur and layer selection: the last blur wins, layers are independent
---------------------------------------------------------------------------
fresh()
R.Rect(0, 0, 10, 10):Blur():KBlur(1):Draw()
assert(#draws == 3 and shader_of(draws[3]) == "rndx_kawase_ps30", "KBlur after Blur wins")
fresh()
R.Rect(0, 0, 10, 10):KBlur(1):Blur():Draw()
assert(#draws == 2 and shader_of(draws[1]) == "rndx_rounded_blur_ps30", "Blur after KBlur wins")
assert(#named("push") == 0, "legacy blur does not use the pyramid")
fresh()
R.Rect(0, 0, 10, 10):KBlur(1):Acrylic():Draw()
assert(shader_of(draws[#draws]) == "rndx_acrylic_ps30", "layers survive a later KBlur")
fresh()
R.Rect(0, 0, 10, 10):Acrylic():KBlur(1):Draw()
assert(shader_of(draws[#draws]) == "rndx_acrylic_ps30", "a later KBlur keeps the acrylic composite")
near(#named("push"), 2, "the later KBlur supplies the blur")

-- layer methods are orthogonal to the blur: they neither pick one nor reset one
fresh()
R.Rect(0, 0, 10, 10):KBlur(2, 1):AcrylicTint():Draw()
assert(#named("push") == 4, "layers keep the chosen KBlur iterations")
assert(shader_of(draws[#draws]) == "rndx_acrylic_ps30", "layers composite from the Kawase backdrop")
near(draws[#draws].m[14], 128, "only the requested layer is enabled")
near(#named("copy"), 1, "the backdrop is captured once")
fresh()
R.Rect(0, 0, 10, 10):AcrylicTint():Draw()
assert(#named("push") == 0, "a layer alone runs no pyramid")
assert(#named("copy") == 1, "a layer alone composites the plain frame copy")
assert(shader_of(draws[#draws]) == "rndx_acrylic_ps30")
assert(#draws == 1, "a layer alone is a single composite pass")

-- legacy Blur + layers: two shipped blur passes into the scratch, then one composite
fresh()
R.Rect(0, 0, 10, 10):Blur():AcrylicTint():Draw()
assert(#named("push") == 1, "legacy Blur + layers pushes only its scratch, not pyramid levels")
assert(#draws == 3, "legacy Blur + layers: two blur passes + one composite")
assert(shader_of(draws[1]) == "rndx_rounded_blur_ps30" and shader_of(draws[2]) == "rndx_rounded_blur_ps30")
assert(shader_of(draws[3]) == "rndx_acrylic_ps30", "legacy Blur still composites the layers")
near(#named("copy"), 2, "legacy blur copies the frame before each pass")

fresh()
R.Rect(0, 0, 10, 10):Flags(R.KBLUR):Draw()
assert(shader_of(draws[#draws]) == "rndx_kawase_ps30", "KBLUR flag selects Kawase")
fresh()
R.Rect(0, 0, 10, 10):Flags(bit.bor(R.BLUR, R.KBLUR)):Draw()
assert(shader_of(draws[#draws]) == "rndx_kawase_ps30", "both blur flags -> KBlur wins")

---------------------------------------------------------------------------
-- 6. acrylic layers: independent enable, defaults, clamps and last-call-wins
---------------------------------------------------------------------------
local function acrylic_flags(draw) return draw.m[14] end
-- 每次用新的 builder 跑完整条链（含 :Draw()），返回 (第一次 draw, 合成 draw)
local function layer_draw(chain)
    fresh()
    local base = #draws
    chain(R.Rect(0, 0, 10, 10))
    return draws[base + 1], draws[#draws]
end

local first, last

-- 每个方法只打开自己那一层，默认值与文档一致
for _, layer in ipairs({
    {name = "AcrylicBurn", flag = 64, apply = function(r) r:AcrylicBurn():Draw() end,
        floats = {["$c1_x"] = 120 / 255, ["$c1_z"] = 120 / 255, ["$c1_w"] = 0.6}},
    {name = "AcrylicTint", flag = 128, apply = function(r) r:AcrylicTint():Draw() end,
        floats = {["$c2_x"] = 26 / 255, ["$c2_w"] = 0.55}},
    {name = "AcrylicNoise", flag = 256, apply = function(r) r:AcrylicNoise():Draw() end,
        floats = {["$c0_z"] = 0.05, ["$c0_w"] = 4}},
    {name = "AcrylicFresnel", flag = 512, apply = function(r) r:AcrylicFresnel():Draw() end,
        floats = {["$c3_x"] = 1, ["$c3_w"] = 0.35}, width = 0.4},
}) do
    local one, composite = layer_draw(layer.apply)
    near(acrylic_flags(composite), layer.flag, layer.name .. " enables only its own layer")
    assert(composite.mat.shader:find("rndx_acrylic_ps30", 1, true), layer.name .. " uses the acrylic composite")
    near(#named("push"), 0, layer.name .. " alone does not blur")
    near(#named("copy"), 1, layer.name .. " alone still captures the frame")
    near(one.color.a, 255, layer.name .. " keeps the default opacity")
    for key, value in pairs(layer.floats) do near(composite.floats[key], value, layer.name .. " default " .. key) end
    if layer.width then near(composite.m[11], layer.width, layer.name .. " fresnel width rides the blur slot") end
end

-- 叠层、重复调用与省略参数
first, last = layer_draw(function(r) r:AcrylicBurn():AcrylicTint():AcrylicNoise():AcrylicFresnel():Draw() end)
near(acrylic_flags(last), 64 + 128 + 256 + 512, "layers stack")
first, last = layer_draw(function(r)
    r:AcrylicTint(Color(255, 0, 0), 0.2):AcrylicTint(Color(0, 0, 255), 0.9):Draw()
end)
near(acrylic_flags(last), 128, "repeating a layer keeps it a single layer")
near(last.floats["$c2_x"], 0); near(last.floats["$c2_z"], 1)
near(last.floats["$c2_w"], 0.9, "same method: the last settings win")
first, last = layer_draw(function(r) r:AcrylicBurn(Color(1, 2, 3), 0.1):AcrylicBurn(nil, 0.8):Draw() end)
near(last.floats["$c1_x"], 1 / 255); near(last.floats["$c1_w"], 0.8, "omitted arguments keep the current value")

-- 截断与非法输入
first, last = layer_draw(function(r) r:AcrylicBurn(Color(255, 255, 255), 5):Draw() end)
near(last.floats["$c1_w"], 1, "burn amount is clamped to 1")
first, last = layer_draw(function(r) r:AcrylicTint(Color(0, 0, 0), -1):Draw() end)
near(last.floats["$c2_w"], 0, "tint amount is clamped to 0")
first, last = layer_draw(function(r) r:AcrylicNoise(9, 0):Draw() end)
near(last.floats["$c0_z"], 1, "noise intensity is clamped to 1")
near(last.floats["$c0_w"], 0.001, "noise scale is floored")
first, last = layer_draw(function(r) r:AcrylicFresnel(Color(255, 255, 255), 2, -5):Draw() end)
near(last.floats["$c3_w"], 1, "fresnel amount is clamped to 1")
near(last.m[11], 0, "fresnel width is floored at 0")
first, last = layer_draw(function(r) r:AcrylicBurn("nope", "x"):AcrylicTint(1):Draw() end)
near(acrylic_flags(last), 64 + 128, "both layers are enabled despite the invalid arguments")
near(last.floats["$c1_x"], 120 / 255, "invalid color keeps the default")
near(last.floats["$c1_w"], 0.6, "invalid amount keeps the default")

-- 状态不会被污染：下一个 builder 从默认值开始
first, last = layer_draw(function(r) r:AcrylicBurn(nil, 0.1):Draw() end)
near(last.floats["$c1_w"], 0.1)
first, last = layer_draw(function(r) r:AcrylicBurn():Draw() end)
near(last.floats["$c1_w"], 0.6)

-- RGB 通道即使被调用方传入极端值也会被限制
first, last = layer_draw(function(r)
    r:AcrylicBurn(Color(-20, 1e100, 128)):AcrylicTint(Color(1e100, -5, 128)):AcrylicFresnel(Color(128, -20, 1e100)):Draw()
end)
near(last.floats["$c1_x"], 0); near(last.floats["$c1_y"], 1)
near(last.floats["$c2_x"], 1); near(last.floats["$c2_y"], 0)
near(last.floats["$c3_y"], 0); near(last.floats["$c3_z"], 1)

---------------------------------------------------------------------------
-- 6b. deprecated :Acrylic(opts) compatibility helper
---------------------------------------------------------------------------
local function acrylic_constants(opts)
    fresh()
    local base = #draws
    R.Rect(0, 0, 10, 10):Acrylic(opts):Draw()
    return draws[base + 1], draws[#draws]
end

first, last = acrylic_constants(nil)
near(acrylic_flags(last), 64 + 128 + 256 + 512, "all acrylic layers on by default")
near(first.floats["$c0_x"], 2, "default acrylic radius")
near(last.floats["$c1_x"], 120 / 255); near(last.floats["$c1_w"], 0.6)
near(last.floats["$c2_x"], 26 / 255); near(last.floats["$c2_w"], 0.55)
near(last.floats["$c3_x"], 1); near(last.floats["$c3_w"], 0.35)
near(last.floats["$c0_y"], 1 / 1080, "composite maps target pixels")
near(last.floats["$c0_z"], 0.05); near(last.floats["$c0_w"], 4)
near(last.m[11], 0.4, "fresnel width rides the blur intensity matrix slot")
near(#named("push"), 8, "default acrylic iterations = 4")

first, last = acrylic_constants({blur = false})
near(#named("push"), 0, "blur = false skips the pyramid")
near(#named("copy"), 1, "blur = false still captures the current frame")
near(acrylic_flags(last), 64 + 128 + 256 + 512)
first, last = acrylic_constants({blur = true})
near(#named("push"), 8, "blur = true (no table) keeps the defaults")
first, last = acrylic_constants({blur = {iterations = 2, radius = 3}})
near(#named("push"), 4, "2 iterations = 2 down + 2 up")
near(first.floats["$c0_x"], 3)
first, last = acrylic_constants({blur = {iterations = 99, radius = 99}})
near(#named("push"), 8, "iterations are capped at 4")
near(first.floats["$c0_x"], 16, "the compatibility helper preserves its original radius cap")
for _, radius in ipairs({9, 12, 16}) do
    first, last = acrylic_constants({blur = {radius = radius}})
    near(first.floats["$c0_x"], radius)
end
first, last = acrylic_constants({blur = {iterations = 0, radius = -3}})
near(#named("push"), 2)
near(first.floats["$c0_x"], 0, "radius is floored at 0")

-- 四层全关时没有图层：退化成选中的模糊本身
first, last = acrylic_constants({burn = false, tint = false, noise = false, fresnel = false})
near(acrylic_flags(last), 0, "every layer can be disabled")
assert(shader_of(last) == "rndx_kawase_ps30", "no layers left means a plain KBlur composite")
local disabled = {blur = false, burn = false, tint = false, noise = false, fresnel = false}
first, last = acrylic_constants(disabled)
near(#named("push"), 0)
near(#named("copy"), 1)
near(#draws, 1)
near(acrylic_flags(last), 0)
assert(shader_of(last) == "rndx_kawase_ps30", "all-off helper still copies the backdrop")
assert(not pcall(function() R.Rect(0, 0, 80, 40):Acrylic(disabled):Shadow():Draw() end))
assert(not pcall(function() R.Rect(0, 0, 80, 40):Acrylic(disabled):GetMaterial() end))
first, last = acrylic_constants({burn = false, fresnel = {color = Color(255, 0, 0), amount = 1, width = 20}})
near(acrylic_flags(last), 128 + 256 + 512)
near(last.floats["$c3_x"], 1); near(last.floats["$c3_y"], 0); near(last.floats["$c3_z"], 0)
near(last.floats["$c3_w"], 1)
near(last.m[11], 20)
first, last = acrylic_constants({burn = {color = Color(0, 0, 255), amount = 5}})
near(last.floats["$c1_z"], 1); near(last.floats["$c1_w"], 1, "burn amount is clamped to 1")
first, last = acrylic_constants({burn = {amount = -1}, tint = {amount = "x"}, noise = {intensity = 9, scale = 0}})
near(last.floats["$c1_w"], 0)
near(last.floats["$c2_w"], 0.55, "invalid amount keeps the default")
near(last.floats["$c0_z"], 1, "noise intensity is clamped to 1")
near(last.floats["$c0_w"], 0.001, "noise scale is floored")
first, last = acrylic_constants({burn = {color = "nope"}, fresnel = {width = -5}})
near(last.floats["$c1_x"], 120 / 255, "invalid color keeps the default")
near(last.m[11], 0, "fresnel width is floored at 0")
first, last = acrylic_constants(1)
near(acrylic_flags(last), 64 + 128 + 256 + 512, "non-table opts fall back to the defaults")

-- 状态不会被污染：非法输入不会影响下一个 builder
first, last = acrylic_constants({burn = {amount = 0.1}})
near(last.floats["$c1_w"], 0.1)
first, last = acrylic_constants(nil)
near(last.floats["$c1_w"], 0.6)

-- RGB 通道即使被调用方传入极端值也会被限制
fresh()
R.Rect(0, 0, 10, 10):Acrylic({
    burn = {color = Color(-20, 1e100, 128)},
    tint = {color = Color(1e100, -5, 128)},
    fresnel = {color = Color(128, -20, 1e100)},
}):Draw()
near(draws[#draws].floats["$c1_x"], 0)
near(draws[#draws].floats["$c1_y"], 1)
near(draws[#draws].floats["$c2_x"], 1)
near(draws[#draws].floats["$c2_y"], 0)
near(draws[#draws].floats["$c3_y"], 0)
near(draws[#draws].floats["$c3_z"], 1)

---------------------------------------------------------------------------
-- 7. KBlur / Acrylic params and offsets
---------------------------------------------------------------------------
fresh()
R.Rect(0, 0, 10, 10):KBlur():Draw()
near(#named("push"), 8, "default KBlur iterations = 4")
near(draws[1].floats["$c0_x"], 1)
for _, legacy_default in ipairs({3, math.huge}) do
    R.SetDefaultBlurIntensity(legacy_default)
    fresh()
    R.Rect(0, 0, 10, 10):KBlur():Draw()
    near(draws[1].floats["$c0_x"], 1, "KBlur defaults are independent of legacy Blur")
end
R.SetDefaultBlurIntensity(1)
fresh()
R.Rect(0, 0, 10, 10):KBlur(1, 2.5):Draw()
near(#named("push"), 2)
near(draws[1].floats["$c0_x"], 2.5)
fresh()
R.Rect(0, 0, 10, 10):KBlur(99, 99):Draw()
near(#named("push"), 8)
near(draws[1].floats["$c0_x"], 8, "KBlur radius is capped at 8")
fresh()
R.Rect(0, 0, 10, 10):KBlur(0, -1):Draw()
near(#named("push"), 2, "iterations are floored at 1")
near(draws[1].floats["$c0_x"], 0)
fresh()
R.Rect(0, 0, 10, 10):KBlur(2.7):Draw()
near(#named("push"), 4, "iterations are floored to an integer")
fresh()
R.Rect(0, 0, 10, 10):KBlur(0 / 0, 1 / 0):Draw()
near(#named("push"), 8, "NaN / inf fall back to the defaults")
near(draws[1].floats["$c0_x"], 1)

---------------------------------------------------------------------------
-- 8. skew, rotation, outline and clip on the new effects
---------------------------------------------------------------------------
fresh()
R.Rect(0, 0, 200, 50):Skew(0.4):Rad(6):Rotation(30):Outline(3):KBlur(1):Draw()
local composite = draws[#draws]
near(composite.m[14], 4, "FLAG_SKEW reaches the composite")
near(composite.m[15], 0.4, "skew travels in the start angle slot")
near(composite.m[8], math.rad(30))
near(composite.m[3], 3)
near(composite.m[1], 6)
assert(#named("push") == 2, "pyramid passes are shape agnostic")

-- One-sided skew rides the same flags into the composite pass (8 = NO_LEFT, 16 = NO_RIGHT)
R.Rect(0, 0, 200, 50):Skew(0.4, R.SKEW_NO_LEFT):KBlur(1):Draw()
near(draws[#draws].m[14], 4 + 8, "flat-left skew reaches the composite")
R.Rect(0, 0, 200, 50):Skew(0.4, R.SKEW_NO_RIGHT):AcrylicTint():Draw()
near(draws[#draws].m[14], 4 + 16 + 128, "flat-right skew reaches the acrylic composite")
R.Rect(0, 0, 200, 50):Skew(0.4, R.SKEW_NO_LEFT + R.SKEW_NO_RIGHT):KBlur(1):Draw()
near(draws[#draws].m[14], 4 + 8 + 16, "both flat still travels as flags")

-- The composite maps the shape quad onto exactly 0..1 UV, i.e. it cancels the engine's
-- half-texel inset. The engine corrects with the CREATE-time mapping size while the live size
-- follows the $basetexture swap to a render target, so the live one must not be read: doing so
-- leaves a residual offset on the shape and on the fresnel gradient.
for i, expected in ipairs({0, 0, 1, 1}) do near(composite.uv[i], expected, "geometry UV anticorrection") end
assert(composite.mat.current_w ~= composite.mat.mapping_w, "the composite binds a differently sized texture")
composite.mat.current_w, composite.mat.current_h = 512, 256
R.Rect(0, 0, 200, 50):KBlur(1):Draw()
for i, expected in ipairs({0, 0, 1, 1}) do
    near(draws[#draws].uv[i], expected, "a dynamic material size must not move the shape")
end

fresh()
R.Circle(50, 60, 40):Acrylic():Draw()
near(draws[#draws].m[14], 64 + 128 + 256 + 512, "acrylic circle draws")
near(draws[#draws].m[16], 0, "no padding without rotation/shadow")
fresh()
R.Circle(50, 60, 40):KBlur(1):AcrylicFresnel():Draw()
near(draws[#draws].m[14], 512, "independent layers work on circles too")

-- :Clip() scissors the compositing pass only: the pyramid runs before it
fresh()
R.Rect(0, 0, 200, 100):KBlur(2):Clip(PANEL):Draw()
local scissors = named("scissor")
assert(#scissors == 2 and scissors[1].enabled and not scissors[2].enabled, "scissor is set and cleared")
assert(last_index("pop") < last_index("scissor"), "render targets are prepared before the clip")
assert(named("clipping")[1].value == true and named("clipping")[#named("clipping")].value == false,
    "inherited clipping is restored")

-- legacy Blur + layers prepares its scratch before the scissor too
fresh()
R.Rect(0, 0, 200, 100):Blur():AcrylicTint():Clip(PANEL):Draw()
local legacy_scissors = named("scissor")
assert(#legacy_scissors == 2 and legacy_scissors[1].enabled and not legacy_scissors[2].enabled,
    "legacy Blur + layers sets and clears its scissor")
assert(last_index("pop") < last_index("scissor"), "the blur scratch runs before the clip scissor")

---------------------------------------------------------------------------
-- 9. GetMaterial and Shadow() interactions
---------------------------------------------------------------------------
assert(pcall(function() return R.Rect(0, 0, 10, 10):KBlur():GetMaterial() end) == false, "KBlur rejects GetMaterial")
assert(pcall(function() return R.Rect(0, 0, 10, 10):Acrylic():GetMaterial() end) == false, "Acrylic rejects GetMaterial")
assert(pcall(function() return R.Rect(0, 0, 10, 10):Blur():GetMaterial() end) == false, "Blur still rejects GetMaterial")
assert(pcall(function() return R.Rect(0, 0, 10, 10):Shadow():KBlur() end) == false, "Shadow then KBlur errors")
assert(pcall(function() return R.Rect(0, 0, 10, 10):KBlur():Shadow() end) == false, "KBlur then Shadow errors")
assert(pcall(function() return R.Rect(0, 0, 10, 10):Shadow():Acrylic() end) == false, "Shadow then Acrylic errors")
assert(pcall(function() return R.Rect(0, 0, 10, 10):Acrylic():Shadow() end) == false, "Acrylic then Shadow errors")
-- 每个分层方法在两种顺序下都必须拒绝 Shadow()（无 Shadow 时正常工作）
local layer_calls = {
    AcrylicBurn = function(r) return r:AcrylicBurn() end,
    AcrylicTint = function(r) return r:AcrylicTint() end,
    AcrylicNoise = function(r) return r:AcrylicNoise() end,
    AcrylicFresnel = function(r) return r:AcrylicFresnel() end,
}
for name, call in pairs(layer_calls) do
    assert(pcall(function() return call(R.Rect(0, 0, 10, 10)) end), name .. " works without a shadow")
    assert(not pcall(function() return call(R.Rect(0, 0, 10, 10):Shadow()) end), "Shadow then " .. name .. " errors")
    assert(not pcall(function() return call(R.Rect(0, 0, 10, 10)):Shadow() end), name .. " then Shadow errors")
end
assert(pcall(function() return R.Rect(0, 0, 10, 10):AcrylicTint():GetMaterial() end) == false, "a layer rejects GetMaterial")

assert(not pcall(function() R.Rect(0, 0, 10, 10):Flags(R.KBLUR):Shadow() end))
assert(not pcall(function() R.Rect(0, 0, 10, 10):Shadow():Flags(R.KBLUR) end))

fresh()
R.Rect(0, 0, 200, 50):Shadow(20, 8):Blur():Draw()
assert(#draws == 3, "existing Shadow():Blur() still works")
assert(draws[1].mat.shader:find("rndx_shadows_blur_ps30", 1, true))

---------------------------------------------------------------------------
-- 10. source contracts of the compositing shaders
---------------------------------------------------------------------------
local function slurp(path)
    local f = assert(io.open(path))
    local text = f:read("*a")
    f:close()
    return text
end

local down = slurp("src/rndx_kawase_down_psxx.hlsl")
local up = slurp("src/rndx_kawase_up_psxx.hlsl")
local kawase = slurp("src/rndx_kawase_psxx.hlsl")
local acrylic = slurp("src/rndx_acrylic_psxx.hlsl")
local backdrop = slurp("src/backdrop.hlsl")

for _, text in ipairs({
    "sum / 8.0", "float4(sum / 8.0, 1.0)", "tex2D(TexBase, i.uv).rgb * 4.0",
    "float2 off = halfpixel * Constants0.x", "float2 halfpixel = TexBaseSize * 0.5",
}) do assert(down:find(text, 1, true), "missing down contract: " .. text) end
for _, text in ipairs({
    "sum / 12.0", "float4(sum / 12.0, 1.0)", "* 2.0",
    "float2 off = halfpixel * Constants0.x",
}) do assert(up:find(text, 1, true), "missing up contract: " .. text) end
assert(select(2, down:gsub("tex2D%(TexBase", "")) == 5, "down has 5 taps")
assert(select(2, up:gsub("tex2D%(TexBase", "")) == 8, "up has 8 taps")

assert(down:find("sum / 8.0", 1, true) and up:find("sum / 12.0", 1, true), "kernels stay normalized")

-- composite alpha: straight rgb, coverage * color alpha, no double multiply
for _, text in ipairs({
    "float4(col, alpha * i.color.a)", "backdrop_shape_alpha", "backdrop_sample",
}) do assert(acrylic:find(text, 1, true), "missing acrylic contract: " .. text) end
assert(not acrylic:find("col * i.color.a", 1, true), "acrylic must not premultiply rgb by alpha")
assert(kawase:find("float4(col, alpha * i.color.a)", 1, true), "KBlur honors the color alpha (:Alpha())")
for _, text in ipairs({
    "float inward = max(-sdf_dist, 0.0)", "exp(-inward * FRESNEL_WIDTH)", "FRESNEL_COLOR",
    "value_noise(centered_pos * NOISE_SCALE)", "has_flag(FLAG_ACRYLIC_BURN)",
    "has_flag(FLAG_ACRYLIC_TINT)", "has_flag(FLAG_ACRYLIC_NOISE)", "has_flag(FLAG_ACRYLIC_FRESNEL)",
    "#define FRESNEL_WIDTH BLUR_INTENSITY", "#define NOISE_INTENSITY Constants0.z",
    "#define NOISE_SCALE Constants0.w",
}) do assert(acrylic:find(text, 1, true), "missing acrylic option: " .. text) end

-- the fresnel highlight and the alpha mask share one sdf, skew included
for _, text in ipairs({
    "has_flag(FLAG_SKEW)", "skew_box_point(centered_pos, rect_half_size, skew)",
    "skew_box_half_size(rect_half_size, skew)",
    "sdf_dist = rounded_box_sdf(sdf_pos, sdf_half_size, RADIUS)",
    "sdf_dist = rounded_arc_sdf(centered_pos, sdf_half_size, RADIUS)",
    "float inner_dist = rounded_box_sdf(sdf_pos, inner_half_size, inner_radius)",
    "#define TARGET_TEXEL_SIZE Constants0.xy",
}) do assert(backdrop:find(text, 1, true), "missing backdrop contract: " .. text) end
for _, text in ipairs({
    "Copyright (c) 2026 darkfated", "https://github.com/darkfated/mantle",
    "815d08f", "src/rndx.lua",
}) do assert(acrylic:find(text, 1, true), "missing Mantle notice pointer: " .. text) end
assert(slurp("src/rndx.lua"):find("Copyright (c) 2026 darkfated", 1, true), "Mantle notice lives in rndx.lua")

---------------------------------------------------------------------------
-- 11. balanced render state after a full batch
---------------------------------------------------------------------------
fresh()
R.Rect(0, 0, 10, 10):KBlur(4):Draw()
R.Rect(0, 0, 10, 10):Acrylic():Draw()
R.Rect(0, 0, 10, 10):KBlur(2):Clip(PANEL):Draw()
R.Rect(0, 0, 10, 10):Blur():Draw()
R.Rect(0, 0, 10, 10):Shadow(4):Draw()
assert(#named("push") == #named("pop"), "every render target push is popped")
assert(#named("cam2d") == #named("push"), "cam.Start2D is scoped to each render target")
assert(not clipping, "clipping state is restored")
assert(named("clipping")[1].value == true and named("clipping")[#named("clipping")].value == false)

print("backdrop checks passed (kawase pyramid, acrylic layers, alpha, modes, clamps, clip, notices)")
