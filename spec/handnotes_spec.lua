--[[--
Tests for handwritten notes: lib/handnotes.lua against real files, and the
canvas (lib/notecanvas.lua) with KOReader's widgets stubbed.

Run with: busted spec/handnotes_spec.lua
--]]--

package.path = package.path .. ";pencil.koplugin/?.lua"

local lfs = require("lfs")

local function permissive()
    return setmetatable({}, {
        __index = function() return permissive() end,
        __call = function() return permissive() end,
    })
end

local events, shown, closed, top

local function serialize(v)
    if type(v) == "table" then
        local out = {}
        for k, x in pairs(v) do out[#out + 1] = "[" .. serialize(k) .. "]=" .. serialize(x) end
        return "{" .. table.concat(out, ",") .. "}"
    end
    return type(v) == "string" and string.format("%q", v) or tostring(v)
end

local function makePath(path)
    if lfs.attributes(path, "mode") == "directory" then return true end
    makePath(path:match("^(.*)/[^/]+$"))
    return lfs.mkdir(path)
end

local function load_modules()
    for _, name in ipairs({
        "ffi/blitbuffer", "ui/widget/buttontable", "ui/widget/container/framecontainer",
        "ui/widget/linewidget", "ui/widget/textboxwidget", "ui/widget/verticalspan",
        "ui/widget/infomessage", "ui/time", "ui/widget/confirmbox",
    }) do package.loaded[name] = permissive() end
    package.loaded["ui/size"] = { padding = { large = 10 }, line = { medium = 2 } }
    package.loaded["ui/font"] = { getFace = function() return { size = 18 } end }
    package.loaded["logger"] = { dbg = function() end, info = function() end, warn = function() end, err = function() end }
    package.loaded["gettext"] = function(s) return s end
    package.loaded["ffi/util"] = { template = function(s, a) return (s:gsub("%%1", tostring(a))) end }
    package.loaded["util"] = { makePath = makePath }
    package.loaded["dump"] = serialize
    package.loaded["libs/libkoreader-lfs"] = lfs
    package.loaded["docsettings"] = { removeSidecarDir = function(dir) lfs.rmdir(dir) end }
    package.loaded["ui/event"] = { new = function(_, name, args) return { name = name, args = args } end }
    package.loaded["ui/geometry"] = { new = function(_, o) return o end }
    package.loaded["device"] = {
        hasKeys = function() return false end,
        screen = {
            getWidth = function() return 1264 end,
            getHeight = function() return 1680 end,
            scaleBySize = function(_, n) return n end,
            refreshUI = function() end,
        },
    }
    local verticalgroup = { new = function(_, o)
        o.getSize = function() return { w = 1264, h = 200 } end
        return o
    end }
    package.loaded["ui/widget/verticalgroup"] = verticalgroup
    local base = {}
    function base.extend(self, o) o.__index = o return setmetatable(o, { __index = self }) end
    function base.new(self, o)
        setmetatable(o, { __index = self })
        if o.init then o:init() end
        return o
    end
    function base.paintTo() end
    package.loaded["ui/widget/container/inputcontainer"] = base
    package.loaded["ui/widget/widget"] = base
    package.loaded["ui/uimanager"] = setmetatable({
        show = function(_, w) shown[#shown + 1] = w; top = w end,
        close = function(_, w)
            closed[#closed + 1] = w
            if w.onCloseWidget then w:onCloseWidget() end
        end,
    }, { __index = function(_, k)
        if k == "_window_stack" then return { { widget = top } } end
        return function() end
    end })
    for _, name in ipairs({ "handnotes", "notecanvas", "noteview" }) do package.loaded["lib/" .. name] = nil end
    return require("lib/handnotes")
end

local Geometry = require("lib/geometry")
local HandNotes, root, plugin, item

local function new_plugin()
    local p = { current_tool = "pen", side_colors = {} }
    for name, f in pairs(HandNotes) do p[name] = f end
    local annotations = {}
    p.ui = {
        annotation = { annotations = annotations },
        highlight = {
            writePdfAnnotation = function() end,
            deleteHighlight = function(_, index)
                p:forgetNoteInk(annotations[index])
                table.remove(annotations, index)
            end,
        },
        doc_settings = { saveSetting = function() end },
        handleEvent = function(_, ev) events[#events + 1] = ev end,
    }
    p.tool_settings = {
        pen = { width = 3, color_name = "Blue" },
        highlighter = { width = 20, color_name = "Yellow" },
        eraser = { width = 20 },
    }
    p.getSidecarDir = function() return root .. "/book.sdr" end
    p.strokeToSaveable = function(_, s)
        return { tool = s.tool, width = s.width, color_name = s.color_name, p = Geometry.packPoints(s.points) }
    end
    p.strokeFromSaved = function(_, s)
        return { tool = s.tool, width = s.width, color_name = s.color_name, points = Geometry.unpackPoints(s.p) }
    end
    p.setupStylusCallback = function(self) self.stylus_callback_registered = true end
    p.teardownStylusCallback = function(self) self.stylus_callback_registered = false end
    p.closeToolBox = function() end
    p.addRawPoint = function(self, x, y)
        table.insert(self.current_stroke.points, { x = x, y = y })
    end
    return p
end

local function stroke(...)
    return { tool = "pen", width = 3, color_name = "Black", points = Geometry.unpackPoints(table.concat({ ... }, " ")) }
end

local function exists(path) return lfs.attributes(path, "mode") == "file" end

describe("handwritten notes", function()
    before_each(function()
        events, shown, closed, top = {}, {}, {}, nil
        HandNotes = load_modules()
        root = os.tmpname()
        os.remove(root)
        lfs.mkdir(root)
        plugin = new_plugin()
        item = { datetime = "2026-12-15 10:20:30", drawer = "lighten", text = "some words" }
        plugin.ui.annotation.annotations[1] = item
    end)

    after_each(function()
        local function rm(path)
            for name in lfs.dir(path) do
                if name ~= "." and name ~= ".." then
                    local full = path .. "/" .. name
                    if lfs.attributes(full, "mode") == "directory" then rm(full) else os.remove(full) end
                end
            end
            lfs.rmdir(path)
        end
        rm(root)
    end)

    it("names ink after the annotation, safely for FAT", function()
        assert.are.equal("20261215102030", HandNotes.noteId(item))
        assert.is_nil(HandNotes.noteId({ datetime = item.datetime })) -- a page bookmark
        assert.is_nil(HandNotes.noteId({ datetime = "pencil_1_2", drawer = "lighten" }))
    end)

    it("becomes a KOReader note when saved, and reads back the same ink", function()
        assert.is_true(plugin:storeHandNote(item, { stroke(10, 20, 30, 40) }, 1264, 1480))
        assert.are.equal("Handwritten note", item.note)
        assert.are.equal(1, events[1].args.nb_notes_added)
        assert.are.equal(-1, events[1].args.nb_highlights_added)
        assert.is_true(plugin:hasHandNote(item))
        local ink = plugin:loadNoteInk(item)
        assert.are.equal(1264, ink.w)
        assert.are.same({ { x = 10, y = 20 }, { x = 30, y = 40 } }, ink.strokes[1].points)
        assert.is_false(exists(plugin:getNotePath(item) .. ".tmp"))
    end)

    it("doesn't count an edit as another note", function()
        plugin:storeHandNote(item, { stroke(1, 1) }, 100, 100)
        plugin:storeHandNote(item, { stroke(2, 2) }, 100, 100)
        assert.are.equal(2, #events)
        assert.is_nil(events[2].args.nb_notes_added)
    end)

    it("leaves typed notes alone", function()
        item.note = "typed"
        assert.is_false(plugin:hasHandNote(item))
    end)

    it("deleting the note removes the ink, so a typed note can take its place", function()
        plugin:storeHandNote(item, { stroke(1, 1) }, 100, 100)
        plugin:deleteNote(item)
        item.note = "typed"
        assert.is_false(plugin:hasHandNote(item))
    end)

    it("keeps the ink of a deleted highlight until the book closes", function()
        plugin:storeHandNote(item, { stroke(1, 1) }, 100, 100)
        local path = plugin:getNotePath(item)
        plugin.ui.highlight:deleteHighlight(1)
        assert.is_true(exists(path))
        plugin:purgeRemovedNotes()
        assert.is_false(exists(path))
    end)

    it("keeps the ink when the highlight came back", function()
        plugin:storeHandNote(item, { stroke(1, 1) }, 100, 100)
        plugin.ui.highlight:deleteHighlight(1)
        plugin.ui.annotation.annotations[1] = item
        plugin:purgeRemovedNotes()
        assert.is_true(plugin:hasHandNote(item))
    end)

    it("doesn't read or overwrite a note from a newer version", function()
        makePath(plugin:getNotesDir())
        item.note = "Handwritten note"
        local path = plugin:getNotePath(item)
        local f = io.open(path, "w")
        f:write("return { version = 99, strokes = {} }")
        f:close()
        assert.is_nil(plugin:loadNoteInk(item))
        plugin:editHandNote(1)
        assert.is_falsy(plugin.note_canvas)
    end)

    describe("canvas", function()
        local canvas
        local function open(opts)
            plugin:editHandNote(1, opts)
            canvas = plugin.note_canvas
        end
        -- The ink area starts at y = 200.
        local function write(tool, ...)
            local coords = { ... }
            for i = 1, #coords, 2 do canvas:handlePen(true, coords[i], coords[i + 1], tool) end
            return canvas:handlePen(false)
        end

        it("saves what was written, relative to the ink area", function()
            open({ is_new = true })
            assert.is_true(write("pen", 100, 300, 150, 350))
            canvas:save()
            assert.is_falsy(plugin.note_canvas)
            assert.are.same({ { x = 100, y = 100 }, { x = 150, y = 150 } },
                plugin:loadNoteInk(item).strokes[1].points)
        end)

        it("leaves taps on the buttons to KOReader", function()
            open({ is_new = true })
            assert.is_false(canvas:handlePen(true, 100, 50, "pen"))
            assert.is_false(canvas:handlePen(true, 100, 400, "pen")) -- slid into the ink area
            assert.is_false(canvas:handlePen(false))
            assert.are.equal(0, #canvas.strokes)
        end)

        it("leaves the pen to a dialog above it", function()
            open({ is_new = true })
            top = {}
            assert.is_false(canvas:handlePen(true, 100, 400, "pen"))
        end)

        it("keeps a stroke inside the ink area", function()
            open({ is_new = true })
            write("pen", 100, 300, 100, 20)
            assert.is_true(canvas.strokes[1].points[2].y >= 0)
        end)

        it("erases with the eraser end and undoes it", function()
            open({ is_new = true })
            write("pen", 100, 300, 150, 300)
            write("pen", 100, 900, 150, 900)
            write("eraser", 120, 900, 150, 905)
            assert.are.equal(1, #canvas.strokes)
            canvas:undo()
            assert.are.equal(2, #canvas.strokes)
            canvas:clear()
            assert.are.equal(0, #canvas.strokes)
            canvas:undo()
            canvas:undo()
            assert.are.equal(1, #canvas.strokes)
        end)

        it("writes even when the page's tool is the eraser, and gives it back", function()
            plugin.current_tool = "eraser"
            open({ is_new = true })
            write("pen", 100, 300)
            assert.are.equal(1, #canvas.strokes)
            canvas:save()
            assert.are.equal("eraser", plugin.current_tool)
        end)

        it("cancelling a new note removes its highlight", function()
            open({ is_new = true })
            canvas:cancel()
            assert.are.equal(0, #plugin.ui.annotation.annotations)
            assert.is_falsy(plugin.note_canvas)
        end)

        it("cancelling on an existing highlight keeps it", function()
            open()
            canvas:cancel()
            assert.are.equal(1, #plugin.ui.annotation.annotations)
            assert.is_nil(item.note)
        end)

        it("cancelling an edit brings back the old ink, even after an autosave", function()
            plugin:storeHandNote(item, { stroke(1, 2) }, 1264, 1480)
            open()
            write("pen", 100, 300)
            plugin:commitOpenNote()
            assert.are.equal(2, #plugin:loadNoteInk(item).strokes)
            package.loaded["ui/widget/confirmbox"] = { new = function(_, o) o.ok_callback() return o end }
            canvas:cancel()
            local ink = plugin:loadNoteInk(item)
            assert.are.equal(1, #ink.strokes)
            assert.are.same({ { x = 1, y = 2 } }, ink.strokes[1].points)
        end)

        it("saving an emptied note deletes it", function()
            plugin:storeHandNote(item, { stroke(1, 2) }, 1264, 1480)
            open()
            canvas:clear()
            canvas:save()
            assert.is_nil(item.note)
            assert.is_false(exists(plugin:getNotePath(item)))
        end)

        it("stays open when saving fails", function()
            open({ is_new = true })
            write("pen", 100, 300)
            canvas.on_commit = function() return false end
            canvas:save()
            assert.is_truthy(plugin.note_canvas)
            assert.are.equal(1, #canvas.strokes)
        end)

        it("leaves the stylus as it was when Pencil is off", function()
            plugin.stylus_callback_registered = false
            open({ is_new = true })
            assert.is_true(plugin.stylus_callback_registered)
            canvas:save()
            assert.is_false(plugin.stylus_callback_registered)
        end)
    end)

    it("shrinks ink to fit the view, never enlarges it", function()
        local NoteView = require("lib/noteview")
        local big = NoteView:new{ strokes = { stroke(100, 100, 1100, 100) }, width = 520, max_height = 500 }
        local pts = big.scaled[1].points
        assert.is_true(pts[2].x - pts[1].x <= 500)
        local small = NoteView:new{ strokes = { stroke(100, 100, 150, 100) }, width = 520, max_height = 500 }
        pts = small.scaled[1].points
        assert.are.equal(50, pts[2].x - pts[1].x)
    end)
end)
