--[[--
The side button's modes: what holding the stylus side button and dragging
across text does. Pure logic, no KOReader dependencies, unit-tested with busted
(see spec/sidemodes_spec.lua).

@module pencil.lib.sidemodes
--]]--

local SideModes = {}

SideModes.HIGHLIGHT = "highlight"  -- save a highlight
SideModes.NOTE = "note"            -- save a highlight, type its note
SideModes.HAND_NOTE = "hand_note"  -- save a highlight, write its note by hand
SideModes.SELECT = "select"        -- only select, like a finger long-press

-- In the order they're offered.
SideModes.ORDER = {
    SideModes.HIGHLIGHT, SideModes.NOTE, SideModes.HAND_NOTE, SideModes.SELECT,
}

local known = {}
for _, id in ipairs(SideModes.ORDER) do known[id] = true end

-- Select saves nothing, so it has no color.
function SideModes.hasColor(mode)
    return known[mode] == true and mode ~= SideModes.SELECT
end

-- A mode read from the settings file, or the default when it isn't one.
function SideModes.normalizeMode(saved)
    return known[saved] and saved or SideModes.HIGHLIGHT
end

-- Per-mode highlight colors read from the settings file, without anything that
-- isn't a color (`valid_colors`: name -> true) of a mode that has one. A mode
-- that isn't in the result uses KOReader's own default highlight color.
function SideModes.normalizeColors(saved, valid_colors)
    local out = {}
    if type(saved) ~= "table" then return out end
    for _, mode in ipairs(SideModes.ORDER) do
        local color = saved[mode]
        if SideModes.hasColor(mode) and type(color) == "string"
                and (not valid_colors or valid_colors[color]) then
            out[mode] = color
        end
    end
    return out
end

-- How long the pen rests at the end of a selection before the panel opens.
-- Longer than the hold before a drag: people slow down to aim at the last
-- word, and wait for the e-ink screen to show what's selected.
SideModes.END_HOLD_MS = 1000

function SideModes.normalizeEndHold(ms)
    if type(ms) ~= "number" then return SideModes.END_HOLD_MS end
    return math.max(500, math.min(3000, math.floor(ms + 0.5)))
end

return SideModes
