-- Client-only GPU regression for one-sided skew: include("test_skew_gmod.lua")(RNDX).
-- Paints a bright backdrop under an offset VGUI panel, draws one case per frame in pure black on
-- top, then scans whole rows for the silhouette. Removes its panel/hooks after the last case,
-- failure included.
--
-- Expected numbers come from the geometry mirror in test_ba_sdf.py: a slanted edge moves by
-- |k| * (row distance) and a flat edge does not move at all.
return function(R)
    assert(CLIENT and R and R.Rect, "Pass the loaded client RNDX module")
    assert(R.SKEW_NO_LEFT and R.SKEW_NO_RIGHT, "Module is missing the one-sided skew flags")

    local id = "RNDX.SkewPixelTest"
    local x, y, w, h = 400, 250, 400, 250
    assert(ScrW() >= x + w + 10 and ScrH() >= y + h + 10, "Test needs a viewport of at least 810x510")

    local k = 0.4
    local top_row, bottom_row = 4, h - 5 -- full-rect cases
    local shadow_rows = {60, 190}        -- inset shape: rows seen inside its vertical span
    local run = k * (bottom_row - top_row)

    -- The shadow cases inset the shape so its blurred silhouette stays inside the panel.
    local inset = function(rw, rh)
        return R.Rect(60, 40, rw - 120, rh - 80):Color(0, 0, 0)
    end

    local modes = {
        {name = "plain", build = function(rw, rh) R.Rect(0, 0, rw, rh):Color(0, 0, 0):Draw() end},
        {name = "both", build = function(rw, rh) R.Rect(0, 0, rw, rh):Color(0, 0, 0):Skew(k):Draw() end},
        {name = "no_left", build = function(rw, rh) R.Rect(0, 0, rw, rh):Color(0, 0, 0):Skew(k, R.SKEW_NO_LEFT):Draw() end},
        {name = "no_right", build = function(rw, rh) R.Rect(0, 0, rw, rh):Color(0, 0, 0):Skew(k, R.SKEW_NO_RIGHT):Draw() end},
        {name = "no_left_neg", build = function(rw, rh) R.Rect(0, 0, rw, rh):Color(0, 0, 0):Skew(-k, R.SKEW_NO_LEFT):Draw() end},
        {name = "no_right_neg", build = function(rw, rh) R.Rect(0, 0, rw, rh):Color(0, 0, 0):Skew(-k, R.SKEW_NO_RIGHT):Draw() end},
        {name = "flags_route", build = function(rw, rh) R.Rect(0, 0, rw, rh):Color(0, 0, 0):Skew(k):Flags(R.SKEW_NO_LEFT):Draw() end},
        {name = "both_flags", build = function(rw, rh) R.Rect(0, 0, rw, rh):Color(0, 0, 0):Skew(k, R.SKEW_NO_LEFT + R.SKEW_NO_RIGHT):Draw() end},
        {name = "outlined", build = function(rw, rh) R.Rect(0, 0, rw, rh):Color(0, 0, 0):Skew(k, R.SKEW_NO_LEFT):Outline(4):Draw() end,
            points = {{w / 2, h / 2}}},
        -- shadow only, no fill: the probes measure the blurred silhouette itself
        {name = "shadow_no_left", shadow = true,
            build = function(rw, rh) inset(rw, rh):Skew(k, R.SKEW_NO_LEFT):Shadow(24, 0, 0, 0):Draw() end},
        {name = "shadow_no_right", shadow = true,
            build = function(rw, rh) inset(rw, rh):Skew(k, R.SKEW_NO_RIGHT):Shadow(24, 0, 0, 0):Draw() end},
        {name = "shadow_both", shadow = true,
            build = function(rw, rh) inset(rw, rh):Skew(k):Shadow(24, 0, 0, 0):Draw() end},
    }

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

        surface.SetDrawColor(0, 0, 0, 255)
        mode.build(pw, ph)
    end

    hook.Add("HUDPaint", id, function()
        local ok, err = pcall(function()
            surface.SetDrawColor(240, 240, 240)
            surface.DrawRect(x, y, w, h)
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
        local limit = mode.shadow and 224 or 128
        local function marked(px, py)
            local r, g, b = render.ReadPixel(x + px, y + py)
            return (r + g + b) / 3 < limit
        end

        local rows = mode.shadow and shadow_rows or {top_row, bottom_row}
        local scan = {}
        for _, row in ipairs(rows) do
            local left, right
            for px = 0, w - 1 do
                if marked(px, row) then
                    left = left or px
                    right = px
                end
            end
            scan[row] = {left, right}
        end

        local points = {}
        for i, point in ipairs(mode.points or {}) do
            points[i] = marked(point[1], point[2])
        end

        results[mode.name] = {scan = scan, points = points, rows = rows}
        local text = {}
        for _, row in ipairs(rows) do
            text[#text + 1] = string.format("%d=%s..%s", row, tostring(scan[row][1]), tostring(scan[row][2]))
        end
        print(string.format("RNDX skew %s: %s%s", mode.name, table.concat(text, " "),
            #points > 0 and (" points=" .. tostring(points[1])) or ""))

        index = index + 1
        if index <= #modes then return end
        cleanup()

        local function near(actual, expected, tolerance, what)
            assert(actual and math.abs(actual - expected) <= tolerance,
                string.format("%s: got %s, expected %s (+-%s)", what, tostring(actual),
                    tostring(expected), tostring(tolerance)))
        end

        local function edges(name)
            local scan = results[name].scan
            return scan[top_row], scan[bottom_row]
        end

        local plain_top, plain_bottom = edges("plain")
        near(plain_top[1], 0, 3, "plain: left edge")
        near(plain_top[2], w - 1, 3, "plain: right edge")
        near(plain_bottom[1], 0, 3, "plain: left edge")
        near(plain_bottom[2], w - 1, 3, "plain: right edge")

        -- both edges slanted: each edge moves by the full run between the two rows
        local both_top, both_bottom = edges("both")
        near(both_top[1] - both_bottom[1], run, 5, "both: left edge run")
        near(both_top[2] - both_bottom[2], run, 5, "both: right edge run")

        -- the flat-left cases: left edge vertical, right edge keeps the slanted run
        for _, name in ipairs({"no_left", "flags_route"}) do
            local top, bottom = edges(name)
            near(top[1] - bottom[1], 0, 2, name .. ": flat left edge must not move")
            near(top[1], 0, 3, name .. ": the flat edge must sit on the rect edge")
            near(top[2], w - 1, 3, name .. ": slanted side must reach the rect on top")
            near(top[2] - bottom[2], run, 5, name .. ": slanted edge run")
        end

        -- mirrored flat-right cases
        for _, name in ipairs({"no_right", "no_right_neg"}) do
            local top, bottom = edges(name)
            near(top[2] - bottom[2], 0, 2, name .. ": flat right edge must not move")
            near(top[2], w - 1, 3, name .. ": the flat edge must sit on the rect edge")
            local moved = math.abs(top[1] - bottom[1])
            near(moved, run, 5, name .. ": slanted edge run")
        end
        near(edges("no_right")[2][1], 0, 4, "no_right: slanted side must reach the rect on the bottom")
        near(edges("no_right_neg")[1][1], 0, 4, "no_right_neg: slanted side must reach the rect on top")

        -- flat-left with the opposite sign mirrors which row is wide
        local neg_top, neg_bottom = edges("no_left_neg")
        near(neg_top[1] - neg_bottom[1], 0, 2, "no_left_neg: flat left edge must not move")
        near(neg_bottom[2], w - 1, 3, "no_left_neg: slanted side must reach the rect on the bottom")
        near(neg_bottom[2] - neg_top[2], run, 5, "no_left_neg: slanted edge run")

        -- both sides flat: identical to an unskewed rect
        local flat_top, flat_bottom = edges("both_flags")
        for _, pair in ipairs({{flat_top, plain_top}, {flat_bottom, plain_bottom}}) do
            near(pair[1][1], pair[2][1], 3, "both_flags: left edge must match the plain rect")
            near(pair[1][2], pair[2][2], 3, "both_flags: right edge must match the plain rect")
        end

        -- outline: an unfilled interior shows the backdrop again
        assert(results.outlined.points[1] == false, "Outline() left the shape filled")
        near(results.outlined.scan[top_row][1], 0, 3, "outlined: flat edge must stay on the rect edge")

        -- shadows follow the trapezoid: the shifted row is the slanted side of each variant
        local function shadow_edges(name)
            local scan = results[name].scan
            return scan[shadow_rows[1]], scan[shadow_rows[2]]
        end

        local shadow_run = k * (shadow_rows[2] - shadow_rows[1])
        local shl_top, shl_bottom = shadow_edges("shadow_no_left")
        near(shl_top[1] - shl_bottom[1], 0, 4, "shadow_no_left: flat side shadow must not move")
        near(shl_top[2] - shl_bottom[2], shadow_run, 6, "shadow_no_left: slanted side shadow run")
        local shr_top, shr_bottom = shadow_edges("shadow_no_right")
        near(shr_top[2] - shr_bottom[2], 0, 4, "shadow_no_right: flat side shadow must not move")
        near(shr_top[1] - shr_bottom[1], shadow_run, 6, "shadow_no_right: slanted side shadow run")
        local shb_top, shb_bottom = shadow_edges("shadow_both")
        near(shb_top[1] - shb_bottom[1], shadow_run, 6, "shadow_both: left edge run")
        near(shb_top[2] - shb_bottom[2], shadow_run, 6, "shadow_both: right edge run")

        print("RNDX GPU skew checks passed (one-sided edges, mirror, no-shear fallback, outline, shadow)")
    end)
end
