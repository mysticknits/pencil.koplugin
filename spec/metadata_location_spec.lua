-- Ink follows KOReader's "Book metadata location" setting (#12): it's saved
-- in the folder KOReader keeps the book's metadata in (next to the book,
-- docsettings/ or hash/), and ink saved elsewhere is moved there when the book
-- opens. Loads the real main.lua with KOReader modules stubbed, on the real
-- filesystem in a temporary folder.

package.path = "pencil.koplugin/?.lua;" .. package.path

local lfs = require("lfs")

local function permissive()
    local stub = {}
    return setmetatable(stub, {
        __index = function() return permissive() end,
        __call = function() return permissive() end,
    })
end

local function write(path, text)
    local f = assert(io.open(path, "w"))
    f:write(text)
    f:close()
end

local function read(path)
    local f = io.open(path, "r")
    if not f then return nil end
    local text = f:read("*a")
    f:close()
    return text
end

local function exists(path)
    return lfs.attributes(path, "mode")
end

local function makePath(path)
    os.execute("mkdir -p '" .. path .. "'")
    return exists(path) == "directory" or nil, "mkdir failed"
end

-- Where each location puts a book's sidecar, under `root`; set per test.
local root
local preferred = "doc"
local hash_enabled = false

local FakeDocSettings = {}
function FakeDocSettings:getSidecarDir(doc_path, force_location)
    local location = force_location or preferred
    local name = doc_path:match("([^/]+)%.[^.]+$")
    if location == "dir" then return root .. "/docsettings/books/" .. name .. ".sdr" end
    if location == "hash" then return root .. "/hash/ab/abcdef.sdr" end
    return root .. "/books/" .. name .. ".sdr"
end
function FakeDocSettings.isHashLocationEnabled() return hash_enabled end
function FakeDocSettings.removeSidecarDir(dir)
    -- like KOReader: only ever removes an empty folder
    lfs.rmdir(dir)
end

local copy_calls = 0
local function loadPencil()
    local stubbed = {
        "ffi/blitbuffer", "ui/widget/container/centercontainer", "datastorage",
        "device", "dispatcher", "ui/widget/container/framecontainer", "ui/geometry",
        "ui/gesturerange", "ui/widget/horizontalgroup", "ui/widget/horizontalspan",
        "ui/widget/verticalgroup", "ui/widget/verticalspan", "ui/size",
        "ui/widget/infomessage", "ui/widget/buttondialog", "ui/widget/multiinputdialog",
        "ui/widget/textviewer", "ui/network/manager", "json", "lib/myscript", "ui/widget/container/widgetcontainer",
        "ui/time", "ui/uimanager",
    }
    for _, name in ipairs(stubbed) do
        package.loaded[name] = permissive()
    end
    package.loaded["docsettings"] = FakeDocSettings
    package.loaded["ffi/util"] = setmetatable({
        copyFile = function(from, to)
            copy_calls = copy_calls + 1
            local text = read(from)
            if not text then return "cannot read " .. from end
            local f = io.open(to, "w")
            if not f then return "cannot write " .. to end
            f:write(text)
            f:close()
        end,
    }, { __index = function() return permissive() end })
    package.loaded["util"] = { makePath = makePath }
    package.loaded["libs/libkoreader-lfs"] = lfs
    package.loaded["ui/widget/container/inputcontainer"] = {
        extend = function(_, class) return class end,
    }
    package.loaded["logger"] = {
        dbg = function() end, info = function() end,
        warn = function() end, err = function() end,
    }
    package.loaded["gettext"] = setmetatable({}, { __call = function(_, s) return s end })
    package.loaded["main"] = nil
    return dofile("pencil.koplugin/main.lua")
end

local Pencil = loadPencil()

local function makePencil(remembered)
    local settings = { values = { pencil_strokes_path = remembered } }
    function settings:readSetting(key) return self.values[key] end
    function settings:saveSetting(key, value) self.values[key] = value end
    settings.doc_sidecar_dir = root .. "/books/novel.sdr"
    return setmetatable({
        ui = { doc_settings = settings, document = { file = root .. "/books/novel.epub" } },
    }, { __index = Pencil })
end

local function doc_sdr() return root .. "/books/novel.sdr" end
local function dir_sdr() return root .. "/docsettings/books/novel.sdr" end

describe("ink and the book metadata location", function()
    before_each(function()
        root = os.tmpname()
        os.remove(root)
        assert(lfs.mkdir(root))
        makePath(root .. "/books")
        preferred, hash_enabled, copy_calls = "doc", false, 0
    end)

    after_each(function()
        os.execute("rm -rf '" .. root .. "'")
    end)

    it("saves next to the book by default", function()
        assert.equals(doc_sdr() .. "/pencil_strokes.lua", makePencil():getStrokesFilePath())
        assert.equals(doc_sdr() .. "/pencil_images", makePencil():getImagesDir())
    end)

    it("saves in docsettings/ when KOReader keeps metadata there", function()
        preferred = "dir"
        local pencil = makePencil()
        assert.equals(dir_sdr() .. "/pencil_strokes.lua", pencil:getStrokesFilePath())
        assert.equals(dir_sdr() .. "/pencil_images", pencil:getImagesDir())
    end)

    it("keeps the folder it chose for the rest of the book, even if the setting changes", function()
        local pencil = makePencil()
        local first = pencil:getStrokesFilePath()
        preferred = "dir"
        assert.equals(first, pencil:getStrokesFilePath())
    end)

    it("moves ink saved next to the book into docsettings/, with its pictures", function()
        makePath(doc_sdr() .. "/pencil_images")
        write(doc_sdr() .. "/pencil_strokes.lua", "return { ink = true }")
        write(doc_sdr() .. "/pencil_images/pencil_a.jpg", "jpeg a")
        preferred = "dir"
        -- nothing remembered: found by looking where KOReader could keep it
        local pencil = makePencil(nil)

        local path = pencil:migrateStrokesFileIfNeeded()

        assert.equals(dir_sdr() .. "/pencil_strokes.lua", path)
        assert.equals("return { ink = true }", read(path))
        assert.equals("jpeg a", read(dir_sdr() .. "/pencil_images/pencil_a.jpg"))
        assert.is_nil(exists(doc_sdr()))  -- the empty .sdr next to the book is gone
        assert.equals(path, pencil.ui.doc_settings.values.pencil_strokes_path)
    end)

    it("moves ink back next to the book when the setting goes back", function()
        makePath(dir_sdr())
        write(dir_sdr() .. "/pencil_strokes.lua", "return { ink = true }")
        local pencil = makePencil(dir_sdr() .. "/pencil_strokes.lua")

        local path = pencil:migrateStrokesFileIfNeeded()

        assert.equals(doc_sdr() .. "/pencil_strokes.lua", path)
        assert.equals("return { ink = true }", read(path))
        assert.is_nil(exists(dir_sdr()))
    end)

    it("leaves KOReader's own files in the old folder alone", function()
        makePath(doc_sdr())
        write(doc_sdr() .. "/pencil_strokes.lua", "return { ink = true }")
        write(doc_sdr() .. "/metadata.epub.lua", "return {}")
        preferred = "dir"

        makePencil():migrateStrokesFileIfNeeded()

        assert.equals("return {}", read(doc_sdr() .. "/metadata.epub.lua"))
        assert.equals("directory", exists(doc_sdr()))
    end)

    it("copies when it can't rename (another drive), and only then removes the original", function()
        makePath(doc_sdr() .. "/pencil_images")
        write(doc_sdr() .. "/pencil_strokes.lua", "return { ink = true }")
        write(doc_sdr() .. "/pencil_images/pencil_a.jpg", "jpeg a")
        preferred = "dir"
        local real_rename = os.rename
        os.rename = function() return nil, "Invalid cross-device link" end
        local ok, path = pcall(function() return makePencil():migrateStrokesFileIfNeeded() end)
        os.rename = real_rename
        assert.is_true(ok, path)

        assert.equals(dir_sdr() .. "/pencil_strokes.lua", path)
        assert.equals("return { ink = true }", read(path))
        assert.equals("jpeg a", read(dir_sdr() .. "/pencil_images/pencil_a.jpg"))
        assert.is_nil(exists(doc_sdr() .. "/pencil_strokes.lua"))
        assert.is_true(copy_calls >= 2)
    end)

    it("keeps using the old file when it can't be moved at all", function()
        makePath(doc_sdr())
        write(doc_sdr() .. "/pencil_strokes.lua", "return { ink = true }")
        preferred = "dir"
        local pencil = makePencil()
        local real_rename = os.rename
        local ffiutil = package.loaded["ffi/util"]
        local real_copy = ffiutil.copyFile
        os.rename = function() return nil, "Read-only file system" end
        ffiutil.copyFile = function() return "Read-only file system" end
        local ok, path = pcall(function() return pencil:migrateStrokesFileIfNeeded() end)
        os.rename, ffiutil.copyFile = real_rename, real_copy
        assert.is_true(ok, path)

        -- the ink is untouched, and later saves go to it, not to an empty file
        assert.equals(doc_sdr() .. "/pencil_strokes.lua", path)
        assert.equals("return { ink = true }", read(path))
        assert.equals(doc_sdr() .. "/pencil_strokes.lua", pencil:getStrokesFilePath())
        assert.is_nil(exists(dir_sdr() .. "/pencil_strokes.lua"))
    end)

    it("only looks in the hash folder when KOReader uses it", function()
        makePath(root .. "/hash/ab/abcdef.sdr")
        write(root .. "/hash/ab/abcdef.sdr/pencil_strokes.lua", "return { ink = true }")

        assert.equals(doc_sdr() .. "/pencil_strokes.lua", makePencil():migrateStrokesFileIfNeeded())
        assert.is_nil(exists(doc_sdr() .. "/pencil_strokes.lua"))

        hash_enabled = true
        local path = makePencil():migrateStrokesFileIfNeeded()
        assert.equals("return { ink = true }", read(path))
        assert.equals(doc_sdr() .. "/pencil_strokes.lua", path)
    end)

    it("does nothing when the ink is already in the right place", function()
        makePath(doc_sdr())
        write(doc_sdr() .. "/pencil_strokes.lua", "return { ink = true }")
        makePath(dir_sdr())
        write(dir_sdr() .. "/pencil_strokes.lua", "return { stale = true }")

        local path = makePencil(dir_sdr() .. "/pencil_strokes.lua"):migrateStrokesFileIfNeeded()

        assert.equals(doc_sdr() .. "/pencil_strokes.lua", path)
        assert.equals("return { ink = true }", read(path))
        assert.equals("return { stale = true }", read(dir_sdr() .. "/pencil_strokes.lua"))
    end)
end)
