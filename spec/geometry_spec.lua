--[[--
Unit tests for geometry module.
Run with: busted spec/geometry_spec.lua
--]]--

-- Add the pencil.koplugin directory to the path so we can require lib/geometry
package.path = package.path .. ";pencil.koplugin/?.lua"

local Geometry = require("lib/geometry")

describe("Geometry", function()

    describe("isPointNearStroke", function()

        it("returns false for nil stroke", function()
            assert.is_false(Geometry.isPointNearStroke(0, 0, nil, 10))
        end)

        it("returns false for stroke with nil points", function()
            local stroke = { points = nil }
            assert.is_false(Geometry.isPointNearStroke(0, 0, stroke, 10))
        end)

        it("returns false for stroke with empty points", function()
            local stroke = { points = {} }
            assert.is_false(Geometry.isPointNearStroke(0, 0, stroke, 10))
        end)

        it("returns true when point is exactly on stroke point", function()
            local stroke = {
                points = { { x = 100, y = 200 } },
            }
            assert.is_true(Geometry.isPointNearStroke(100, 200, stroke, 10))
        end)

        it("returns true when point is within threshold", function()
            local stroke = {
                points = { { x = 100, y = 200 } },
            }
            -- Point at distance 5 from stroke point
            assert.is_true(Geometry.isPointNearStroke(105, 200, stroke, 10))
            assert.is_true(Geometry.isPointNearStroke(100, 205, stroke, 10))
        end)

        it("returns false when point is outside threshold", function()
            local stroke = {
                points = { { x = 100, y = 200 } },
            }
            -- Point at distance > 10 from stroke point
            assert.is_false(Geometry.isPointNearStroke(120, 200, stroke, 10))
            assert.is_false(Geometry.isPointNearStroke(100, 220, stroke, 10))
        end)

        it("hits the line drawn between two far-apart points", function()
            local stroke = {
                points = { { x = 100, y = 100 }, { x = 300, y = 100 } },
            }
            assert.is_true(Geometry.isPointNearStroke(200, 105, stroke, 10))
            assert.is_false(Geometry.isPointNearStroke(200, 120, stroke, 10))
            assert.is_false(Geometry.isPointNearStroke(320, 100, stroke, 10))
        end)

        it("hits a line the eraser jumps over between two samples", function()
            local stroke = {
                points = { { x = 100, y = 100 }, { x = 300, y = 100 } },
            }
            assert.is_true(Geometry.isPathNearStroke(200, 60, 200, 140, stroke, 20))
            assert.is_false(Geometry.isPathNearStroke(330, 60, 330, 140, stroke, 20))
            assert.is_false(Geometry.isPathNearStroke(200, 20, 200, 70, stroke, 20))
        end)

        it("uses default threshold of 20", function()
            local stroke = {
                points = { { x = 100, y = 100 } },
            }
            -- Within default threshold of 20
            assert.is_true(Geometry.isPointNearStroke(115, 100, stroke))
            -- Outside default threshold of 20
            assert.is_false(Geometry.isPointNearStroke(125, 100, stroke))
        end)

        it("checks all points in stroke", function()
            local stroke = {
                points = {
                    { x = 0, y = 0 },
                    { x = 100, y = 100 },
                    { x = 200, y = 0 },
                },
            }
            -- Near first point
            assert.is_true(Geometry.isPointNearStroke(5, 5, stroke, 10))
            -- Near middle point
            assert.is_true(Geometry.isPointNearStroke(105, 105, stroke, 10))
            -- Near last point
            assert.is_true(Geometry.isPointNearStroke(195, 5, stroke, 10))
            -- Not near any point
            assert.is_false(Geometry.isPointNearStroke(100, 50, stroke, 10))
        end)

        it("handles boundary case (exactly at threshold)", function()
            local stroke = {
                points = { { x = 0, y = 0 } },
            }
            -- At exactly threshold distance (10 units away)
            assert.is_true(Geometry.isPointNearStroke(10, 0, stroke, 10))
            assert.is_true(Geometry.isPointNearStroke(0, 10, stroke, 10))
        end)

    end)

    describe("transformForRotation", function()
        -- Test with a typical e-reader screen: 1072x1448 (Kobo Libra)
        local WIDTH = 1072
        local HEIGHT = 1448

        describe("ROTATION_UPRIGHT (0)", function()
            it("returns coordinates unchanged", function()
                local x, y = Geometry.transformForRotation(100, 200, Geometry.ROTATION_UPRIGHT, WIDTH, HEIGHT)
                assert.equals(100, x)
                assert.equals(200, y)
            end)

            it("handles corner coordinates", function()
                local x, y = Geometry.transformForRotation(0, 0, Geometry.ROTATION_UPRIGHT, WIDTH, HEIGHT)
                assert.equals(0, x)
                assert.equals(0, y)

                x, y = Geometry.transformForRotation(WIDTH, HEIGHT, Geometry.ROTATION_UPRIGHT, WIDTH, HEIGHT)
                assert.equals(WIDTH, x)
                assert.equals(HEIGHT, y)
            end)
        end)

        describe("ROTATION_CLOCKWISE (1) - 90 degrees", function()
            it("transforms coordinates correctly", function()
                -- Formula: x' = width - y, y' = x
                local x, y = Geometry.transformForRotation(100, 200, Geometry.ROTATION_CLOCKWISE, WIDTH, HEIGHT)
                assert.equals(WIDTH - 200, x)  -- 1072 - 200 = 872
                assert.equals(100, y)
            end)

            it("transforms top-left corner to top-right", function()
                local x, y = Geometry.transformForRotation(0, 0, Geometry.ROTATION_CLOCKWISE, WIDTH, HEIGHT)
                assert.equals(WIDTH, x)  -- 1072
                assert.equals(0, y)
            end)

            it("transforms bottom-right to bottom-left", function()
                local x, y = Geometry.transformForRotation(WIDTH, HEIGHT, Geometry.ROTATION_CLOCKWISE, WIDTH, HEIGHT)
                assert.equals(WIDTH - HEIGHT, x)  -- 1072 - 1448 = -376
                assert.equals(WIDTH, y)           -- 1072
            end)
        end)

        describe("ROTATION_UPSIDE_DOWN (2) - 180 degrees", function()
            it("transforms coordinates correctly", function()
                -- Formula: x' = width - x, y' = height - y
                local x, y = Geometry.transformForRotation(100, 200, Geometry.ROTATION_UPSIDE_DOWN, WIDTH, HEIGHT)
                assert.equals(WIDTH - 100, x)   -- 1072 - 100 = 972
                assert.equals(HEIGHT - 200, y)  -- 1448 - 200 = 1248
            end)

            it("transforms origin to opposite corner", function()
                local x, y = Geometry.transformForRotation(0, 0, Geometry.ROTATION_UPSIDE_DOWN, WIDTH, HEIGHT)
                assert.equals(WIDTH, x)
                assert.equals(HEIGHT, y)
            end)

            it("transforms opposite corner to origin", function()
                local x, y = Geometry.transformForRotation(WIDTH, HEIGHT, Geometry.ROTATION_UPSIDE_DOWN, WIDTH, HEIGHT)
                assert.equals(0, x)
                assert.equals(0, y)
            end)
        end)

        describe("ROTATION_COUNTER_CLOCKWISE (3) - 270 degrees", function()
            it("transforms coordinates correctly", function()
                -- Formula: x' = y, y' = height - x
                local x, y = Geometry.transformForRotation(100, 200, Geometry.ROTATION_COUNTER_CLOCKWISE, WIDTH, HEIGHT)
                assert.equals(200, x)
                assert.equals(HEIGHT - 100, y)  -- 1448 - 100 = 1348
            end)

            it("transforms top-left to bottom-left", function()
                local x, y = Geometry.transformForRotation(0, 0, Geometry.ROTATION_COUNTER_CLOCKWISE, WIDTH, HEIGHT)
                assert.equals(0, x)
                assert.equals(HEIGHT, y)  -- 1448
            end)

            it("transforms bottom-right to top-right", function()
                local x, y = Geometry.transformForRotation(WIDTH, HEIGHT, Geometry.ROTATION_COUNTER_CLOCKWISE, WIDTH, HEIGHT)
                assert.equals(HEIGHT, x)          -- 1448
                assert.equals(HEIGHT - WIDTH, y)  -- 1448 - 1072 = 376
            end)
        end)

        describe("unknown rotation", function()
            it("returns coordinates unchanged for unknown rotation values", function()
                local x, y = Geometry.transformForRotation(100, 200, 99, WIDTH, HEIGHT)
                assert.equals(100, x)
                assert.equals(200, y)
            end)
        end)

        describe("rotation constants", function()
            it("defines correct constant values", function()
                assert.equals(0, Geometry.ROTATION_UPRIGHT)
                assert.equals(1, Geometry.ROTATION_CLOCKWISE)
                assert.equals(2, Geometry.ROTATION_UPSIDE_DOWN)
                assert.equals(3, Geometry.ROTATION_COUNTER_CLOCKWISE)
            end)
        end)

    end)

    describe("bboxExpand", function()
        it("grows the box by margin on each side", function()
            local result = Geometry.bboxExpand({ x0 = 10, y0 = 20, x1 = 30, y1 = 40 }, 5)
            assert.equals(5, result.x0)
            assert.equals(15, result.y0)
            assert.equals(35, result.x1)
            assert.equals(45, result.y1)
        end)

        it("supports zero margin", function()
            local result = Geometry.bboxExpand({ x0 = 0, y0 = 0, x1 = 10, y1 = 10 }, 0)
            assert.equals(0, result.x0)
            assert.equals(10, result.x1)
        end)
    end)

    describe("bboxClampToScreen", function()
        it("returns the box unchanged when fully inside screen", function()
            local result = Geometry.bboxClampToScreen({ x0 = 10, y0 = 20, x1 = 100, y1 = 200 }, 500, 500)
            assert.equals(10, result.x0)
            assert.equals(20, result.y0)
            assert.equals(100, result.x1)
            assert.equals(200, result.y1)
        end)

        it("clamps negative coordinates to zero", function()
            local result = Geometry.bboxClampToScreen({ x0 = -50, y0 = -30, x1 = 100, y1 = 100 }, 500, 500)
            assert.equals(0, result.x0)
            assert.equals(0, result.y0)
            assert.equals(100, result.x1)
            assert.equals(100, result.y1)
        end)

        it("clamps coordinates beyond screen to screen dimensions", function()
            local result = Geometry.bboxClampToScreen({ x0 = 100, y0 = 200, x1 = 600, y1 = 700 }, 500, 500)
            assert.equals(100, result.x0)
            assert.equals(200, result.y0)
            assert.equals(500, result.x1)
            assert.equals(500, result.y1)
        end)
    end)

    describe("captureStripRect", function()
        local sw, sh = 1264, 1680
        local v_margin = 24
        local min_h = 350

        it("returns a full-screen-width strip", function()
            local bbox = { y0 = 800, y1 = 900 }
            local rect = Geometry.captureStripRect(bbox, sw, sh, v_margin, min_h)
            assert.equals(0, rect.x0)
            assert.equals(sw, rect.x1)
        end)

        it("uses bbox + 2*v_margin when that exceeds min height", function()
            local bbox = { y0 = 800, y1 = 1200 }  -- 400 tall
            local rect = Geometry.captureStripRect(bbox, sw, sh, v_margin, min_h)
            assert.equals(400 + 2 * v_margin, rect.y1 - rect.y0)
        end)

        it("enforces min height for tiny bboxes", function()
            local bbox = { y0 = 800, y1 = 810 }  -- 10 tall, +48 margin = 58
            local rect = Geometry.captureStripRect(bbox, sw, sh, v_margin, min_h)
            assert.equals(min_h, rect.y1 - rect.y0)
        end)

        it("centers the strip on the bbox center", function()
            local bbox = { y0 = 800, y1 = 810 }
            local rect = Geometry.captureStripRect(bbox, sw, sh, v_margin, min_h)
            local center = (rect.y0 + rect.y1) / 2
            -- bbox center is 805; strip is centered there (within rounding)
            assert.is_true(math.abs(center - 805) <= 1)
        end)

        it("shifts strip down (not clipped) when bbox is near the top", function()
            local bbox = { y0 = 20, y1 = 30 }  -- center at 25, strip 350 tall
            local rect = Geometry.captureStripRect(bbox, sw, sh, v_margin, min_h)
            assert.equals(0, rect.y0)
            assert.equals(min_h, rect.y1 - rect.y0)
        end)

        it("shifts strip up (not clipped) when bbox is near the bottom", function()
            local bbox = { y0 = sh - 30, y1 = sh - 20 }
            local rect = Geometry.captureStripRect(bbox, sw, sh, v_margin, min_h)
            assert.equals(sh, rect.y1)
            assert.equals(min_h, rect.y1 - rect.y0)
        end)

        it("caps strip at screen height when min_h exceeds screen", function()
            local rect = Geometry.captureStripRect(
                { y0 = 100, y1 = 200 }, sw, 200, v_margin, min_h)
            assert.equals(0, rect.y0)
            assert.equals(200, rect.y1)
        end)

        it("returns a strip within screen bounds in all cases", function()
            local cases = {
                { y0 = 0, y1 = 0 },         -- single-point at top corner
                { y0 = sh, y1 = sh },        -- single-point at bottom corner
                { y0 = sh / 2, y1 = sh / 2 + 5 },  -- middle
                { y0 = -50, y1 = 50 },       -- bbox partially above screen
                { y0 = sh - 50, y1 = sh + 50 },  -- bbox partially below screen
            }
            for _, bbox in ipairs(cases) do
                local rect = Geometry.captureStripRect(bbox, sw, sh, v_margin, min_h)
                assert.is_true(rect.y0 >= 0)
                assert.is_true(rect.y1 <= sh)
                assert.is_true(rect.y1 > rect.y0)
            end
        end)
    end)

    describe("packPoints / unpackPoints", function()

        it("returns empty string for nil/empty points", function()
            assert.are.equal("", Geometry.packPoints(nil))
            assert.are.equal("", Geometry.packPoints({}))
        end)

        it("returns empty array for nil/empty string", function()
            assert.are.same({}, Geometry.unpackPoints(nil))
            assert.are.same({}, Geometry.unpackPoints(""))
        end)

        it("round-trips a points array exactly", function()
            local pts = { {x=1, y=2}, {x=345, y=678}, {x=0, y=0} }
            local packed = Geometry.packPoints(pts)
            assert.are.equal("1 2 345 678 0 0", packed)
            assert.are.same(pts, Geometry.unpackPoints(packed))
        end)

        it("round-trips negative and fractional coordinates", function()
            local pts = { {x=-5, y=10}, {x=3.5, y=-2.25} }
            assert.are.same(pts, Geometry.unpackPoints(Geometry.packPoints(pts)))
        end)

        it("handles a large stroke", function()
            local pts = {}
            for i = 1, 500 do pts[i] = { x = i, y = i * 2 } end
            assert.are.same(pts, Geometry.unpackPoints(Geometry.packPoints(pts)))
        end)
    end)

    describe("segmentStepCount", function()

        it("steps by ~a quarter of the width for thick pens", function()
            -- width 10 -> step 2; dist 100 -> ceil(100/2) = 50
            assert.are.equal(50, Geometry.segmentStepCount(100, 10))
        end)

        it("caps the step at 3px so wide strokes keep smooth edges", function()
            -- width 20 (highlighter) -> floor(20/4) = 5, capped to 3
            assert.are.equal(34, Geometry.segmentStepCount(100, 20))
        end)

        it("never returns less than 1 step", function()
            assert.are.equal(1, Geometry.segmentStepCount(0, 10))
            assert.are.equal(1, Geometry.segmentStepCount(2, 10))
        end)

        it("falls back to 1px steps for thin pens (width <= 2)", function()
            -- floor(2/2) = 1 -> step 1 -> ceil(100/1) = 100
            assert.are.equal(100, Geometry.segmentStepCount(100, 2))
            -- floor(1/2) = 0 -> max(1, 0) = 1 -> ceil(100/1) = 100
            assert.are.equal(100, Geometry.segmentStepCount(100, 1))
        end)

        it("produces far fewer steps than the old 1px stepping for wide pens", function()
            local dist = 300
            local old_steps = math.ceil(dist)  -- previous behaviour
            local new_steps = Geometry.segmentStepCount(dist, 12)
            assert.is_true(new_steps <= old_steps / 3)
        end)
    end)

    describe("highlighter coverage", function()
        -- The pixels drawThickLine paints for a polyline, as a set "x,y" -> count
        -- of how many squares cover it (mirrors Pencil:drawThickLine).
        local function stampedPixels(points, width)
            local px = {}
            local half_w = math.floor(width / 2)
            local function stamp(sx, sy)
                for y = sy, sy + width - 1 do
                    for x = sx, sx + width - 1 do
                        local k = x .. "," .. y
                        px[k] = (px[k] or 0) + 1
                    end
                end
            end
            local function segment(x1, y1, x2, y2)
                local dx, dy = x2 - x1, y2 - y1
                local dist = math.sqrt(dx * dx + dy * dy)
                if dist < 1 then return stamp(x1 - half_w, y1 - half_w) end
                local steps = Geometry.segmentStepCount(dist, width)
                for i = 0, steps do
                    local t = i / steps
                    stamp(math.floor(x1 + dx * t) - half_w, math.floor(y1 + dy * t) - half_w)
                end
            end
            if #points == 1 then
                segment(points[1][1], points[1][2], points[1][1], points[1][2])
            end
            for i = 2, #points do
                segment(points[i - 1][1], points[i - 1][2], points[i][1], points[i][2])
            end
            return px
        end

        -- How many times each pixel is painted by a list of rects.
        local function rectPixels(rects)
            local px = {}
            for _, r in ipairs(rects) do
                for y = r.y, r.y + r.h - 1 do
                    for x = r.x, r.x + r.w - 1 do
                        local k = x .. "," .. y
                        px[k] = (px[k] or 0) + 1
                    end
                end
            end
            return px
        end

        local function fullRects(points, width)
            local rows = {}
            if #points == 1 then
                Geometry.addSegmentRows(rows, points[1][1], points[1][2], points[1][1], points[1][2], width)
            end
            for i = 2, #points do
                Geometry.addSegmentRows(rows, points[i - 1][1], points[i - 1][2], points[i][1], points[i][2], width)
            end
            return Geometry.rowsToRects(Geometry.mergeRows(rows))
        end

        -- Live drawing: segment by segment, subtracting what's already covered.
        local function liveRects(points, width)
            local cover, rects = {}, {}
            local function add(x1, y1, x2, y2)
                local rows = Geometry.mergeRows(Geometry.addSegmentRows({}, x1, y1, x2, y2, width))
                for _, r in ipairs(Geometry.rowsToRects(Geometry.subtractCover(cover, rows))) do
                    rects[#rects + 1] = r
                end
            end
            add(points[1][1], points[1][2], points[1][1], points[1][2])  -- pen down: a dot
            for i = 2, #points do
                add(points[i - 1][1], points[i - 1][2], points[i][1], points[i][2])
            end
            return rects
        end

        local function assertCoversEachPixelOnce(px, expected)
            local n = 0
            for k, count in pairs(px) do
                assert.is_truthy(expected[k], "painted outside the stroke at " .. k)
                assert.are.equal(1, count, "pixel " .. k .. " blended " .. count .. " times")
                n = n + 1
            end
            for k in pairs(expected) do
                assert.is_truthy(px[k], "stroke pixel " .. k .. " not painted")
            end
            return n
        end

        local strokes = {
            ["a dot"] = { { 50, 50 } },
            ["a horizontal line"] = { { 10, 40 }, { 210, 40 } },
            ["a dense raw-input line"] = (function()
                local p = {}
                for x = 10, 300, 3 do p[#p + 1] = { x, 60 + (x % 7 == 0 and 1 or 0) } end
                return p
            end)(),
            ["a diagonal"] = { { 0, 0 }, { 120, 90 } },
            ["a stroke that doubles back over itself"] = { { 20, 20 }, { 200, 20 }, { 30, 26 }, { 220, 30 } },
            ["a zigzag"] = { { 0, 100 }, { 40, 60 }, { 80, 100 }, { 120, 60 }, { 160, 100 } },
        }

        for name, points in pairs(strokes) do
            for _, width in ipairs({ 1, 12, 20, 40 }) do
                it("covers " .. name .. " (width " .. width .. ") exactly once, repainted", function()
                    assertCoversEachPixelOnce(rectPixels(fullRects(points, width)), stampedPixels(points, width))
                end)
                it("covers " .. name .. " (width " .. width .. ") exactly once, drawn live", function()
                    assertCoversEachPixelOnce(rectPixels(liveRects(points, width)), stampedPixels(points, width))
                end)
            end
        end

        it("draws a straight horizontal stroke as one rectangle", function()
            local rects = fullRects({ { 10, 40 }, { 210, 40 } }, 20)
            assert.are.equal(1, #rects)
            assert.are.same({ x = 0, y = 30, w = 220, h = 20 }, rects[1])
        end)

        it("subtractCover returns nothing for ground already covered", function()
            local cover = {}
            local rows = Geometry.mergeRows(Geometry.addSegmentRows({}, 0, 0, 50, 0, 10))
            Geometry.subtractCover(cover, rows)
            local again = Geometry.mergeRows(Geometry.addSegmentRows({}, 10, 0, 30, 0, 10))
            assert.are.same({}, Geometry.subtractCover(cover, again))
        end)

        it("mergeRows joins touching and overlapping intervals", function()
            local rows = { [5] = { { 20, 30 }, { 0, 10 }, { 10, 15 }, { 25, 40 }, { 50, 60 } } }
            Geometry.mergeRows(rows)
            assert.are.same({ { 0, 15 }, { 20, 40 }, { 50, 60 } }, rows[5])
        end)
    end)

end)
