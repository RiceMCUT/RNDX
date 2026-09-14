-- Client-only GPU regression: include("test_backdrop_gmod.lua")(RNDX).
-- Paints a 2x2 colour chart under an offset VGUI panel, draws one case per frame and samples
-- real pixels. Removes its panel/hooks after the last case, including on failure.
-- Each case is a chain that performs the whole call, including :Draw().
return function(R)
    assert(CLIENT and R and R.Rect, "Pass the loaded client RNDX module")

    local id = "RNDX.BackdropPixelTest"
    local x, y, w, h = 400, 250, 512, 256
    assert(ScrW() >= x + w + 10 and ScrH() >= y + h + 10, "Test needs a viewport of at least 922x516")

    local inner, near_edge = 100, w / 2 - 4 -- inside the red quadrant / a few px left of its edge
    local modes = {
        {name = "control"},
        {name = "copy", build = function(r) r:AcrylicNoise(0):Draw() end},
        {name = "compat_copy", build = function(r)
            r:Acrylic({blur = false, burn = false, tint = false, noise = false, fresnel = false}):Draw()
        end},
        {name = "burn_only", build = function(r) r:AcrylicBurn():Draw() end},
        {name = "zero", build = function(r) r:KBlur(4, 0):Draw() end},
        {name = "kblur", build = function(r) r:KBlur(4, 4):Draw() end},
        {name = "kblur_tint", build = function(r) r:KBlur(4, 4):AcrylicTint():Draw() end},
        -- a layer alone must keep the frame copy sharp and must not enable the other layers
        {name = "tint_only", build = function(r) r:AcrylicTint():Draw() end},
        -- legacy :Blur() (not KBlur) still supplies the blur for the layers
        {name = "blur_tint", build = function(r) r:Blur(2):AcrylicTint():Draw() end},
        {name = "blur_zero_alpha", build = function(r) r:Blur(2):AcrylicTint():Alpha(0):Draw() end},
        {name = "blur_half_alpha", build = function(r) r:Blur(2):AcrylicTint():Alpha(0.5):Draw() end},
        {name = "kblur_zero_alpha", build = function(r) r:KBlur(4, 4):AcrylicTint():Alpha(0):Draw() end},
        {name = "kblur_half_alpha", build = function(r) r:KBlur(4, 4):AcrylicTint():Alpha(0.5):Draw() end},
        {name = "fresnel_only", build = function(r) r:AcrylicFresnel():Draw() end,
            -- near the left shape edge, then deep inside the shape (the parent's A/B probe points)
            points = {{1, 60}, {2, 60}, {4, 60}, {40, 60}}},
        {name = "noise_only", build = function(r) r:AcrylicNoise(1, 4):Draw() end,
            points = {{inner, 60}, {inner + 1, 60}, {inner + 2, 60}, {inner + 3, 60}}},
        {name = "all_layers", build = function(r)
            r:KBlur(4, 4):AcrylicBurn():AcrylicTint():AcrylicNoise():AcrylicFresnel():Draw()
        end},
    }
    for _, mode in ipairs(modes) do
        mode.points = mode.points or {{inner, 60}, {near_edge, 60}}
    end

    local colors = {Color(240, 40, 30), Color(30, 220, 40), Color(30, 40, 230), Color(210, 190, 40)}
    local results, index, painted = {}, 1, false
    local panel = vgui.Create("DPanel")
    panel:SetPos(x, y)
    panel:SetSize(w, h)
    panel:SetPaintedManually(true)

    local function cleanup()
        hook.Remove("HUDPaint", id)
        hook.Remove("PostRender", id)
        if IsValid(panel) then panel:Remove() end
    end

    panel.Paint = function(_, pw, ph)
        local mode = modes[index]
        if not mode.build then return end

        mode.build(R.Rect(0, 0, pw, ph):Rad(8))
    end

    hook.Add("HUDPaint", id, function()
        local ok, err = pcall(function()
            for i, color in ipairs(colors) do
                surface.SetDrawColor(color)
                surface.DrawRect(x + ((i - 1) % 2) * w / 2, y + math.floor((i - 1) / 2) * h / 2, w / 2, h / 2)
            end
            panel:PaintManual()
            painted = true
        end)
        if not ok then cleanup() error(err) end
    end)

    hook.Add("PostRender", id, function()
        if not painted then return end
        painted = false
        render.CapturePixels()

        local mode = modes[index]
        local samples = {}
        for i, point in ipairs(mode.points) do
            local r, g, b = render.ReadPixel(x + point[1], y + point[2])
            samples[i] = {r, g, b}
        end
        results[mode.name] = samples
        local text = {}
        for i, s in ipairs(samples) do text[i] = table.concat(s, ",") end
        print("RNDX pixel " .. mode.name .. ": " .. table.concat(text, " / "))

        index = index + 1
        if index <= #modes then return end
        cleanup()

        local function delta(a, b)
            return math.max(math.abs(a[1] - b[1]), math.abs(a[2] - b[2]), math.abs(a[3] - b[3]))
        end
        local function spread(list, channel)
            local min, max = list[1][channel], list[1][channel]
            for _, s in ipairs(list) do
                min, max = math.min(min, s[channel]), math.max(max, s[channel])
            end
            return max - min
        end

        local control, copy = results.control, results.copy
        assert(control[1][1] > 200, "Test chart occluded or readback unavailable")

        -- layer methods alone: sharp frame copy, defaults disabled, no implicit blur
        assert(delta(copy[1], control[1]) <= 3, "a layer without a blur changed the backdrop")
        assert(delta(copy[2], control[2]) <= 6, "a layer without a blur must keep the shape sharp")
        assert(delta(results.zero[1], control[1]) <= 6, "Zero-radius pyramid corrupts the backdrop")
        assert(delta(results.tint_only[1], control[1]) > 15, "AcrylicTint alone did not tint the copy")
        assert(results.tint_only[2][1] > results.tint_only[2][2] * 1.5,
            "AcrylicTint alone left the chart edge sharp (no blur expected)")
        assert(delta(results.tint_only[1], results.all_layers[1]) > 15,
            "a single layer must not apply the other layers (defaults stay off)")

        assert(delta(results.compat_copy[1], control[1]) <= 3, "disabled compatibility helper must copy, not fill white")
        assert(results.burn_only[1][1] < control[1][1] - 30, "AcrylicBurn alone did not darken")

        -- Kawase + layers
        assert(delta(results.kblur[2], control[2]) > 20, "Kawase did not blur the chart edge")
        assert(results.kblur[1][1] > 20, "Kawase produced an empty/black render target")
        assert(delta(results.kblur_tint[1], results.kblur[1]) > 15, "AcrylicTint did not change the Kawase backdrop")
        assert(delta(results.kblur_tint[2], control[2]) > 20, "Kawase + a layer is not blurred")

        -- legacy :Blur() + layers: the legacy two-pass blur must be the one that ran
        assert(delta(results.blur_tint[1], control[1]) > 15, "legacy Blur + layers did not change the backdrop")
        assert(results.blur_tint[2][2] > results.tint_only[2][2] + 15, "legacy Blur did not blur the backdrop horizontally")

        for _, prefix in ipairs({"blur", "kblur"}) do
            for channel = 1, 3 do
                local base = control[2][channel]
                assert(math.abs(results[prefix .. "_zero_alpha"][2][channel] - base) <= 3,
                    "alpha=0 must not modify the original framebuffer")
                local expected = (base + results[prefix .. "_tint"][2][channel]) * 0.5
                assert(math.abs(results[prefix .. "_half_alpha"][2][channel] - expected) <= 3,
                    "alpha must apply only once after blur and layers")
            end
        end

        -- fresnel: an edge highlight that decays inwards (it was nearly invisible while the
        -- composite inverted the engine's UV inset with the render target's size)
        local fresnel = results.fresnel_only
        assert(fresnel[1][2] > fresnel[4][2] + 12, "AcrylicFresnel did not highlight the shape edge")
        assert(fresnel[2][2] >= fresnel[3][2] - 3 and fresnel[3][2] >= fresnel[4][2] - 3,
            "AcrylicFresnel must decay from the edge inwards")

        -- noise: per-pixel variation
        assert(math.max(spread(results.noise_only, 1), spread(results.noise_only, 2), spread(results.noise_only, 3)) > 20, "AcrylicNoise produced no per-pixel variation")

        -- all layers together
        assert(delta(results.all_layers[1], results.kblur[1]) > 15, "stacked layers did not change the Kawase backdrop")
        assert(results.all_layers[1][1] > 0, "stacked layers rendered black")
        print("RNDX GPU backdrop checks passed (layers, legacy Blur + layers, defaults off, fresnel gradient, noise)")
    end)
end
