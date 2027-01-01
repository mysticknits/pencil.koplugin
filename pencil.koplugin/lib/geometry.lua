--[[--
Geometry utilities for Pencil plugin.
Pure functions for stroke geometry calculations.

@module pencil.lib.geometry
--]]--

local Geometry = {}

local function distanceSqToSegment(px, py, ax, ay, bx, by)
    local lx, ly = bx - ax, by - ay
    local len_sq = lx * lx + ly * ly
    local t = 0
    if len_sq > 0 then
        t = math.max(0, math.min(1, ((px - ax) * lx + (py - ay) * ly) / len_sq))
    end
    local dx, dy = px - ax - t * lx, py - ay - t * ly
    return dx * dx + dy * dy
end

local function segmentsCross(ax, ay, bx, by, cx, cy, dx, dy)
    local function side(px, py, qx, qy, rx, ry)
        return (qx - px) * (ry - py) - (qy - py) * (rx - px)
    end
    return side(ax, ay, bx, by, cx, cy) * side(ax, ay, bx, by, dx, dy) < 0
        and side(cx, cy, dx, dy, ax, ay) * side(cx, cy, dx, dy, bx, by) < 0
end

--- Check if the straight path from a to b comes near the line a stroke draws.
-- A fast pen or eraser leaves its samples far apart, so both are measured as
-- lines, not as points.
-- @param stroke Table with points array
-- @param threshold Distance threshold (default 20)
-- @return boolean True if the path comes within threshold of the stroke
function Geometry.isPathNearStroke(ax, ay, bx, by, stroke, threshold)
    if not stroke or not stroke.points then
        return false
    end

    threshold = threshold or 20
    local threshold_sq = threshold * threshold
    local x0, x1 = math.min(ax, bx) - threshold, math.max(ax, bx) + threshold
    local y0, y1 = math.min(ay, by) - threshold, math.max(ay, by) + threshold

    local c = stroke.points[1]
    for _, d in ipairs(stroke.points) do
        local cx, cy, dx, dy = c.x, c.y, d.x, d.y
        if not ((cx < x0 and dx < x0) or (cx > x1 and dx > x1)
                or (cy < y0 and dy < y0) or (cy > y1 and dy > y1))
            and (distanceSqToSegment(ax, ay, cx, cy, dx, dy) <= threshold_sq
                or distanceSqToSegment(bx, by, cx, cy, dx, dy) <= threshold_sq
                or distanceSqToSegment(cx, cy, ax, ay, bx, by) <= threshold_sq
                or distanceSqToSegment(dx, dy, ax, ay, bx, by) <= threshold_sq
                or segmentsCross(ax, ay, bx, by, cx, cy, dx, dy)) then
            return true
        end
        c = d
    end
    return false
end

--- Check if a point is near the line a stroke draws.
-- @param px X coordinate of point to check
-- @param py Y coordinate of point to check
-- @param stroke Table with points array
-- @param threshold Distance threshold (default 20)
-- @return boolean True if point is within threshold of the stroke
function Geometry.isPointNearStroke(px, py, stroke, threshold)
    return Geometry.isPathNearStroke(px, py, px, py, stroke, threshold)
end

-- Rotation mode constants (matches KOReader's framebuffer constants)
Geometry.ROTATION_UPRIGHT = 0
Geometry.ROTATION_CLOCKWISE = 1
Geometry.ROTATION_UPSIDE_DOWN = 2
Geometry.ROTATION_COUNTER_CLOCKWISE = 3

--- Transform coordinates based on screen rotation.
-- Converts from hardware/physical coordinate space to logical/display space.
-- @param x Raw X coordinate from hardware
-- @param y Raw Y coordinate from hardware
-- @param rotation Rotation mode (0=upright, 1=CW, 2=upside-down, 3=CCW)
-- @param screen_width Current logical screen width
-- @param screen_height Current logical screen height
-- @return number, number Transformed X and Y coordinates
function Geometry.transformForRotation(x, y, rotation, screen_width, screen_height)
    if rotation == Geometry.ROTATION_UPRIGHT then
        return x, y
    elseif rotation == Geometry.ROTATION_CLOCKWISE then
        return screen_width - y, x
    elseif rotation == Geometry.ROTATION_UPSIDE_DOWN then
        return screen_width - x, screen_height - y
    elseif rotation == Geometry.ROTATION_COUNTER_CLOCKWISE then
        return y, screen_height - x
    end
    return x, y  -- fallback for unknown rotation
end

--- Pack a points array ({x=,y=} list) into a compact "x y x y ..." string.
-- Saving points as tiny tables makes the serializer emit a key + indentation per
-- element (tens of thousands of them); packing to one string per stroke keeps
-- the serializer cost proportional to stroke count, not point count.
-- @param points array of {x=, y=} (may be nil/empty)
-- @return string space-separated coordinates ("" when empty)
function Geometry.packPoints(points)
    if not points or #points == 0 then return "" end
    local buf = {}
    local n = 0
    for i = 1, #points do
        local p = points[i]
        n = n + 1; buf[n] = p.x or 0
        n = n + 1; buf[n] = p.y or 0
    end
    return table.concat(buf, " ")
end

--- Inverse of packPoints: parse "x y x y ..." back into a {x=,y=} array.
-- Tolerates ints, floats and negatives. Returns {} for nil/empty input.
-- @param str packed string from packPoints
-- @return array of {x=, y=}
function Geometry.unpackPoints(str)
    local points = {}
    if not str or str == "" then return points end
    local nums, k = {}, 0
    for tok in str:gmatch("%S+") do
        k = k + 1
        nums[k] = tonumber(tok)
    end
    local pi = 0
    for i = 1, k - 1, 2 do
        if nums[i] and nums[i + 1] then
            pi = pi + 1
            points[pi] = { x = nums[i], y = nums[i + 1] }
        end
    end
    return points
end

--- Number of interpolation steps to rasterize a segment of length `dist`
--- with a pen of the given width. Steps by ~a quarter of the width, at most
--- MAX_SEGMENT_STEP px, so wide pens don't paint every pixel ~width times
--- over (which is what stepping by 1px does). The cap keeps the sawtooth
--- that width×width squares leave along a diagonal edge to about 2px; a
--- larger step shows visible teeth on highlighter strokes.
-- @param dist segment length in pixels
-- @param width pen width in pixels
-- @return number step count (>= 1)
local MAX_SEGMENT_STEP = 3
function Geometry.segmentStepCount(dist, width)
    local step = math.max(1, math.min(math.floor(width / 4), MAX_SEGMENT_STEP))
    return math.max(1, math.ceil(dist / step))
end

--- Compute the bounding box of a stroke from its points array.
-- @param stroke Table with points array (each point has x, y)
-- @return table {x0, y0, x1, y1} or nil if no points
function Geometry.computeStrokeBbox(stroke)
    if not stroke or not stroke.points or #stroke.points == 0 then
        return nil
    end
    local p = stroke.points[1]
    local x0, y0, x1, y1 = p.x, p.y, p.x, p.y
    for i = 2, #stroke.points do
        p = stroke.points[i]
        if p.x < x0 then x0 = p.x end
        if p.y < y0 then y0 = p.y end
        if p.x > x1 then x1 = p.x end
        if p.y > y1 then y1 = p.y end
    end
    return { x0 = x0, y0 = y0, x1 = x1, y1 = y1 }
end

--- Compute minimum pixel distance between two bounding boxes.
-- Returns 0 if the boxes overlap.
-- @param a table {x0, y0, x1, y1}
-- @param b table {x0, y0, x1, y1}
-- @return number minimum distance in pixels
function Geometry.bboxDistance(a, b)
    -- Compute gap on each axis (negative means overlap)
    local dx = math.max(a.x0 - b.x1, b.x0 - a.x1, 0)
    local dy = math.max(a.y0 - b.y1, b.y0 - a.y1, 0)
    if dx == 0 and dy == 0 then
        return 0  -- overlapping
    elseif dx == 0 then
        return dy
    elseif dy == 0 then
        return dx
    else
        return math.sqrt(dx * dx + dy * dy)
    end
end

--- Compute the union of two bounding boxes.
-- @param a table {x0, y0, x1, y1}
-- @param b table {x0, y0, x1, y1}
-- @return table {x0, y0, x1, y1}
function Geometry.bboxUnion(a, b)
    return {
        x0 = math.min(a.x0, b.x0),
        y0 = math.min(a.y0, b.y0),
        x1 = math.max(a.x1, b.x1),
        y1 = math.max(a.y1, b.y1),
    }
end

--- Expand a bounding box by margin pixels on each side.
-- @param bbox table {x0, y0, x1, y1}
-- @param margin number pixels to expand on each side
-- @return table {x0, y0, x1, y1}
function Geometry.bboxExpand(bbox, margin)
    return {
        x0 = bbox.x0 - margin,
        y0 = bbox.y0 - margin,
        x1 = bbox.x1 + margin,
        y1 = bbox.y1 + margin,
    }
end

--- Clamp a bounding box to fit within screen bounds.
-- @param bbox table {x0, y0, x1, y1}
-- @param sw number screen width
-- @param sh number screen height
-- @return table {x0, y0, x1, y1}
function Geometry.bboxClampToScreen(bbox, sw, sh)
    return {
        x0 = math.max(0, math.min(bbox.x0, sw)),
        y0 = math.max(0, math.min(bbox.y0, sh)),
        x1 = math.max(0, math.min(bbox.x1, sw)),
        y1 = math.max(0, math.min(bbox.y1, sh)),
    }
end

--- Compute a full-screen-width capture strip rect for an annotation bbox.
-- The strip vertically encloses the bbox plus v_margin on each side, is
-- floored at min_h px tall (extending around the bbox center), and is
-- shifted back onto the screen if a side runs off so the min-height
-- contract is preserved. Finally clamped to the screen.
-- @param bbox table {y0, y1} (x ignored; strip is always full-width)
-- @param sw number screen width
-- @param sh number screen height
-- @param v_margin number padding above/below the bbox before min_h applies
-- @param min_h number minimum strip height (legibility floor)
-- @return table {x0, y0, x1, y1} where x0=0 and x1=sw
function Geometry.captureStripRect(bbox, sw, sh, v_margin, min_h)
    local bbox_h = bbox.y1 - bbox.y0
    local strip_h = math.max(bbox_h + 2 * v_margin, min_h)
    strip_h = math.min(strip_h, sh)
    local cy = (bbox.y0 + bbox.y1) / 2
    local y0 = math.floor(cy - strip_h / 2)
    local y1 = math.floor(cy + strip_h / 2)
    -- Shift back onscreen rather than clamp-and-chop, so a near-edge bbox
    -- still produces a min_h-tall strip (when screen has room for it).
    if y0 < 0 then
        y1 = y1 - y0
        y0 = 0
    end
    if y1 > sh then
        y0 = y0 - (y1 - sh)
        y1 = sh
    end
    y0 = math.max(0, y0)
    y1 = math.min(sh, y1)
    return { x0 = 0, y0 = y0, x1 = sw, y1 = y1 }
end

-- Highlighter coverage, row by row.
--
-- A highlighter is blended onto the page (multiplied, like KOReader's own
-- highlights), so the text under it stays readable. Blending is not
-- idempotent: a pixel blended twice comes out darker. So a highlighter stroke
-- must touch each pixel exactly once, even though it is drawn as overlapping
-- squares. These helpers describe what a stroke covers as "rows": a table
-- mapping y to a list of half-open x intervals { x0, x1 }.

--- Add to `rows` the width×width squares drawThickLine stamps along a segment
-- (same positions, so a highlighter covers exactly what it used to paint).
-- Intervals are appended unsorted and may overlap; call mergeRows afterwards.
-- @return rows
function Geometry.addSegmentRows(rows, x1, y1, x2, y2, width)
    local half_w = math.floor(width / 2)
    local dx, dy = x2 - x1, y2 - y1
    local dist = math.sqrt(dx * dx + dy * dy)
    local steps = dist < 1 and 0 or Geometry.segmentStepCount(dist, width)
    for i = 0, steps do
        local sx, sy
        if steps == 0 then
            sx, sy = x1 - half_w, y1 - half_w
        else
            local t = i / steps
            sx = math.floor(x1 + dx * t) - half_w
            sy = math.floor(y1 + dy * t) - half_w
        end
        local ex = sx + width
        for y = sy, sy + width - 1 do
            local row = rows[y]
            if not row then
                rows[y] = { { sx, ex } }
            else
                -- Consecutive stamps mostly overlap the previous one: extend it
                -- in place rather than growing the list.
                local last = row[#row]
                if sx <= last[2] and ex >= last[1] then
                    if sx < last[1] then last[1] = sx end
                    if ex > last[2] then last[2] = ex end
                else
                    row[#row + 1] = { sx, ex }
                end
            end
        end
    end
    return rows
end

-- Sort one row's intervals and merge any that overlap or touch.
local function mergeRow(row)
    if #row < 2 then return row end
    table.sort(row, function(a, b) return a[1] < b[1] end)
    local out = { row[1] }
    for i = 2, #row do
        local cur, last = row[i], out[#out]
        if cur[1] <= last[2] then
            if cur[2] > last[2] then last[2] = cur[2] end
        else
            out[#out + 1] = cur
        end
    end
    return out
end

--- Make every row a sorted list of disjoint intervals.
-- @return rows
function Geometry.mergeRows(rows)
    for y, row in pairs(rows) do
        rows[y] = mergeRow(row)
    end
    return rows
end

--- What of `rows` is not yet in `cover`: returns those pieces (merged rows),
-- and adds `rows` to `cover`. Both inputs must be merged. Used while a
-- highlighter stroke is being drawn, segment by segment, so the joins between
-- segments aren't blended twice.
-- @return rows still to paint
function Geometry.subtractCover(cover, rows)
    local fresh = {}
    for y, row in pairs(rows) do
        local covered = cover[y]
        local out = {}
        if not covered then
            for i, iv in ipairs(row) do out[i] = { iv[1], iv[2] } end
        else
            local j = 1
            for _, iv in ipairs(row) do
                local a, b = iv[1], iv[2]
                -- skip covered intervals entirely left of this one
                while j <= #covered and covered[j][2] <= a do j = j + 1 end
                local k = j
                while a < b and k <= #covered and covered[k][1] < b do
                    local c = covered[k]
                    if c[1] > a then out[#out + 1] = { a, c[1] } end
                    if c[2] > a then a = c[2] end
                    k = k + 1
                end
                if a < b then out[#out + 1] = { a, b } end
            end
        end
        if #out > 0 then fresh[y] = out end
        local merged = covered or {}
        for _, iv in ipairs(row) do merged[#merged + 1] = { iv[1], iv[2] } end
        cover[y] = mergeRow(merged)
    end
    return fresh
end

--- Turn merged rows into rectangles { x, y, w, h }, joining consecutive rows
-- that share an interval, so a straight stroke is a handful of rectangles
-- rather than one per pixel row.
-- @return list of rectangles
function Geometry.rowsToRects(rows)
    local ys = {}
    for y in pairs(rows) do ys[#ys + 1] = y end
    table.sort(ys)
    local rects = {}
    local open, prev_y = {}, nil
    for _, y in ipairs(ys) do
        local next_open = {}
        for _, iv in ipairs(rows[y]) do
            local key = iv[1] .. ":" .. iv[2]
            local r = (prev_y == y - 1) and open[key] or nil
            if r then
                r.h = r.h + 1
            else
                r = { x = iv[1], y = y, w = iv[2] - iv[1], h = 1 }
                rects[#rects + 1] = r
            end
            next_open[key] = r
        end
        open, prev_y = next_open, y
    end
    return rects
end

return Geometry
