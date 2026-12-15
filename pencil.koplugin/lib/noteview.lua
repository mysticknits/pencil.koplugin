--[[--
A handwritten note's ink, cropped and scaled down to fit a dialog.

@module pencil.lib.noteview
--]]--

local Device = require("device")
local Geom = require("ui/geometry")
local Widget = require("ui/widget/widget")

local ok_geom, PencilGeometry = pcall(require, "lib/geometry")
if not ok_geom then PencilGeometry = require("geometry") end

local Screen = Device.screen

local NoteView = Widget:extend{
    plugin = nil,
    strokes = nil,
    width = nil,       -- of the widget; the ink is centered in it
    max_height = nil,
    not_focusable = true, -- for ButtonDialog:addWidget
}

function NoteView:init()
    local margin = Screen:scaleBySize(10)
    local bbox
    for _, stroke in ipairs(self.strokes) do
        local b = PencilGeometry.computeStrokeBbox(stroke)
        if b then
            b = PencilGeometry.bboxExpand(b, math.ceil((stroke.width or 3) / 2))
            bbox = bbox and PencilGeometry.bboxUnion(bbox, b) or b
        end
    end
    bbox = bbox or { x0 = 0, y0 = 0, x1 = 1, y1 = 1 }
    local ink_w, ink_h = math.max(1, bbox.x1 - bbox.x0), math.max(1, bbox.y1 - bbox.y0)
    -- Written size unless it doesn't fit: handwriting blown up looks odd.
    local scale = math.min(1, (self.width - 2 * margin) / ink_w, (self.max_height - 2 * margin) / ink_h)
    self.scaled = NoteView.scaleStrokes(self.strokes, scale, -bbox.x0, -bbox.y0)
    self.ink_x = math.floor((self.width - ink_w * scale) / 2)
    self.ink_y = margin
    self.dimen = Geom:new{ x = 0, y = 0, w = self.width, h = math.ceil(ink_h * scale) + 2 * margin }
end

-- Copies of strokes moved by (dx, dy), then scaled.
function NoteView.scaleStrokes(strokes, scale, dx, dy)
    local out = {}
    for i, stroke in ipairs(strokes) do
        local points = {}
        for j, p in ipairs(stroke.points) do
            points[j] = {
                x = math.floor((p.x + dx) * scale + 0.5),
                y = math.floor((p.y + dy) * scale + 0.5),
            }
        end
        out[i] = {
            tool = stroke.tool,
            width = math.max(1, math.floor((stroke.width or 3) * scale + 0.5)),
            color = stroke.color,
            color_name = stroke.color_name,
            alpha = stroke.alpha,
            datetime = stroke.datetime,
            points = points,
        }
    end
    return out
end

function NoteView:getSize()
    return self.dimen
end

function NoteView:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    for _, stroke in ipairs(self.scaled) do
        self.plugin:renderStrokeOffset(bb, stroke, x + self.ink_x, y + self.ink_y)
    end
end

return NoteView
