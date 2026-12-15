--[[--
Side button panel for the Pencil plugin: one row per side button mode, each
with its own colors.

    [ Highlight ] # # # # # # # # #
    [ Note      ] # # # # # # # # #
    [ Hand note ] # # # # # # # # #
    [ Select    ]

Tapping a name picks that mode, tapping a color picks the mode and its color.
Either closes the panel, so changing mode is always one hold and one tap.

@module pencil.lib.modepicker
--]]--

local Blitbuffer = require("ffi/blitbuffer")
local Button = require("ui/widget/button")
local Device = require("device")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local InputContainer = require("ui/widget/container/inputcontainer")
local Size = require("ui/size")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")

local ok_ts, Toolset = pcall(require, "lib/toolset")
if not ok_ts then Toolset = require("toolset") end
local ok_tb, ToolBox = pcall(require, "lib/toolbox")
if not ok_tb then ToolBox = require("toolbox") end
local Swatch = ToolBox.Swatch

local Screen = Device.screen

local ModePicker = InputContainer:extend{
    name = "pencil_mode_picker",
    rows = nil,          -- { { id=, label=, colors = { { name=, color= } }, color_name= }, ... }
    current = nil,       -- id of the mode in use
    anchor_x = nil,      -- where the pen is (nil: bottom centre)
    anchor_y = nil,
    callback = nil,      -- function(id, color_name or nil)
    on_close = nil,      -- function(outcome): "picked" (callback follows), "dismissed" (tapped outside) or nil
    -- swallow every gesture so a stray swipe can't turn the page under us
    stop_events_propagation = true,
}

function ModePicker:init()
    local sw, sh = Screen:getWidth(), Screen:getHeight()
    local gap = Screen:scaleBySize(6)
    local row_gap = Screen:scaleBySize(10)
    local padding = Screen:scaleBySize(10)
    local margin = Screen:scaleBySize(10)
    local label_w = Screen:scaleBySize(120)
    local label_gap = Screen:scaleBySize(12)
    local border = Size.border.window

    local most = 0
    for _, row in ipairs(self.rows) do most = math.max(most, #row.colors) end
    local avail = sw - 2 * (margin + padding + border) - label_w - label_gap
    local size = Toolset.fitItemSize(most, avail, Screen:scaleBySize(38), gap, Screen:scaleBySize(20))
    local row_w = label_w + label_gap + most * size + math.max(0, most - 1) * gap

    self.swatches = {}
    self.buttons = {}
    local content = VerticalGroup:new{ align = "left" }
    for i, row in ipairs(self.rows) do
        local selected = row.id == self.current
        local button = Button:new{
            text = row.label,
            width = label_w,
            height = size - 2 * Size.border.thin,
            padding = 0,
            text_font_size = 18,
            bordersize = Size.border.thin,
            preselect = selected,
            show_parent = self,
            callback = function() self:pick(row.id) end,
        }
        self.buttons[row.id] = button
        local group = HorizontalGroup:new{ align = "center", button,
            HorizontalSpan:new{ width = label_gap } }
        for j, info in ipairs(row.colors) do
            if j > 1 then group[#group + 1] = HorizontalSpan:new{ width = gap } end
            local swatch = Swatch:new{
                kind = "color",
                size = size,
                color = info.color,
                -- The swatch keeps "Gray" as it is in night mode.
                value = info.is_gray and "Gray" or info.name,
                selected = info.name == row.color_name,
                callback = function() self:pick(row.id, info.name) end,
            }
            group[#group + 1] = swatch
            self.swatches[row.id .. "/" .. info.name] = swatch
        end
        if i > 1 then content[#content + 1] = VerticalSpan:new{ width = row_gap } end
        content[#content + 1] = group
    end
    -- Keeps the panel as wide as its widest row.
    content[#content + 1] = HorizontalSpan:new{ width = row_w }

    self.frame = FrameContainer:new{
        background = Blitbuffer.COLOR_WHITE,
        bordersize = border,
        padding = padding,
        content,
    }
    self[1] = self.frame
    local frame_size = self.frame:getSize()
    local x, y = Toolset.place(sw, sh, frame_size.w, frame_size.h, self.anchor_x, self.anchor_y,
        { gap = Screen:scaleBySize(30), margin = margin })
    self.dimen = Geom:new{ x = x, y = y, w = frame_size.w, h = frame_size.h }

    self.ges_events = {
        TapCloseOutside = { GestureRange:new{
            ges = "tap",
            range = Geom:new{ x = 0, y = 0, w = sw, h = sh },
        } },
    }
end

function ModePicker:pick(id, color_name)
    self.outcome = "picked"
    self:close()
    if self.callback then self.callback(id, color_name) end
end

function ModePicker:paintTo(bb)
    -- absolute placement: shown at (0, 0) and positioned by dimen
    self.frame:paintTo(bb, self.dimen.x, self.dimen.y)
end

function ModePicker:onTapCloseOutside(_, ges)
    if ges and ges.pos then
        local px, py = ges.pos.x, ges.pos.y
        if px >= self.dimen.x and px < self.dimen.x + self.dimen.w
                and py >= self.dimen.y and py < self.dimen.y + self.dimen.h then
            return true -- a miss between swatches
        end
    end
    self.outcome = "dismissed"
    self:close()
    return true
end

function ModePicker:close()
    if self._closed then return end
    UIManager:close(self, "ui", self.dimen)
end

-- However it was closed, let the plugin know exactly once.
function ModePicker:onCloseWidget()
    if self._closed then return end
    self._closed = true
    if self.on_close then self.on_close(self.outcome) end
end

return ModePicker
