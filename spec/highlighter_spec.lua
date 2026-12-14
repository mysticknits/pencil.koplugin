--[[--
Highlighter strokes are blended onto the page (issue #117), run against the
real main.lua. KOReader modules are permissive stubs; the screen buffer is a
fake that records what was drawn.
Run with: busted spec/highlighter_spec.lua
--]]--

package.path = package.path .. ";pencil.koplugin/?.lua"

local function make_stub()
    local stub = {}
    return setmetatable(stub, {
        __index = function() return make_stub() end,
        __call = function() return make_stub() end,
    })
end

-- Colors that behave like Blitbuffer's for what the highlighter needs.
local function rgb32(r, g, b, a)
    return {
        r = r, g = g, b = b, alpha = a or 0xFF, kind = "rgb32",
        getColorRGB32 = function(self) return self end,
        invert = function(self) return rgb32(0xFF - self.r, 0xFF - self.g, 0xFF - self.b, self.alpha) end,
    }
end
local function gray(v)
    return {
        a = v, kind = "gray",
        getColorRGB32 = function() return rgb32(v, v, v, 0xFF) end,
        invert = function() return gray(0xFF - v) end,
    }
end

local Blitbuffer = setmetatable({
    Color8 = gray,
    ColorRGB32 = rgb32,
    COLOR_BLACK = gray(0),
    COLOR_WHITE = gray(0xFF),
}, { __index = function() return make_stub() end })

_G.G_reader_settings = {
    readSetting = function(_, key) if key == "highlight_lighten_factor" then return 0.2 end end,
    isTrue = function() return false end,
    nilOrTrue = function() return true end,
}

local stubs = {
    ["ffi/blitbuffer"] = Blitbuffer,
    ["ui/widget/container/inputcontainer"] = {
        extend = function(_, o) return setmetatable(o or {}, { __index = make_stub() }) end,
    },
    ["gettext"] = function(s) return s end,
    ["logger"] = setmetatable({}, { __index = function() return function() end end }),
}

local loaders = package.loaders or package.searchers

local function load_pencil()
    table.insert(loaders, 2, function(name)
        if name == "lib/geometry" then return nil end
        return function() return stubs[name] or make_stub() end
    end)
    local Pencil = dofile("pencil.koplugin/main.lua")
    table.remove(loaders, 2)
    return Pencil
end

local Pencil = load_pencil()

-- A screen buffer that records every fill.
local function fake_bb(inverted)
    local calls = {}
    return {
        calls = calls,
        getInverse = function() return inverted and 1 or 0 end,
        paintRectRGB32 = function(_, x, y, w, h, c) calls[#calls + 1] = { op = "paint", x = x, y = y, w = w, h = h, c = c } end,
        multiplyRectRGB = function(_, x, y, w, h, c) calls[#calls + 1] = { op = "multiply", x = x, y = y, w = w, h = h, c = c } end,
        blendRectRGB32 = function(_, x, y, w, h, c) calls[#calls + 1] = { op = "blend", x = x, y = y, w = w, h = h, c = c } end,
    }
end

local function ops(bb)
    local seen = {}
    for _, c in ipairs(bb.calls) do seen[c.op] = (seen[c.op] or 0) + 1 end
    return seen
end

local function new_pencil()
    return setmetatable({
        tool_settings = {
            pen = { width = 3, color = gray(0) },
            highlighter = { width = 20, color = gray(0xDD) },
            eraser = { width = 20 },
        },
    }, { __index = Pencil })
end

local function highlighter_stroke(color)
    return {
        tool = "highlighter", width = 20, color = color,
        points = { { x = 10, y = 40 }, { x = 110, y = 40 }, { x = 210, y = 41 } },
    }
end

describe("highlighter strokes (real main.lua)", function()
    it("are multiplied onto the page, never painted over it", function()
        local p, bb = new_pencil(), fake_bb(false)
        p:renderStroke(bb, highlighter_stroke(rgb32(0xFF, 0xFF, 0x33)))
        local seen = ops(bb)
        assert.is_nil(seen.paint)
        assert.is_true((seen.multiply or 0) > 0)
    end)

    it("use the stroke's own color, or the classic gray without one", function()
        local p = new_pencil()
        local bb = fake_bb(false)
        local yellow = rgb32(0xFF, 0xFF, 0x33)
        p:renderStroke(bb, highlighter_stroke(yellow))
        assert.are.equal(yellow, bb.calls[1].c)

        bb = fake_bb(false)
        p:renderStroke(bb, highlighter_stroke(nil))
        assert.are.equal(0xDD, bb.calls[1].c.a)
    end)

    it("blend OVER with a faint inverted color in software night mode", function()
        local p, bb = new_pencil(), fake_bb(true)
        p:renderStroke(bb, highlighter_stroke(rgb32(0xFF, 0xFF, 0x33)))
        local seen = ops(bb)
        assert.is_nil(seen.paint)
        assert.is_nil(seen.multiply)
        assert.is_true(seen.blend > 0)
        local c = bb.calls[1].c
        assert.are.same({ 0x00, 0x00, 0xCC, math.floor(0xFF * 0.2) }, { c.r, c.g, c.b, c.alpha })
    end)

    it("draw a straight stroke in a few rectangles, not one per stamp", function()
        local p, bb = new_pencil(), fake_bb(false)
        p:renderStroke(bb, {
            tool = "highlighter", width = 20, color = gray(0xDD),
            points = { { x = 10, y = 40 }, { x = 210, y = 40 } },
        })
        assert.are.equal(1, #bb.calls)
    end)

    it("drawn live, only blend what the stroke hasn't covered yet", function()
        local p, bb = new_pencil(), fake_bb(false)
        local stroke = { tool = "highlighter" }
        p:drawHighlighterSegment(bb, 10, 40, 110, 40, 20, gray(0xDD), stroke)
        local first = #bb.calls
        -- going back over the same ground blends nothing
        p:drawHighlighterSegment(bb, 30, 40, 90, 40, 20, gray(0xDD), stroke)
        assert.are.equal(first, #bb.calls)
        -- carrying on only blends the new part
        p:drawHighlighterSegment(bb, 110, 40, 150, 40, 20, gray(0xDD), stroke)
        local last = bb.calls[#bb.calls]
        assert.are.equal(120, last.x)
        assert.are.equal(160, last.x + last.w)
    end)

    it("leave pen strokes painted solid", function()
        local p, bb = new_pencil(), fake_bb(false)
        p:renderStroke(bb, {
            tool = "pen", width = 3, color = gray(0),
            points = { { x = 10, y = 40 }, { x = 60, y = 40 } },
        })
        local seen = ops(bb)
        assert.is_nil(seen.multiply)
        assert.is_true(seen.paint > 0)
    end)
end)
