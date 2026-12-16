--[[--
Live black preview tests, run against the real main.lua.
KOReader modules are replaced with permissive stubs; refreshes and repaints
are recorded so the delayed-refresh behavior can be checked.
Run with: busted spec/black_preview_spec.lua
--]]--

package.path = package.path .. ";pencil.koplugin/?.lua"

local function make_stub()
    return setmetatable({}, {
        __index = function() return make_stub() end,
        __call = function() return make_stub() end,
    })
end

local geometry = {
    bboxClampToScreen = function(b) return b end,
    computeStrokeBbox = function() return nil end,
}

local calls
local scheduled = {}

local screen = {
    night_mode = false,
    bb = { paintRectRGB32 = function() end },
    getRotationMode = function() return 0 end,
    getWidth = function() return 1404 end,
    getHeight = function() return 1872 end,
    refreshFast = function(_, ...) calls.fast[#calls.fast + 1] = { ... } end,
    refreshUI = function(_, ...) calls.ui[#calls.ui + 1] = { ... } end,
}

local BLACK, WHITE = { name = "black" }, { name = "white" }

local stubs = {
    ["lib/geometry"] = geometry,
    ["geometry"] = geometry,
    ["ffi/blitbuffer"] = { COLOR_BLACK = BLACK, COLOR_WHITE = WHITE },
    ["device"] = setmetatable({ screen = screen }, {
        __index = function() return function() return true end end,
    }),
    ["ui/uimanager"] = setmetatable({
        scheduleIn = function(_, _, fn) scheduled[fn] = true end,
        unschedule = function(_, fn) scheduled[fn] = nil end,
        setDirty = function(_, _, mode) calls.dirty[#calls.dirty + 1] = mode end,
    }, { __index = function() return function() end end }),
    ["ui/time"] = { now = function() return 0 end, to_ms = function(t) return t end },
    ["ui/widget/container/inputcontainer"] = {
        extend = function(_, o) return o or {} end,
    },
    ["gettext"] = function(s) return s end,
    ["logger"] = setmetatable({}, { __index = function() return function() end end }),
}

local function load_pencil()
    local loaders = package.loaders or package.searchers
    table.insert(loaders, 2, function(name)
        if name == "lib/geometry" then return function() return geometry end end
        return function() return stubs[name] or make_stub() end
    end)
    local ok, result = pcall(dofile, "pencil.koplugin/main.lua")
    table.remove(loaders, 2)
    if not ok then error(result, 0) end
    return result
end

local Pencil = load_pencil()

local function fire_scheduled()
    local fns = {}
    for fn in pairs(scheduled) do fns[#fns + 1] = fn end
    for _, fn in ipairs(fns) do scheduled[fn] = nil; fn() end
end

local function new_pencil(preview)
    local p = setmetatable({
        live_black_preview = preview,
        strokes = {},
        view = {},
        pending_color_strokes = {},
        pending_refresh_bbox = { x0 = 10, y0 = 20, x1 = 110, y1 = 70 },
    }, { __index = Pencil })
    p.repainted = {}
    p.renderStroke = function(_, _, stroke) p.repainted[#p.repainted + 1] = stroke end
    p.getCurrentPage = function() return 1 end
    return p
end

local function pen(name)
    return { tool = "pen", page = 1, color_name = name, color = { name = name } }
end

describe("live black preview (real main.lua)", function()
    before_each(function()
        calls = { fast = {}, ui = {}, dirty = {} }
        screen.night_mode = false
        for fn in pairs(scheduled) do scheduled[fn] = nil end
    end)

    describe("getLiveStrokeColor", function()
        it("uses the stroke color when the option is off", function()
            local p = new_pencil(false)
            local stroke = pen("Red")
            local color, previewing = p:getLiveStrokeColor(stroke)
            assert.are.equal(stroke.color, color)
            assert.is_false(previewing)
        end)

        it("previews colored pen strokes in black, white in night mode", function()
            local p = new_pencil(true)
            local color, previewing = p:getLiveStrokeColor(pen("Red"))
            assert.are.equal(BLACK, color)
            assert.is_true(previewing)
            screen.night_mode = true
            color, previewing = p:getLiveStrokeColor(pen("Red"))
            assert.are.equal(WHITE, color)
            assert.is_true(previewing)
        end)

        it("leaves black pen and non-pen strokes alone", function()
            local p = new_pencil(true)
            local black = pen("Black")
            local _, previewing = p:getLiveStrokeColor(black)
            assert.is_false(previewing)
            local highlighter = pen("Yellow")
            highlighter.tool = "highlighter"
            _, previewing = p:getLiveStrokeColor(highlighter)
            assert.is_false(previewing)
        end)
    end)

    describe("delayed refresh", function()
        it("only does the fast refresh when the option is off", function()
            local p = new_pencil(false)
            local stroke = pen("Red")
            p.strokes = { stroke }
            p.pending_color_strokes = { stroke }
            p:scheduleDelayedRefresh()
            fire_scheduled()
            assert.are.same({ "fast" }, calls.dirty)
            assert.are.equal(0, #calls.ui)
            assert.are.equal(0, #p.repainted)
        end)

        it("replaces the fast refresh with a color repaint when on", function()
            local p = new_pencil(true)
            local stroke = pen("Red")
            p.strokes = { stroke }
            p.pending_color_strokes = { stroke }
            p:scheduleDelayedRefresh()
            fire_scheduled()
            assert.are.same({ stroke }, p.repainted)
            assert.are.same({ { 10, 20, 100, 50 } }, calls.ui)
            assert.are.equal(0, #calls.dirty)
            assert.are.equal(0, #p.pending_color_strokes)
        end)

        it("does not repaint strokes erased or undone before it fires", function()
            local p = new_pencil(true)
            local kept, erased = pen("Red"), pen("Blue")
            p.strokes = { kept }
            p.pending_color_strokes = { kept, erased }
            p:scheduleDelayedRefresh()
            fire_scheduled()
            assert.are.same({ kept }, p.repainted)
            assert.are.equal(1, #calls.ui)
        end)

        it("falls back to the fast refresh when every stroke is gone", function()
            local p = new_pencil(true)
            p.strokes = {}
            p.pending_color_strokes = { pen("Red") }
            p:scheduleDelayedRefresh()
            fire_scheduled()
            assert.are.equal(0, #p.repainted)
            assert.are.equal(0, #calls.ui)
            assert.are.same({ "fast" }, calls.dirty)
        end)

        it("skips strokes from another page", function()
            local p = new_pencil(true)
            local stroke = pen("Red")
            stroke.page = 2
            p.strokes = { stroke }
            p.pending_color_strokes = { stroke }
            p:scheduleDelayedRefresh()
            fire_scheduled()
            assert.are.equal(0, #p.repainted)
            assert.are.same({ "fast" }, calls.dirty)
        end)
    end)

    it("no longer carries the unused pending_group_strokes", function()
        assert.is_nil(Pencil.pending_group_strokes)
        assert.is_nil(Pencil.pending_color_repaint)
    end)
end)
