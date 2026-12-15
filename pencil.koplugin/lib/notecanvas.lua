--[[--
Full-screen canvas for writing a note by hand.

    [ Cancel ][ Undo ][ Clear ][ Pen ][ Save ]
    the highlighted text
    ------------------------------------------
    ink

The pen writes through the same low-latency path as on the page: main.lua hands
us every stylus sample before KOReader turns it into gestures, and we draw with
the plugin's own stroke code. Anything else in the ink area (a palm, a finger)
is ignored. Buttons take both pen and finger taps.

@module pencil.lib.notecanvas
--]]--

local Blitbuffer = require("ffi/blitbuffer")
local ButtonTable = require("ui/widget/buttontable")
local Device = require("device")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local InputContainer = require("ui/widget/container/inputcontainer")
local LineWidget = require("ui/widget/linewidget")
local Size = require("ui/size")
local TextBoxWidget = require("ui/widget/textboxwidget")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local _ = require("gettext")

local ok_geom, PencilGeometry = pcall(require, "lib/geometry")
if not ok_geom then PencilGeometry = require("geometry") end
local ok_view, NoteView = pcall(require, "lib/noteview")
if not ok_view then NoteView = require("noteview") end

local Screen = Device.screen

local NoteCanvas = InputContainer:extend{
    name = "pencil_note_canvas",
    covers_fullscreen = true,
    stop_events_propagation = true, -- palms and fingers do nothing to the page
    plugin = nil,
    quote = nil,       -- the highlighted text
    ink = nil,         -- { strokes=, w=, h= } of the note being edited, or nil
    on_commit = nil,   -- function(strokes, w, h) -> saved?
    on_revert = nil,   -- function(): undo everything on_commit did
    on_close = nil,
}

function NoteCanvas:init()
    local w, h = Screen:getWidth(), Screen:getHeight()
    self.dimen = Geom:new{ x = 0, y = 0, w = w, h = h }

    local buttons = ButtonTable:new{
        width = w,
        buttons = { {
            { text = _("Cancel"), callback = function() self:cancel() end },
            { text = _("Undo"), callback = function() self:undo() end },
            { text = _("Clear"), callback = function() self:clear() end },
            { text = _("Pen"), callback = function() self:showPenOptions() end },
            { text = _("Save"), callback = function() self:save() end },
        } },
        zero_sep = true,
        show_parent = self,
    }
    local header = VerticalGroup:new{ align = "left", buttons }
    local quote = self.quote and self.quote:gsub("%s+", " ") or ""
    if quote ~= "" then
        local face = Font:getFace("infofont", 18)
        local padding = Size.padding.large
        header[#header + 1] = FrameContainer:new{
            bordersize = 0,
            padding = padding,
            TextBoxWidget:new{
                text = quote,
                face = face,
                width = w - 2 * padding,
                height = math.floor(face.size * 1.3 * 2 + 0.5), -- two lines
                height_adjust = true,
                height_overflow_show_ellipsis = true,
            },
        }
    end
    header[#header + 1] = LineWidget:new{
        background = Blitbuffer.COLOR_DARK_GRAY,
        dimen = Geom:new{ w = w, h = Size.line.medium },
    }
    local top = header:getSize().h
    self.area = Geom:new{ x = 0, y = top, w = w, h = h - top }

    self[1] = FrameContainer:new{
        width = w,
        height = h,
        bordersize = 0,
        padding = 0,
        background = Blitbuffer.COLOR_WHITE,
        VerticalGroup:new{ align = "left", header, VerticalSpan:new{ width = self.area.h } },
    }

    self.strokes = {}
    if self.ink then
        -- Written on a canvas of another size (the screen was rotated): shrink
        -- it if it doesn't fit.
        local scale = math.min(1, self.area.w / (self.ink.w or self.area.w),
            self.area.h / (self.ink.h or self.area.h))
        self.strokes = NoteView.scaleStrokes(self.ink.strokes, scale, 0, 0)
    end
    self.history = {}
    self.dirty = false      -- changed since the last commit
    self.committed = false  -- changed something outside this canvas

    -- The stroke being written. Reads fall through to the plugin (settings,
    -- drawing code), writes stay here, so the page's own state isn't touched.
    self.pen = setmetatable({}, { __index = self.plugin })
    self.plugin.dirty_region = nil

    if Device:hasKeys() then
        self.key_events = { Close = { { Device.input.group.Back } } }
    end
end

function NoteCanvas:paintTo(bb, x, y)
    InputContainer.paintTo(self, bb, x, y)
    for _i, stroke in ipairs(self.strokes) do
        self.plugin:renderStrokeOffset(bb, stroke, self.area.x, self.area.y)
    end
    local writing = rawget(self.pen, "current_stroke")
    if writing then self.plugin:renderStroke(bb, writing) end
end

------------------------------------------------------------------------------
-- Pen
------------------------------------------------------------------------------

function NoteCanvas:isOnTop()
    local stack = UIManager._window_stack or {}
    for i = #stack, 1, -1 do
        local widget = stack[i].widget
        if not widget.toast and not widget.invisible then return widget == self end
    end
    return false
end

-- One stylus sample, in screen coordinates; `tool` is what the pen is being
-- held as: "pen" (whatever tool is selected), "highlighter" or "eraser".
-- Returns true when it was ours.
function NoteCanvas:handlePen(down, x, y, tool)
    if not down then
        local contact = self.contact
        self.contact = nil
        if contact == "ink" then
            self:endStroke()
        elseif contact == "eraser" then
            self:endErase()
        end
        return contact ~= nil and contact ~= "pass"
    end

    if not self.contact then
        local a = self.area
        if not self:isOnTop() or not x or not y
                or x < a.x or x >= a.x + a.w or y < a.y or y >= a.y + a.h then
            self.contact = "pass" -- a button, or something shown above us
        else
            if tool == "pen" then tool = self.plugin.current_tool end
            if tool == "eraser" then
                self.contact = "eraser"
                self.erased = {}
            else
                self.contact = "ink"
                self:startStroke(tool)
            end
        end
    end
    if self.contact == "pass" then return false end
    if x and y then
        if self.contact == "ink" then
            self:addPoint(x, y)
        else
            self:eraseAt(x, y)
        end
    end
    return true
end

function NoteCanvas:startStroke(tool)
    local settings = self.plugin.tool_settings[tool] or self.plugin.tool_settings.pen
    self.pen.current_stroke = {
        tool = tool,
        points = {},
        width = settings.width,
        color = settings.color,
        color_name = settings.color_name,
        alpha = settings.alpha,
        datetime = os.time(),
    }
    self.pen.dirty_region = nil
    self.pen.last_refresh_time = require("ui/time").now()
end

function NoteCanvas:addPoint(x, y)
    local a, stroke = self.area, self.pen.current_stroke
    -- Keep the whole line inside the ink area.
    local half = math.ceil(stroke.width / 2)
    x = math.max(a.x + half, math.min(a.x + a.w - 1 - half, math.floor(x)))
    y = math.max(a.y + half, math.min(a.y + a.h - 1 - half, math.floor(y)))
    local last = stroke.points[#stroke.points]
    if last and last.x == x and last.y == y then return end
    self.pen:addRawPoint(x, y) -- draws it
end

function NoteCanvas:endStroke()
    local stroke = rawget(self.pen, "current_stroke")
    self.pen.current_stroke = nil
    if not stroke or #stroke.points == 0 then return end
    -- Show what the last, throttled refresh left out.
    local r = self.pen.dirty_region
    self.pen.dirty_region = nil
    if r then
        local rx, ry = math.max(0, math.floor(r.x)), math.max(0, math.floor(r.y))
        Screen:refreshUI(rx, ry, math.min(Screen:getWidth() - rx, math.ceil(r.w)),
            math.min(Screen:getHeight() - ry, math.ceil(r.h)))
    end
    stroke._hl_cover = nil -- only needed while drawing
    for _i, p in ipairs(stroke.points) do
        p.x, p.y = p.x - self.area.x, p.y - self.area.y
    end
    self.strokes[#self.strokes + 1] = stroke
    self.history[#self.history + 1] = { added = stroke }
    self.dirty = true
end

function NoteCanvas:eraseAt(x, y)
    local px, py = x - self.area.x, y - self.area.y
    local reach = self.plugin.tool_settings.eraser.width
    local hit
    for i = #self.strokes, 1, -1 do
        if PencilGeometry.isPointNearStroke(px, py, self.strokes[i], reach) then
            table.insert(self.erased, 1, table.remove(self.strokes, i))
            hit = true
        end
    end
    if hit then self:refreshInk() end
end

function NoteCanvas:endErase()
    if self.erased and #self.erased > 0 then
        self.history[#self.history + 1] = { removed = self.erased }
        self.dirty = true
    end
    self.erased = nil
end

function NoteCanvas:refreshInk()
    UIManager:setDirty(self, "ui", self.area)
end

------------------------------------------------------------------------------
-- Buttons
------------------------------------------------------------------------------

function NoteCanvas:undo()
    local last = table.remove(self.history)
    if not last then return end
    if last.added then
        for i = #self.strokes, 1, -1 do
            if self.strokes[i] == last.added then table.remove(self.strokes, i) break end
        end
    else
        for _i, stroke in ipairs(last.removed) do self.strokes[#self.strokes + 1] = stroke end
    end
    self.dirty = true
    self:refreshInk()
end

-- Undoable, so it doesn't ask.
function NoteCanvas:clear()
    if #self.strokes == 0 then return end
    self.history[#self.history + 1] = { removed = self.strokes }
    self.strokes = {}
    self.dirty = true
    self:refreshInk()
end

-- The quick tool box, with undo acting on the canvas.
function NoteCanvas:showPenOptions()
    self.plugin:showToolBox(math.floor(self.area.w / 2), self.area.y, {
        undo = function() self:undo() end,
        canUndo = function() return #self.history > 0 end,
    })
end

-- Save without closing. Does nothing on an empty canvas: clearing a note only
-- counts once Save is tapped.
function NoteCanvas:commit()
    if self.contact == "ink" or not self.dirty or #self.strokes == 0 then return end
    if self.on_commit(self.strokes, self.area.w, self.area.h) then
        self.dirty = false
        self.committed = true
    end
end

function NoteCanvas:save()
    if self.dirty and not self.on_commit(self.strokes, self.area.w, self.area.h) then
        return -- the user was told; don't lose the ink
    end
    self:close()
end

function NoteCanvas:cancel()
    local function revert()
        if self.committed or not self.ink then self.on_revert() end
        self:close()
    end
    if (self.dirty or self.committed) and #self.history > 0 then
        local ConfirmBox = require("ui/widget/confirmbox")
        UIManager:show(ConfirmBox:new{
            text = _("Discard what you wrote?"),
            ok_text = _("Discard"),
            ok_callback = revert,
        })
    else
        revert()
    end
end

function NoteCanvas:onClose()
    self:cancel()
    return true
end

function NoteCanvas:close()
    self.plugin:closeToolBox()
    UIManager:close(self, "flashui")
end

function NoteCanvas:onCloseWidget()
    if self._closed then return end
    self._closed = true
    if self.on_close then self.on_close() end
end

-- Keep the canvas as it is when the device is turned while writing.
function NoteCanvas:onSetRotationMode()
    return true
end

return NoteCanvas
