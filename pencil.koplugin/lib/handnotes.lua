--[[--
Handwritten notes for the Pencil plugin, mixed into it by main.lua.

A handwritten note is an ordinary KOReader note on a text highlight, whose note
text just says it's handwritten. So it counts, sorts, filters and exports as a
note, gets KOReader's note marker, and is deleted with its highlight. The ink
is in a file of its own, pencil_notes/<id>.lua in the book's sidecar folder,
where the id is the annotation's creation time: KOReader's own identity for an
annotation, which it keeps when a highlight is changed or extended.

Opening such a note, from the page or the bookmark list, shows the ink where
KOReader would show the text. That takes a few hooks on ReaderHighlight and
ReaderBookmark, which leave every other annotation alone.

@module pencil.lib.handnotes
--]]--

local Event = require("ui/event")
local UIManager = require("ui/uimanager")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local _ = require("gettext")
local T = require("ffi/util").template

local NOTES_DIR = "pencil_notes"
local NOTES_PATH_SETTING = "pencil_notes_path"
local NOTE_FILE_VERSION = 1

local HandNotes = {}

-- The plugin of the open book, for the class-level hooks below.
local active
local hooks_installed = false

local function loadWidget(name)
    local ok, mod = pcall(require, "lib/" .. name)
    if not ok then
        local err = mod
        ok, mod = pcall(require, name)
        if not ok then logger.err("Pencil: failed to load", name, err) end
    end
    return ok and mod or nil
end

------------------------------------------------------------------------------
-- Ink files
------------------------------------------------------------------------------

-- "2026-12-15 10:20:30" -> "20261215102030" (no colons: the Kobo's storage is
-- FAT). nil for annotations that can't have a handwritten note.
function HandNotes.noteId(item)
    if type(item) ~= "table" or type(item.datetime) ~= "string" then return nil end
    if not item.drawer then return nil end -- page bookmark
    local id = item.datetime:gsub("%D", "")
    return #id == 14 and id or nil
end

function HandNotes:getNotesDir()
    local sidecar_dir = self:getSidecarDir()
    return sidecar_dir and sidecar_dir .. "/" .. NOTES_DIR
end

function HandNotes:getNotePath(item)
    local id, dir = HandNotes.noteId(item), self:getNotesDir()
    return id and dir and dir .. "/" .. id .. ".lua"
end

function HandNotes:hasHandNote(item)
    if not item or not item.note then return false end
    local path = self:getNotePath(item)
    return path ~= nil and lfs.attributes(path, "mode") == "file"
end

-- Write a note's ink: strokes relative to a canvas of w x h. Returns true, or
-- nil and an error; a failed write leaves the previous file as it was.
function HandNotes:saveNoteInk(item, strokes, w, h)
    local path = self:getNotePath(item)
    if not path then return nil, "no place to save to" end
    local dir = self:getNotesDir()
    if lfs.attributes(dir, "mode") ~= "directory" then
        local made, err = require("util").makePath(dir)
        if not made then return nil, err end
    end
    local data = { version = NOTE_FILE_VERSION, w = w, h = h, strokes = {} }
    for i, stroke in ipairs(strokes) do
        data.strokes[i] = self:strokeToSaveable(stroke)
    end
    local tmp = path .. ".tmp"
    local f, err = io.open(tmp, "w")
    if not f then return nil, err end
    local written, write_err = f:write("return ", require("dump")(data), "\n")
    local closed, close_err = f:close()
    if not (written and closed) then
        os.remove(tmp)
        return nil, write_err or close_err
    end
    local renamed, rename_err = os.rename(tmp, path)
    if not renamed then
        os.remove(tmp)
        return nil, rename_err
    end
    if self.ui.doc_settings then
        self.ui.doc_settings:saveSetting(NOTES_PATH_SETTING, dir)
    end
    return true
end

-- Returns { strokes=, w=, h= }, or nil when there's none this version can read.
function HandNotes:loadNoteInk(item)
    local path = self:getNotePath(item)
    if not path or lfs.attributes(path, "mode") ~= "file" then return nil end
    local ok, data = pcall(dofile, path)
    if not ok or type(data) ~= "table" or type(data.strokes) ~= "table" then
        logger.warn("Pencil: can't read handwritten note", path, tostring(data))
        return nil
    end
    if type(data.version) == "number" and data.version > NOTE_FILE_VERSION then
        logger.warn("Pencil: handwritten note is from a newer Pencil", path)
        return nil
    end
    local strokes = {}
    for _i, saved in ipairs(data.strokes) do
        strokes[#strokes + 1] = self:strokeFromSaved(saved)
    end
    return { strokes = strokes, w = data.w, h = data.h }
end

-- The note was deleted but its highlight stays.
function HandNotes:removeNoteInk(item)
    if self:hasHandNote(item) then os.remove(self:getNotePath(item)) end
end

-- A highlight with a note was deleted. The ink stays on disk until the book is
-- closed, so that undoing an erased highlight brings the note back whole.
function HandNotes:forgetNoteInk(item)
    local id = HandNotes.noteId(item)
    if id and self:hasHandNote(item) then
        self.removed_notes = self.removed_notes or {}
        self.removed_notes[id] = self:getNotePath(item)
    end
end

-- Remove the ink of the highlights deleted while the book was open, unless an
-- annotation uses it again (undo, or a highlight that was extended).
function HandNotes:purgeRemovedNotes()
    if not self.removed_notes then return end
    local annotations = self.ui.annotation and self.ui.annotation.annotations
    if not annotations then return end
    for _i, item in ipairs(annotations) do
        local id = item.note and HandNotes.noteId(item)
        if id then self.removed_notes[id] = nil end
    end
    for _id, path in pairs(self.removed_notes) do os.remove(path) end
    self.removed_notes = nil
end

-- Bring the notes to where this book's metadata is kept now, after the book
-- was renamed or "Book metadata location" changed (see
-- migrateStrokesFileIfNeeded, which does the same for the ink on the page).
function HandNotes:migrateNotesIfNeeded()
    local current = self:getNotesDir()
    local settings = self.ui and self.ui.doc_settings
    if not current or not settings then return end
    if lfs.attributes(current, "mode") == "directory" then return end
    local previous = self:findPreviousSidecarEntry(current, NOTES_PATH_SETTING, NOTES_DIR, "directory")
    if not previous then return end
    require("util").makePath(current:match("^(.*)/[^/]+$"))
    local moved, err = self.moveDir(previous, current)
    if not moved then
        logger.warn("Pencil: failed to move handwritten notes from", previous, "error:", err)
        return
    end
    settings:saveSetting(NOTES_PATH_SETTING, current)
    logger.info("Pencil: moved handwritten notes from", previous, "to", current)
    -- Only removes the folder if that left it empty.
    pcall(require("docsettings").removeSidecarDir, previous:match("^(.*)/[^/]+$"))
end

------------------------------------------------------------------------------
-- Writing
------------------------------------------------------------------------------

-- Open the canvas for the annotation at `index`.
-- opts.is_new: the highlight was only made for this note, so cancelling
-- removes it, like KOReader does for a typed note.
-- opts.callback: called after the note was saved or deleted.
function HandNotes:editHandNote(index, opts)
    opts = opts or {}
    local item = self.ui.annotation.annotations[index]
    if not item or self.note_canvas then return end
    local NoteCanvas = loadWidget("notecanvas")
    if not NoteCanvas then return end

    local existing = item.note and self:loadNoteInk(item)
    if not existing and self:hasHandNote(item) then
        -- Never write over ink we can't read.
        local InfoMessage = require("ui/widget/infomessage")
        UIManager:show(InfoMessage:new{
            text = _("This handwritten note can't be read. It may be from a newer version of Pencil."),
        })
        return
    end

    -- Writing needs the stylus even while Pencil is turned off.
    local had_callback = self.stylus_callback_registered
    self:setupStylusCallback()
    -- Always start with something that writes, and leave the page's tool alone.
    local page_tool, page_prev_tool = self.current_tool, self.prev_tool_state
    if page_tool == "eraser" then self.current_tool = "pen" end

    local canvas
    canvas = NoteCanvas:new{
        plugin = self,
        quote = item.text,
        ink = existing,
        on_commit = function(strokes, w, h)
            return self:storeHandNote(item, strokes, w, h)
        end,
        on_revert = function()
            if existing then
                self:saveNoteInk(item, existing.strokes, existing.w, existing.h)
            elseif opts.is_new then
                self:removeAnnotation(item)
            else
                self:deleteNote(item)
            end
        end,
        on_close = function()
            self.note_canvas = nil
            self.current_tool, self.prev_tool_state = page_tool, page_prev_tool
            if not had_callback then self:teardownStylusCallback() end
            UIManager:setDirty(self.ui.dialog or self.view, "ui")
            if opts.callback then opts.callback() end
        end,
    }
    self.note_canvas = canvas
    UIManager:show(canvas, "flashui")
end

-- Save the canvas into the annotation. No strokes means no note, as saving an
-- empty typed note does. Returns true, or false after telling the user.
function HandNotes:storeHandNote(item, strokes, w, h)
    if #strokes == 0 then
        self:deleteNote(item)
        return true
    end
    local ok, err = self:saveNoteInk(item, strokes, w, h)
    if not ok then
        logger.err("Pencil: failed to save handwritten note:", err)
        local InfoMessage = require("ui/widget/infomessage")
        UIManager:show(InfoMessage:new{
            text = T(_("The note could not be saved: %1"), tostring(err)),
        })
        return false
    end
    if item.note then
        self.ui:handleEvent(Event:new("AnnotationsModified", { item }))
    else
        item.note = _("Handwritten note")
        self.ui.highlight:writePdfAnnotation("content", item, item.note)
        self.ui:handleEvent(Event:new("AnnotationsModified",
            { item, nb_highlights_added = -1, nb_notes_added = 1 }))
    end
    return true
end

function HandNotes:deleteNote(item)
    if not item.note then return end
    self:removeNoteInk(item)
    item.note = nil
    self.ui.highlight:writePdfAnnotation("content", item, "")
    self.ui:handleEvent(Event:new("AnnotationsModified",
        { item, nb_highlights_added = 1, nb_notes_added = -1 }))
    UIManager:setDirty(self.ui.dialog or self.view, "ui")
end

function HandNotes:getAnnotationIndex(item)
    for i, other in ipairs(self.ui.annotation.annotations) do
        if other == item then return i end
    end
end

function HandNotes:removeAnnotation(item)
    local index = self:getAnnotationIndex(item)
    if index then self.ui.highlight:deleteHighlight(index) end
end

-- Keep what's on an open canvas without closing it: the book is being saved,
-- or the device is going to sleep.
function HandNotes:commitOpenNote()
    if self.note_canvas then self.note_canvas:commit() end
end

------------------------------------------------------------------------------
-- Reading
------------------------------------------------------------------------------

-- Show a handwritten note: the ink, above the buttons KOReader has for a typed
-- one. `list_item` is set when opened from the bookmark list.
-- Returns false if its ink can't be shown.
function HandNotes:showHandNote(index, list_item)
    local item = self.ui.annotation.annotations[index]
    local ink = item and self:loadNoteInk(item)
    local NoteView = ink and loadWidget("noteview")
    if not NoteView then return false end

    local ButtonDialog = require("ui/widget/buttondialog")
    local Screen = require("device").screen
    local rh, bookmark = self.ui.highlight, self.ui.bookmark
    local dialog
    local function button(text, callback)
        return { text = text, callback = function()
            UIManager:close(dialog)
            callback()
        end }
    end

    local edit = button(_("Edit note"), function()
        if list_item then
            bookmark:setBookmarkNote(list_item, nil, nil, function() end)
        else
            self:editHandNote(index)
        end
    end)
    local buttons
    if list_item then
        buttons = {
            {
                button(_("Details"), function()
                    self.show_plain_details = true -- see installNoteHooks
                    bookmark:showBookmarkDetails(list_item)
                    self.show_plain_details = nil
                end),
                edit,
            },
            {
                button(_("Go to bookmark"), function()
                    self.ui.link:addCurrentLocationToStack()
                    bookmark:gotoBookmark(item.page, item.pos0)
                    local menu = bookmark.bookmark_menu and bookmark.bookmark_menu[1]
                    if menu then menu.close_callback() end
                end),
                button(_("Close"), function() end),
            },
        }
    else
        buttons = {
            {
                button(_("Delete note"), function() self:deleteNote(item) end),
                edit,
            },
            {
                button(_("Delete highlight"), function() rh:deleteHighlight(index) end),
                button(_("Highlight menu"), function() rh:showHighlightDialog(index) end),
            },
        }
    end

    dialog = ButtonDialog:new{
        name = "pencil_hand_note",
        buttons = buttons,
        anchor = not list_item and function()
            return rh:_getDialogAnchor(dialog, index)
        end or nil,
    }
    dialog:addWidget(NoteView:new{
        plugin = self,
        strokes = ink.strokes,
        width = dialog:getAddedWidgetAvailableWidth(),
        max_height = math.floor(Screen:getHeight() * 0.6),
    })
    UIManager:show(dialog)
    return true
end

-- The "Hand note" button in KOReader's own selection menu, so a note can also
-- be added to text selected with a finger, or to an existing highlight.
function HandNotes:addHandNoteButton()
    local rh = self.ui and self.ui.highlight
    if not rh or not rh.addToHighlightDialog then return end
    rh:addToHighlightDialog("04_pencil_hand_note", function(this, index)
        local item = index and self.ui.annotation.annotations[index]
        return {
            text = _("Hand note"),
            -- A typed note would be lost under the ink.
            enabled = not item or not item.note or self:hasHandNote(item),
            callback = function()
                if index then
                    this:onClose()
                    self:editHandNote(index)
                    return
                end
                this.selected_text.color = self.side_colors and self.side_colors.hand_note
                local new_index = this:saveHighlight(true)
                this:onClose()
                if new_index then self:editHandNote(new_index, { is_new = true }) end
            end,
        }
    end)
end

------------------------------------------------------------------------------
-- Hooks
------------------------------------------------------------------------------

function HandNotes:setActiveForNotes(is_active)
    if is_active then
        active = self
    elseif active == self then
        active = nil
    end
end

function HandNotes:installNoteHooks()
    if hooks_installed then return end
    local ok_hl, ReaderHighlight = pcall(require, "apps/reader/modules/readerhighlight")
    local ok_bm, ReaderBookmark = pcall(require, "apps/reader/modules/readerbookmark")
    if not (ok_hl and ok_bm and ReaderHighlight.showHighlightNoteOrDialog
            and ReaderBookmark.setBookmarkNote) then
        logger.warn("Pencil: can't hook into KOReader's notes")
        return
    end
    hooks_installed = true

    local function annotationAt(module, index)
        return module.ui.annotation.annotations[index]
    end

    -- Tap on a highlight with a note
    local showHighlightNoteOrDialog = ReaderHighlight.showHighlightNoteOrDialog
    function ReaderHighlight:showHighlightNoteOrDialog(index)
        if active and active:hasHandNote(annotationAt(self, index))
                and active:showHandNote(index) then
            return
        end
        return showHighlightNoteOrDialog(self, index)
    end

    -- "Edit note", wherever it's offered
    local setBookmarkNote = ReaderBookmark.setBookmarkNote
    function ReaderBookmark:setBookmarkNote(item_or_index, is_new_note, new_note, caller_callback)
        local list_item = self.bookmark_menu and item_or_index
        local index = list_item and self:getBookmarkItemIndex(list_item) or item_or_index
        local annotation = annotationAt(self, index)
        if new_note or not active or not active:hasHandNote(annotation) then
            return setBookmarkNote(self, item_or_index, is_new_note, new_note, caller_callback)
        end
        active:editHandNote(index, { callback = function()
            if list_item and self.bookmark_menu and not annotation.note then
                list_item.note = nil
                list_item.type = self.getBookmarkType(annotation)
                list_item.text = self:getBookmarkItemText(list_item)
                self:updateBookmarkList(nil, -1)
            end
            if caller_callback then caller_callback() end
        end })
    end

    -- Long-press in the bookmark list
    local showBookmarkDetails = ReaderBookmark.showBookmarkDetails
    function ReaderBookmark:showBookmarkDetails(item_or_index)
        local menu = self.bookmark_menu and self.bookmark_menu[1]
        if active and menu and not menu.select_count and not active.show_plain_details
                and active:hasHandNote(item_or_index) then
            local index = self:getBookmarkItemIndex(item_or_index)
            if index and active:showHandNote(index, item_or_index) then return true end
        end
        return showBookmarkDetails(self, item_or_index)
    end

    -- In a list of notes, say what each handwritten one is about.
    local getBookmarkItemText = ReaderBookmark.getBookmarkItemText
    function ReaderBookmark:getBookmarkItemText(item)
        if active and self.items_text == "note" and item.text_orig and active:hasHandNote(item) then
            local note = item.note
            item.note = T(_("Handwritten: %1"), item.text_orig)
            local text = getBookmarkItemText(self, item)
            item.note = note
            return text
        end
        return getBookmarkItemText(self, item)
    end

    local removeItemByIndex = ReaderBookmark.removeItemByIndex
    function ReaderBookmark:removeItemByIndex(index)
        if active then active:forgetNoteInk(annotationAt(self, index)) end
        return removeItemByIndex(self, index)
    end

    local deleteItemNote = ReaderBookmark.deleteItemNote
    function ReaderBookmark:deleteItemNote(item)
        if active then active:removeNoteInk(item) end
        return deleteItemNote(self, item)
    end
end

return HandNotes
