--[[--
Side button modes for the Pencil plugin, mixed into it by main.lua.

Holding the side button and dragging across text does one of the things in
lib/sidemodes.lua. A panel (lib/modepicker.lua) chooses which, and in which
color:
- Keeping the pen still at the end of the drag opens it for that selection only.
- Keeping it still before dragging opens it to set what a plain drag does.

@module pencil.lib.sidebutton
--]]--

local UIManager = require("ui/uimanager")
local logger = require("logger")
local _ = require("gettext")
local T = require("ffi/util").template

local ok_modes, SideModes = pcall(require, "lib/sidemodes")
if not ok_modes then SideModes = require("sidemodes") end

local TOOL_TYPE_ERASER = 2
local TOOL_TYPE_HIGHLIGHTER = 3

local END_HOLD_TOLERANCE = 15 -- pixels the pen can move while "still"

-- KOReader's highlight colors, in its order. Read from ReaderHighlight when
-- possible, since user patches can add to them.
local FALLBACK_COLORS = {
    "red", "orange", "yellow", "green", "olive", "cyan", "blue", "purple", "gray",
}

local SideButton = {}

local function modeName(mode)
    if mode == SideModes.NOTE then return _("Note") end
    if mode == SideModes.HAND_NOTE then return _("Hand note") end
    if mode == SideModes.SELECT then return _("Select") end
    return _("Highlight")
end

-- Is this pen sample made with the side button held?
function SideButton:isSideButtonTool(tool)
    if self.swap_eraser_and_highlighter then
        return tool == TOOL_TYPE_ERASER
    end
    return tool == TOOL_TYPE_HIGHLIGHTER
end

-- Does dragging with the side button select text? Always, except that the
-- Highlight mode draws with the marker unless "Text highlight" is on.
function SideButton:sideButtonSelectsText()
    return self.experimental_text_highlight == true
        or SideModes.normalizeMode(self.side_mode) ~= SideModes.HIGHLIGHT
end

-- What the current text selection should become once the pen lifts.
function SideButton:getSelectionMode()
    local rh = self.ui and self.ui.highlight
    -- Picking the end of a long selection started with KOReader's "Select"
    -- button: only its own menu can finish that.
    if rh and rh.select_mode then return SideModes.SELECT end
    return SideModes.normalizeMode(self.side_mode)
end

-- Follow a pen held still on the page, so that holding it long enough opens
-- the side button panel (see checkColorPickerTrigger).
function SideButton:trackSideHold(x, y)
    local time = require("ui/time")
    self.side_contact = true
    self.color_picker_start_x = x
    self.color_picker_start_y = y
    self.color_picker_start_time = time.now()
    self:scheduleColorPickerCheck()
end

-- Follow the pen while it extends a selection, to notice it resting.
function SideButton:trackEndHold(x, y)
    local rh = self.ui and self.ui.highlight
    -- In a page corner, holding still scrolls on (see extendTextHighlight). A
    -- selection started with KOReader's "Select" button has only one ending.
    if not rh or rh.was_in_some_corner or rh.select_mode then
        self:cancelEndHold()
        return
    end
    local hold = self.end_hold
    if hold and math.abs(x - hold.x) <= END_HOLD_TOLERANCE
            and math.abs(y - hold.y) <= END_HOLD_TOLERANCE then
        return
    end
    local time = require("ui/time")
    if hold then
        hold.x, hold.y, hold.since = x, y, time.now()
        return
    end
    hold = { x = x, y = y, since = time.now() }
    self.end_hold = hold
    -- A pen at rest may send nothing, so look at the clock instead.
    hold.check = function()
        if self.end_hold ~= hold then return end
        if rh.was_in_some_corner then
            self.end_hold = nil
        elseif time.to_ms(time.now() - hold.since) >= self.side_end_hold_ms then
            self:showSelectionPicker(hold.x, hold.y)
        else
            UIManager:scheduleIn(0.1, hold.check)
        end
    end
    UIManager:scheduleIn(0.1, hold.check)
end

function SideButton:cancelEndHold()
    if not self.end_hold then return end
    UIManager:unschedule(self.end_hold.check)
    self.end_hold = nil
end

-- Drop the selection being made without saving anything.
function SideButton:cancelTextHighlight()
    self:cancelEndHold()
    self.extend_pending = nil
    self:flushTextHighlight(true)
    if not self.highlighting then return end
    self:_clearTempSelection()
    local rh = self.ui and self.ui.highlight
    if rh then
        if rh._resetHoldTimer then pcall(rh._resetHoldTimer, rh, true) end
        if rh.clear then pcall(rh.clear, rh) end
    end
    self.highlighting = false
    self.pen_down = false
end

-- Turn the finished selection into what the mode asks for. Called on pen lift
-- with a selection in ReaderHighlight, while it's still shown.
function SideButton:applySelectionMode(mode)
    local rh = self.ui.highlight
    -- Anything that opens now keeps us from seeing the side button go up.
    if mode ~= SideModes.HIGHLIGHT then self.side_button_down = false end

    if mode == SideModes.SELECT then
        -- As if a finger had been lifted: a dictionary lookup for one word, the
        -- usual menu otherwise. KOReader clears the selection when that closes.
        UIManager:nextTick(function()
            local ok, err = pcall(rh.onHoldRelease, rh)
            if not ok then
                logger.warn("Pencil: onHoldRelease failed:", tostring(err))
                pcall(rh.clear, rh)
            end
        end)
        return true -- keep the selection
    end

    rh.selected_text.color = self.side_colors and self.side_colors[mode]
    -- saveHighlight(false) builds the annotation from selected_text and adds it,
    -- handling the PDF/EPUB difference. It emits AnnotationsModified itself.
    local ok, index = pcall(rh.saveHighlight, rh, false)
    if not ok then
        logger.warn("Pencil: saveHighlight failed:", tostring(index))
        return false
    end
    if index and mode == SideModes.NOTE then
        UIManager:nextTick(function() rh:editNote(index, true) end)
    elseif index and mode == SideModes.HAND_NOTE then
        UIManager:nextTick(function() self:editHandNote(index, { is_new = true }) end)
    end
    return false
end

-- Does this mode draw with the marker? Never for a selection already made.
function SideButton:isMarkerMode(mode, for_selection)
    return mode == SideModes.HIGHLIGHT and not for_selection
        and not self.experimental_text_highlight
end

-- The colors a mode can have: { { name=, label=, color= }, ... }
function SideButton:getSideModeColors(mode, for_selection)
    if not SideModes.hasColor(mode) then return {} end
    if self:isMarkerMode(mode, for_selection) then
        return self.highlight_colors -- the marker's own
    end
    local Blitbuffer = require("ffi/blitbuffer")
    local rh = self.ui and self.ui.highlight
    local names = {}
    if rh and type(rh.highlight_colors) == "table" then
        for _i, color in ipairs(rh.highlight_colors) do names[#names + 1] = color[2] end
    end
    if #names == 0 then names = FALLBACK_COLORS end
    local lighten = G_reader_settings:readSetting("highlight_lighten_factor") or 0.2
    local colors = {}
    for _i, name in ipairs(names) do
        -- Not rh:getHighlightColor, which inverts for night mode: the swatches
        -- do that themselves. Gray isn't a named color.
        local color = Blitbuffer.colorFromName(name)
        colors[#colors + 1] = {
            name = name,
            color = color or Blitbuffer.gray(lighten),
            is_gray = not color, -- comparing a color with nil crashes
        }
    end
    return colors
end

function SideButton:getSideModeColor(mode, for_selection)
    if not SideModes.hasColor(mode) then return nil end
    if self:isMarkerMode(mode, for_selection) then
        return self.tool_settings.highlighter.color_name
    end
    local view = self.ui and self.ui.view
    return self.side_colors[mode]
        or (view and view.highlight and view.highlight.saved_color)
end

function SideButton:setSideMode(mode, color)
    self.side_mode = SideModes.normalizeMode(mode)
    if color and SideModes.hasColor(mode) then
        if self:isMarkerMode(mode) then
            local value = self:findColor("highlighter", color)
            if value then
                self.tool_settings.highlighter.color = value
                self.tool_settings.highlighter.color_name = color
            end
        else
            self.side_colors[mode] = color
        end
    end
    self:saveSettings()
end

function SideButton:loadModePickerClass()
    local ok, mod = pcall(require, "lib/modepicker")
    if not ok then
        local err = mod
        ok, mod = pcall(require, "modepicker")
        if not ok then logger.err("Pencil: side button panel failed to load:", err) end
    end
    return ok and mod or nil
end

function SideButton:openModePicker(ModePicker, opts)
    local rows = {}
    for _i, mode in ipairs(SideModes.ORDER) do
        rows[#rows + 1] = {
            id = mode,
            label = modeName(mode),
            colors = self:getSideModeColors(mode, opts.for_selection),
            color_name = self:getSideModeColor(mode, opts.for_selection),
        }
    end
    self.color_picker_showing = true
    local picker = ModePicker:new{
        rows = rows,
        current = opts.current,
        anchor_x = opts.x,
        anchor_y = opts.y,
        callback = opts.callback,
        on_close = function(outcome)
            self.side_mode_picker = nil
            self.color_picker_showing = false
            if opts.on_close then opts.on_close(outcome) end
        end,
    }
    self.side_mode_picker = picker
    UIManager:show(picker, "ui", picker.dimen)
end

-- Open the panel for the selection just made. What's picked applies to it
-- alone: the next plain drag does what it did before. Only colors are kept.
function SideButton:showSelectionPicker(x, y)
    self:cancelEndHold()
    local rh = self.ui and self.ui.highlight
    if not self.highlighting or self.color_picker_showing then return end
    self:flushTextHighlight(true)
    if not (rh and rh.selected_text and rh.selected_text.pos0 and rh.selected_text.pos1) then return end
    local ModePicker = self:loadModePickerClass()
    if not ModePicker then return end

    -- The pen is still down. Ignore the rest of this contact, and the side
    -- button going up; the selection stays on the page under the panel.
    self.swallow_contact = true
    self.highlighting = false
    self.pen_down = false
    self.side_button_down = false
    if rh._resetHoldTimer then pcall(rh._resetHoldTimer, rh, true) end

    self:openModePicker(ModePicker, {
        for_selection = true,
        x = x,
        y = y,
        callback = function(mode, color)
            if color then
                self.side_colors[mode] = color
                self:saveSettings()
            end
            self:finishTextHighlight(mode)
        end,
        on_close = function(outcome)
            if outcome == "picked" then return end -- the callback follows
            if outcome == "dismissed" then
                -- Tapped outside: as if the panel had never opened.
                self:finishTextHighlight()
            else
                self.highlighting = true
                self:cancelTextHighlight()
            end
        end,
    })
end

-- Open the panel to choose what a plain drag does, near (x, y), or at the
-- bottom of the screen without a point.
function SideButton:showSideModePicker(x, y)
    if self.color_picker_showing then return end
    local ModePicker = self:loadModePickerClass()
    if not ModePicker then return end

    -- The pen is still down: what it did so far was opening the panel. Ignore
    -- the rest of this contact, and the side button going up.
    if self.pen_down then self.swallow_contact = true end
    self:cancelTextHighlight()
    self:discardCurrentStroke()
    self.pen_down = false
    self.side_button_down = false

    self:openModePicker(ModePicker, {
        current = SideModes.normalizeMode(self.side_mode),
        x = x,
        y = y,
        callback = function(mode, color)
            self:setSideMode(mode, color)
            self:showToast(T(_("Side button: %1"), modeName(mode)))
        end,
    })
end

function SideButton:closeSideModePicker()
    if self.side_mode_picker then self.side_mode_picker:close() end
end

function SideButton:genSideButtonMenu()
    local items = {}
    for _i, mode in ipairs(SideModes.ORDER) do
        items[#items + 1] = {
            text = modeName(mode),
            radio = true,
            checked_func = function()
                return SideModes.normalizeMode(self.side_mode) == mode
            end,
            callback = function() self:setSideMode(mode) end,
        }
    end
    items[#items].separator = true
    items[#items + 1] = {
        text = _("Choose mode and colors"),
        help_text = _("Opens the side button panel, to choose what a plain drag does. You can also open it on the page: hold the side button and keep the pen still for half a second before dragging.\n\nTo choose for one selection only, keep the pen still at the end of the drag instead."),
        callback = function()
            -- after the menu has closed, so it isn't painted over
            UIManager:scheduleIn(0.2, function() self:showSideModePicker() end)
        end,
    }
    items[#items + 1] = {
        text_func = function()
            return T(_("Hold at the end of a selection: %1 s"),
                string.format("%.1f", self.side_end_hold_ms / 1000))
        end,
        help_text = _("How long to keep the pen still at the end of a selection before the panel opens. Make it longer if the panel opens while you wait for the screen to catch up."),
        keep_menu_open = true,
        callback = function(touchmenu_instance)
            local SpinWidget = require("ui/widget/spinwidget")
            UIManager:show(SpinWidget:new{
                title_text = _("Hold at the end of a selection"),
                value = self.side_end_hold_ms / 1000,
                value_min = 0.5,
                value_max = 3,
                value_step = 0.1,
                value_hold_step = 0.5,
                precision = "%.1f",
                unit = "s",
                default_value = SideModes.END_HOLD_MS / 1000,
                callback = function(spin)
                    self.side_end_hold_ms = SideModes.normalizeEndHold(spin.value * 1000)
                    self:saveSettings()
                    if touchmenu_instance then touchmenu_instance:updateItems() end
                end,
            })
        end,
    }
    return {
        text_func = function()
            return T(_("Side button: %1"), modeName(SideModes.normalizeMode(self.side_mode)))
        end,
        help_text = _("What holding the stylus side button while dragging across text does:\n\nHighlight: highlight the text\nNote: highlight it and type a note\nHand note: highlight it and write a note by hand\nSelect: select it and show KOReader's usual menu\n\nKeep the pen still at the end of the drag to choose something else for that selection only."),
        sub_item_table = items,
    }
end

return SideButton
