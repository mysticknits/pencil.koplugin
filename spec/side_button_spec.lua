--[[--
Integration tests for the stylus side button, run against the real main.lua.
KOReader modules are replaced with permissive stubs so the plugin can be
loaded outside the reader; only UIManager:show is recorded.
Run with: busted spec/side_button_spec.lua
--]]--

package.path = package.path .. ";pencil.koplugin/?.lua"

-- A stub that accepts any field access or call and returns another stub.
local function make_stub()
    local stub = {}
    return setmetatable(stub, {
        __index = function() return make_stub() end,
        __call = function() return make_stub() end,
    })
end

local shown = {}
local next_ticks, scheduled = {}, {}
local clock = 0 -- milliseconds
local refreshes = {}

-- Tool confirmations are KOReader notifications, loaded when first shown.
package.loaded["ui/widget/notification"] = {
    SOURCE_DISPATCHER = 0x0020,
    SOURCE_ALWAYS_SHOW = 0x8000,
    notify = function(_, text) table.insert(shown, { text = text }) end,
}

local stubs = {
    ["ui/widget/container/inputcontainer"] = {
        extend = function(_, o) return setmetatable(o or {}, { __index = make_stub() }) end,
    },
    ["ui/uimanager"] = setmetatable({
        setDirty = function(_, _widget, mode, region)
            table.insert(refreshes, { mode = mode, region = region })
        end,
        show = function(_, widget) table.insert(shown, widget) end,
        nextTick = function(_, f) table.insert(next_ticks, f) end,
        scheduleIn = function(_, _, f) table.insert(scheduled, f) end,
        unschedule = function(_, f)
            for i = #scheduled, 1, -1 do
                if scheduled[i] == f then table.remove(scheduled, i) end
            end
        end,
    }, { __index = function() return function() end end }),
    ["ui/widget/infomessage"] = {
        new = function(_, o) return o end,
    },
    ["gettext"] = function(s) return s end,
    ["ffi/util"] = {
        template = function(s, ...)
            local args = { ... }
            return (s:gsub("%%(%d)", function(i) return tostring(args[tonumber(i)]) end))
        end,
    },
    ["ui/time"] = {
        now = function() return clock end,
        to_ms = function(t) return t end,
    },
    ["logger"] = setmetatable({}, { __index = function() return function() end end }),
    ["ui/geometry"] = {
        new = function(_, o) return o end,
    },
    ["device"] = setmetatable({
        screen = setmetatable({
            getWidth = function() return 1264 end,
            getHeight = function() return 1680 end,
        }, { __index = function() return make_stub() end }),
    }, { __index = function() return make_stub() end }),
}

-- package.loaders in Lua 5.1 (CI), package.searchers in newer Lua.
local loaders = package.loaders or package.searchers

local function load_pencil()
    table.insert(loaders, 2, function(name)
        if name:match("^lib/") then return nil end
        return function() return stubs[name] or make_stub() end
    end)
    local Pencil = dofile("pencil.koplugin/main.lua")
    table.remove(loaders, 2)
    return Pencil
end

local Pencil = load_pencil()

local TOOL_TYPE_PEN = 1
local TOOL_TYPE_HIGHLIGHTER = 3

local function new_pencil(opts)
    local p = setmetatable({
        current_tool = "pen",
        experimental_text_highlight = opts.text_highlight,
        swap_eraser_and_highlighter = false,
        input_debug_mode = false,
        eraser_button_active = false,
        highlighting = false,
        undo_stack = {},
    }, { __index = Pencil })
    p.isEnabled = function() return true end
    p.isOverlayActive = function() return false end
    p.saveSettings = function() end
    p.transformCoordinates = function(_, x, y) return x, y end
    p.startTextHighlight = function(self) self.highlighting = true end
    p.extendTextHighlight = function() end
    p.finishTextHighlight = function(self) self.highlighting = false end
    return p
end

-- Side button held while the pen drags across text, then released.
local function side_button_highlight(p)
    p:onStylusButtonPress()
    p:handleStylusSlot(nil, { id = 1, x = 10, y = 10, tool = TOOL_TYPE_HIGHLIGHTER })
    p:handleStylusSlot(nil, { id = 1, x = 50, y = 10, tool = TOOL_TYPE_HIGHLIGHTER })
    p:handleStylusSlot(nil, { id = -1, tool = TOOL_TYPE_HIGHLIGHTER })
    p:onStylusButtonRelease()
end

describe("stylus side button (real main.lua)", function()
    before_each(function()
        for i = #shown, 1, -1 do shown[i] = nil end
    end)

    it("text highlight does not switch the tool to eraser", function()
        local p = new_pencil({ text_highlight = true })
        side_button_highlight(p)
        assert.are.equal("pen", p.current_tool)
    end)

    it("text highlight does not show a tool toast", function()
        local p = new_pencil({ text_highlight = true })
        side_button_highlight(p)
        assert.are.equal(0, #shown)
    end)

    it("releasing the button mid-drag does not toggle the tool", function()
        local p = new_pencil({ text_highlight = true })
        p:onStylusButtonPress()
        p:handleStylusSlot(nil, { id = 1, x = 10, y = 10, tool = TOOL_TYPE_HIGHLIGHTER })
        p:onStylusButtonRelease()
        p:handleStylusSlot(nil, { id = 1, x = 50, y = 10, tool = TOOL_TYPE_PEN })
        p:handleStylusSlot(nil, { id = -1, tool = TOOL_TYPE_PEN })
        assert.are.equal("pen", p.current_tool)
        assert.is_false(p.highlighting)
    end)

    it("quick press without drawing still toggles pen and eraser", function()
        local p = new_pencil({ text_highlight = true })
        p:onStylusButtonPress()
        p:onStylusButtonRelease()
        assert.are.equal("eraser", p.current_tool)
        assert.are.equal(1, #shown)
        p:onStylusButtonPress()
        p:onStylusButtonRelease()
        assert.are.equal("pen", p.current_tool)
    end)
end)

-- A reader whose ReaderHighlight records what the side-button path asks of it.
local function new_reader(opts)
    local calls = {}
    local rh = {
        onHoldPan = function(self, _, ges)
            table.insert(calls, { "onHoldPan", ges.pos.x, ges.pos.y })
            self.selected_text = { text = "two pages", pos0 = "start", pos1 = "next page" }
            return opts.hold_pan_result
        end,
        saveHighlight = function(self)
            table.insert(calls, { "saveHighlight", self.selected_text.color })
            return 7
        end,
        editNote = function(_, index, is_new) table.insert(calls, { "editNote", index, is_new }) end,
        onHoldRelease = function(self)
            table.insert(calls, { "onHoldRelease", self.is_word_selection })
        end,
        _resetHoldTimer = function() end,
        clear = function() table.insert(calls, { "clear" }) end,
    }
    local ui = {
        highlight = rh,
        view = {
            highlight = { temp = {} },
            pageToScreenTransform = function(_, _page, box) return box end,
            screenToPageTransform = function(_, pos) return { x = pos.x, y = pos.y, page = 6 } end,
        },
        document = {
            getWordFromPosition = function()
                return { word = "open", pos0 = "start", pos1 = "start+4", sbox = { x = 10, y = 0, w = 80, h = 50 } }
            end,
            getTextFromPositions = function(_, _pos0, pos1)
                table.insert(calls, { "extend", pos1.x, pos1.y })
                local boxes = {}
                -- 50 pixel lines, the last one up to the pen
                for y = 0, pos1.y, 50 do
                    boxes[#boxes + 1] = { x = 10, y = y, w = y + 50 > pos1.y and pos1.x - 10 or 1200, h = 50 }
                end
                return { text = "this page", pos0 = "start", pos1 = "end", sboxes = boxes }
            end,
        },
        rolling = {},
    }
    rh.allow_corner_scroll = true
    return ui, rh, calls
end

local function new_highlighting_pencil(ui, opts)
    local p = setmetatable({ ui = ui, highlighting = false }, { __index = Pencil })
    p.side_mode = opts and opts.mode
    p.side_colors = opts and opts.colors or {}
    p.transformCoordinates = function(_, x, y) return x, y end
    return p
end

describe("side button highlight across pages (real main.lua)", function()
    it("starts with the state KOReader's corner scroll needs", function()
        local ui, rh = new_reader({})
        rh.allow_hold_pan_corner_scroll = true
        rh.was_in_some_corner = true
        new_highlighting_pencil(ui):startTextHighlight(10, 20)
        assert.are.equal("start", rh.selected_text_start_xpointer)
        assert.is_false(rh.allow_hold_pan_corner_scroll)
        assert.is_nil(rh.was_in_some_corner)
    end)

    it("extends the selection through ReaderHighlight:onHoldPan", function()
        local ui, rh, calls = new_reader({})
        local p = new_highlighting_pencil(ui)
        p:startTextHighlight(10, 20)
        p:extendTextHighlight(1200, 1600)
        assert.are.same({ { "onHoldPan", 1200, 1600 } }, calls)
        assert.are.equal("two pages", rh.selected_text.text)
    end)

    it("leaves the rest of the page to us, which is quicker to show", function()
        local ui, rh, calls = new_reader({})
        local p = new_highlighting_pencil(ui)
        p:startTextHighlight(10, 20)
        p:extendTextHighlight(600, 800)
        assert.are.same({ { "extend", 600, 800 } }, calls)
        assert.is_true(rh.allow_hold_pan_corner_scroll)
        assert.is_false(rh.is_word_selection)
        -- until the pen has left the corner, KOReader needs to see it
        rh.was_in_some_corner = true
        p:extendTextHighlight(600, 800)
        assert.are.equal("onHoldPan", calls[2][1])
    end)

    it("refreshes only the lines that change", function()
        local p = new_highlighting_pencil((new_reader({})))
        p:startTextHighlight(10, 20)
        p:extendTextHighlight(600, 310)
        refreshes = {}
        p:extendTextHighlight(600, 310)
        assert.are.equal(0, #refreshes)
        p:extendTextHighlight(700, 420) -- lines 300, 350 and 400
        assert.are.equal(1, #refreshes)
        assert.are.same({ x = 6, y = 296, w = 1208, h = 158 }, refreshes[1].region)
        p:extendTextHighlight(700, 370) -- back up: 350 and 400
        assert.are.same({ x = 6, y = 346, w = 1208, h = 108 }, refreshes[2].region)
    end)

    it("ignores the pen off the page of a PDF", function()
        local ui, _, calls = new_reader({})
        ui.rolling, ui.paging = nil, {}
        ui.view.getScreenPageArea = function() return { x = 0, y = 100, w = 1264, h = 1400 } end
        local p = new_highlighting_pencil(ui)
        p:startTextHighlight(10, 200)
        p:extendTextHighlight(1200, 1600)
        assert.are.equal(0, #calls)
        p:extendTextHighlight(1200, 1400)
        assert.are.same({ { "extend", 1200, 1400 } }, calls)
    end)

    it("still highlights within the page when long-press is set to do nothing", function()
        local ui, rh, calls = new_reader({ hold_pan_result = false })
        local p = new_highlighting_pencil(ui)
        p:startTextHighlight(10, 20)
        p:extendTextHighlight(1200, 1600)
        assert.are.equal("extend", calls[2][1])
        assert.are.equal("this page", rh.selected_text.text)
    end)

    it("saves before clearing, which returns to page mode", function()
        local ui, _, calls = new_reader({})
        local p = new_highlighting_pencil(ui)
        p:startTextHighlight(10, 20)
        p:extendTextHighlight(1200, 1600)
        p:finishTextHighlight()
        assert.are.equal("saveHighlight", calls[2][1])
        assert.are.equal("clear", calls[3][1])
        assert.is_false(p.highlighting)
    end)
end)

local function run_next_ticks()
    local due = next_ticks
    next_ticks = {}
    for _, f in ipairs(due) do f() end
end

-- Let time pass for whatever is scheduled (the 100 ms hold check).
local function advance(ms)
    local steps = math.ceil(ms / 100)
    for _ = 1, steps do
        clock = clock + 100
        local due = scheduled
        scheduled = {}
        for _, f in ipairs(due) do f() end
    end
end

describe("side button modes (real main.lua)", function()
    local function drag(mode, opts)
        opts = opts or {}
        local ui, rh, calls = new_reader({})
        rh.select_mode = opts.select_mode
        local p = new_highlighting_pencil(ui, { mode = mode, colors = opts.colors })
        p.side_button_down = true
        p.editHandNote = function(_, index, o) table.insert(calls, { "editHandNote", index, o.is_new }) end
        p:startTextHighlight(10, 20)
        if not opts.tap then p:extendTextHighlight(300, 20) end
        p:finishTextHighlight()
        run_next_ticks()
        local names = {}
        for i, call in ipairs(calls) do names[i] = call[1] end
        return calls, table.concat(names, " "), p, rh
    end

    before_each(function() next_ticks, scheduled, clock = {}, {}, 0 end)

    it("Highlight saves and nothing else, in KOReader's color by default", function()
        local calls, names = drag("highlight")
        assert.are.equal("extend saveHighlight clear", names)
        assert.is_nil(calls[2][2])
    end)

    it("Note saves, then opens KOReader's note editor as a new note", function()
        local calls, names = drag("note", { colors = { note = "blue", highlight = "red" } })
        assert.are.equal("extend saveHighlight clear editNote", names)
        assert.are.equal("blue", calls[2][2])
        assert.are.same({ "editNote", 7, true }, calls[4])
    end)

    it("Hand note saves in its own color, then opens the canvas", function()
        local calls, names = drag("hand_note", { colors = { note = "blue", hand_note = "green" } })
        assert.are.equal("extend saveHighlight clear editHandNote", names)
        assert.are.equal("green", calls[2][2])
        assert.are.same({ "editHandNote", 7, true }, calls[4])
    end)

    it("Select saves nothing and hands the selection to KOReader", function()
        local _, names, _, rh = drag("select")
        assert.are.equal("extend onHoldRelease", names)
        assert.is_truthy(rh.selected_text)
    end)

    it("Select on one word is a word selection, as for a finger", function()
        local calls = drag("select", { tap = true })
        assert.are.same({ { "onHoldRelease", true } }, calls)
    end)

    it("finishes a selection started with KOReader's Select button, in any mode", function()
        local _, names = drag("highlight", { select_mode = true })
        assert.are.equal("extend onHoldRelease", names)
    end)

    it("doesn't leave the side button stuck when a dialog hides its release", function()
        for _, mode in ipairs({ "note", "hand_note", "select" }) do
            local _, _, p = drag(mode)
            assert.is_false(p.side_button_down)
            assert.is_false(p.highlighting)
        end
    end)

    it("selects text in every mode but a marker Highlight", function()
        local p = new_pencil({ text_highlight = false })
        assert.is_false(p:sideButtonSelectsText())
        p.side_mode = "note"
        assert.is_true(p:sideButtonSelectsText())
        p.side_mode = "highlight"
        p.experimental_text_highlight = true
        assert.is_true(p:sideButtonSelectsText())
    end)

    it("uses the other button when eraser and highlighter are swapped", function()
        local p = new_pencil({ text_highlight = true })
        p.swap_eraser_and_highlighter = true
        assert.is_true(p:isSideButtonTool(2))
        assert.is_false(p:isSideButtonTool(3))
    end)

    describe("holding the pen still", function()
        local p, opened, extended, finished

        before_each(function()
            p = new_pencil({ text_highlight = true })
            p.pen_down = false
            opened, extended, finished = nil, 0, 0
            p.startTextHighlight = function(self) self.highlighting = true; self.pen_down = true end
            p.extendTextHighlight = function() extended = extended + 1 end
            p.finishTextHighlight = function(self)
                finished = finished + 1
                self.highlighting = false
                self.pen_down = false
            end
            p.discardCurrentStroke = function() end
            p._clearTempSelection = function() end
            p.ui = { highlight = {} }
            p.view = {}
            p.side_colors = {}
            p.tool_settings = { highlighter = {} }
            p.highlight_colors = {}
            p.getSideModeColors = function() return {} end
            p.loadModePickerClass = function()
                return { new = function(_, o) opened = o; return o end }
            end
            p:onStylusButtonPress()
        end)

        local function pen(id, x) p:handleStylusSlot(nil, { id = id, x = x, y = 10, tool = TOOL_TYPE_HIGHLIGHTER }) end

        it("opens the panel where the pen is, and highlights nothing", function()
            pen(1, 100)
            advance(300)
            pen(1, 104) -- a wobble
            assert.is_nil(opened)
            advance(400)
            assert.is_truthy(opened)
            assert.are.equal(100, opened.anchor_x)
            assert.is_false(p.highlighting)
            pen(1, 300) -- still down, now over the panel
            pen(-1)
            assert.are.equal(0, extended)
            assert.are.equal(0, finished)
            p:onStylusButtonRelease()
            assert.are.equal("pen", p.current_tool)
        end)

        it("doesn't open the panel once the pen is dragging", function()
            pen(1, 100)
            advance(200)
            pen(1, 160)
            advance(1000)
            assert.is_nil(opened)
            assert.are.equal(1, extended)
            pen(-1)
            assert.are.equal(1, finished)
        end)

        it("treats a quick tap as a highlight of one word", function()
            pen(1, 100)
            pen(-1)
            advance(1000)
            assert.is_nil(opened)
            assert.are.equal(1, finished)
        end)

        it("opens the panel for the marker too", function()
            p.experimental_text_highlight = false
            p.startRawStroke = function() end
            p.endRawStroke = function() end
            p.cancelPendingRefresh = function() end
            pen(1, 100)
            advance(700)
            assert.is_truthy(opened)
            pen(-1)
            assert.is_falsy(p.swallow_contact)
        end)

        it("remembers the mode and the color picked", function()
            pen(1, 100)
            advance(700)
            opened.callback("note", "blue")
            assert.are.equal("note", p.side_mode)
            assert.are.same({ note = "blue" }, p.side_colors)
        end)
    end)

    describe("holding the pen still at the end of a selection", function()
        local p, rh, calls, opened

        before_each(function()
            opened = nil
            local ui
            ui, rh, calls = new_reader({})
            p = new_highlighting_pencil(ui, { mode = "highlight", colors = { highlight = "yellow" } })
            p.experimental_text_highlight = true
            p.current_tool = "pen"
            p.undo_stack = {}
            p.input_debug_mode = false
            p.eraser_button_active = false
            p.swap_eraser_and_highlighter = false
            p.pen_down = false
            p.isEnabled = function() return true end
            p.isOverlayActive = function() return false end
            p.saveSettings = function() end
            p.editHandNote = function(_, index) table.insert(calls, { "editHandNote", index }) end
            p.getSideModeColors = function() return {} end
            p.loadModePickerClass = function()
                return { new = function(_, o)
                    opened = o
                    o.close = function(_, outcome) o.on_close(outcome) end
                    return o
                end }
            end
            p:onStylusButtonPress()
        end)

        local function pen(id, x) p:handleStylusSlot(nil, { id = id, x = x, y = 10, tool = TOOL_TYPE_HIGHLIGHTER }) end
        local function names()
            local o = {}
            for _, call in ipairs(calls) do
                if call[1] ~= "extend" and call[1] ~= "onHoldPan" then o[#o + 1] = call[1] end
            end
            return table.concat(o, " ")
        end
        local function select_and_hold()
            pen(1, 100)
            pen(1, 300)
            advance(300)
            pen(1, 306) -- a wobble
            assert.is_nil(opened)
            advance(1100)
        end

        it("opens the panel and keeps the selection, saving nothing yet", function()
            select_and_hold()
            assert.is_truthy(opened)
            assert.are.equal(300, opened.anchor_x)
            pen(1, 500) -- still down
            pen(-1)
            p:onStylusButtonRelease()
            assert.are.equal("", names())
            assert.is_truthy(rh.selected_text)
            assert.are.equal("pen", p.current_tool)
        end)

        it("applies the choice to this selection only", function()
            select_and_hold()
            pen(-1)
            opened:close("picked")
            opened.callback("hand_note", "green")
            run_next_ticks()
            assert.are.equal("saveHighlight clear editHandNote", names())
            assert.are.equal("green", rh.selected_text.color)
            assert.are.equal("highlight", p.side_mode)
            assert.are.same({ highlight = "yellow", hand_note = "green" }, p.side_colors)
        end)

        it("does the usual thing when the panel is tapped away", function()
            select_and_hold()
            pen(-1)
            opened:close("dismissed")
            assert.are.equal("saveHighlight clear", names())
            assert.are.equal("yellow", rh.selected_text.color)
        end)

        it("drops the selection when the book closes under the panel", function()
            select_and_hold()
            p:closeSideModePicker()
            assert.are.equal("clear", names())
            assert.is_false(p.highlighting)
        end)

        it("doesn't open after a plain drag, or while the pen keeps moving", function()
            pen(1, 100)
            for x = 200, 1000, 100 do
                pen(1, x)
                advance(400)
            end
            assert.is_nil(opened)
            pen(-1)
            advance(2000)
            assert.is_nil(opened)
            assert.are.equal("saveHighlight clear", names())
        end)

        it("waits as long as the setting says", function()
            p.side_end_hold_ms = 2500
            pen(1, 100)
            pen(1, 300)
            advance(2300)
            assert.is_nil(opened)
            advance(300)
            assert.is_truthy(opened)
        end)

        it("skips the positions a fast pen passed, and ends where it lifted", function()
            pen(1, 100)
            for x = 200, 1000, 10 do pen(1, x) end
            assert.are.equal(1, #calls) -- the first; the rest wait
            advance(300)
            assert.are.same({ "extend", 1000, 10 }, calls[2])
            pen(1, 1050)
            pen(1, 1090)
            pen(-1)
            assert.are.same({ "extend", 1090, 10 }, calls[3])
            assert.are.equal("saveHighlight clear", names())
            advance(1000)
            assert.are.equal(5, #calls)
        end)

        it("leaves page corners to KOReader's scrolling", function()
            rh.was_in_some_corner = nil
            pen(1, 100)
            rh.onHoldPan = function(self) self.was_in_some_corner = true end
            pen(1, 1200)
            advance(2000)
            assert.is_nil(opened)
        end)
    end)
end)
