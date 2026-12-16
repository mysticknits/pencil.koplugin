--[[--
Tests for the handwriting recognition flow in main.lua: it runs in a
subprocess, the parent applies the results, and a missing or dead child can
never leave it polling forever. KOReader modules are stubs; the subprocess is
simulated so the child's and the parent's sides can be checked separately.
Run with: busted spec/myscript_recognition_spec.lua
--]]--

package.path = "pencil.koplugin/?.lua;" .. package.path

local json = require("dkjson")

local function permissive()
    return setmetatable({}, {
        __index = function() return permissive() end,
        __call = function() return permissive() end,
    })
end

-- State the stubs share with the tests.
local shown, closed, scheduled, dialogs, pipe, util_calls

local UIManager = {
    show = function(_, widget) shown[#shown + 1] = widget end,
    close = function(_, widget) closed[#closed + 1] = widget end,
    scheduleIn = function(_, _, fn) scheduled[#scheduled + 1] = fn end,
    unschedule = function() end,
    setDirty = function() end,
    nextTick = function(_, fn) fn() end,
}

local util = {
    template = function(text, ...)
        local args = { ... }
        return (text:gsub("%%(%d)", function(i) return tostring(args[tonumber(i)]) end))
    end,
}

local function reset_util()
    util_calls = { terminated = 0, started = 0 }
    pipe = { size = 0, data = "", child_done = false, child = nil }
    util.runInSubProcess = function(func, with_pipe, double_fork)
        util_calls.started = util_calls.started + 1
        util_calls.with_pipe, util_calls.double_fork = with_pipe, double_fork
        util_calls.child_func = func
        if pipe.fail_to_start then return false, "no pipe" end
        return 4242, 7
    end
    util.getNonBlockingReadSize = function() return pipe.size end
    util.readAllFromFD = function() return pipe.data end
    util.isSubProcessDone = function() return pipe.child_done end
    util.terminateSubProcess = function() util_calls.terminated = util_calls.terminated + 1 end
    util.writeToFD = function(_, data) util_calls.written = data return true end
end

local function load_pencil()
    for _, name in ipairs({
        "ffi/blitbuffer", "ui/widget/container/centercontainer", "datastorage", "device",
        "dispatcher", "docsettings", "ui/widget/container/framecontainer", "ui/geometry",
        "ui/gesturerange", "ui/widget/horizontalgroup", "ui/widget/horizontalspan",
        "ui/widget/verticalgroup", "ui/widget/verticalspan", "ui/size",
        "ui/widget/container/widgetcontainer", "libs/libkoreader-lfs", "ui/time",
        "ui/widget/buttondialog", "ui/widget/textviewer", "lib/myscript",
    }) do package.loaded[name] = permissive() end
    package.loaded["ffi/util"] = util
    package.loaded["ui/uimanager"] = UIManager
    package.loaded["json"] = { encode = json.encode, decode = json.decode }
    package.loaded["ui/network/manager"] = { runWhenOnline = function(_, fn) fn() end }
    package.loaded["ui/widget/infomessage"] = { new = function(_, args) return args end }
    package.loaded["ui/widget/multiinputdialog"] = {
        new = function(_, args)
            args.onShowKeyboard = function() end
            args.getFields = function() return {} end
            dialogs[#dialogs + 1] = args
            return args
        end,
    }
    package.loaded["ui/widget/container/inputcontainer"] = { extend = function(_, class) return class end }
    package.loaded["logger"] = { dbg = function() end, info = function() end,
        warn = function() end, err = function() end }
    package.loaded["gettext"] = setmetatable({}, { __call = function(_, s) return s end })
    package.loaded["main"] = nil
    return dofile("pencil.koplugin/main.lua")
end

reset_util()
local Pencil = load_pencil()

local function new_pencil()
    local p = setmetatable({
        strokes = { { points = {} }, { points = {} }, { points = {} } },
        annotation_groups = {
            { id = "g1", stroke_indices = { 1, 2 }, page = 1 },
            { id = "g2", stroke_indices = { 3 }, page = 1 },
        },
        myscript_language = "en_US",
        myscript_application_key = "APP",
        myscript_hmac_key = "HMAC",
    }, { __index = Pencil })
    p.saved = 0
    p.saveStrokes = function() p.saved = p.saved + 1 end
    p.getMyScriptStrokesForGroup = function(_, group) return { { x = { 1 }, y = { 1 }, id = group.id } } end
    p.showRecognizedText = function(_, text, group) p.viewed = { text = text, group = group } end
    p.client_calls = {}
    p.createMyScriptClient = function()
        return { recognize_text = function(_, strokes)
            p.client_calls[#p.client_calls + 1] = strokes
            return "text of " .. strokes[1].id
        end }
    end
    return p
end

local function run_scheduled()
    local queue = scheduled
    scheduled = {}
    for _, fn in ipairs(queue) do fn() end
end

-- Pretend the child ran to completion: execute its function, hand what it
-- wrote to the parent through the fake pipe.
local function finish_child()
    util_calls.child_func(4242, 7)
    pipe.data, pipe.size, pipe.child_done = util_calls.written, #util_calls.written, true
end

local function last_message()
    return shown[#shown] and shown[#shown].text
end

describe("MyScript recognition (real main.lua)", function()
    before_each(function()
        shown, closed, scheduled, dialogs = {}, {}, {}, {}
        reset_util()
    end)

    describe("recognizeJobs (the child's side)", function()
        local function client_returning(...)
            local queue, calls = { ... }, { n = 0 }
            return { recognize_text = function()
                calls.n = calls.n + 1
                local item = table.remove(queue, 1)
                if item.raise then error(item.raise) end
                return item[1], item[2]
            end }, calls
        end

        it("returns the text of each job, trimmed", function()
            local client = client_returning({ "  one \n" }, { "two" })
            local results = Pencil.recognizeJobs(client, { {}, {} }, "en_US")
            assert.are.same({ { text = "one" }, { text = "two" } }, results)
        end)

        it("records API errors and exceptions per job", function()
            local client = client_returning(
                { nil, { kind = "http", message = "bad key" } }, { raise = "boom" }, { "" })
            local results = Pencil.recognizeJobs(client, { {}, {}, {} }, "en_US")
            assert.are.equal("bad key", results[1].error)
            assert.is_truthy(results[2].error:find("boom"))
            assert.are.equal("No text was recognized.", results[3].error)
        end)

        it("gives up after repeated network failures instead of waiting on each job", function()
            local down = { nil, { kind = "transport", message = "no network" } }
            local client, calls = client_returning(down, down, down, down, down)
            local results = Pencil.recognizeJobs(client, { {}, {}, {}, {}, {} }, "en_US")
            assert.are.equal(3, calls.n)
            assert.are.equal("no network", results[3].error)
            assert.is_truthy(results[4].error:find("Skipped"))
            assert.is_truthy(results[5].error:find("Skipped"))
        end)

        it("counts only consecutive network failures", function()
            local down = { nil, { kind = "transport", message = "no network" } }
            local client, calls = client_returning(down, down, { "ok" }, down, down, { "ok" })
            local results = Pencil.recognizeJobs(client, { {}, {}, {}, {}, {}, {} }, "en_US")
            assert.are.equal(6, calls.n)
            assert.are.equal("ok", results[6].text)
        end)
    end)

    describe("applyRecognitionResults (the parent's side)", function()
        it("stores the text on the group and on each of its strokes", function()
            local p = new_pencil()
            local g1, g2 = p.annotation_groups[1], p.annotation_groups[2]
            local recognized, failed = p:applyRecognitionResults(
                { { group = g1 }, { group = g2 } },
                { { text = "hello" }, { error = "bad key" } })
            assert.are.equal(1, recognized)
            assert.are.equal(1, failed)
            assert.are.equal("hello", g1.transcription)
            assert.are.equal("myscript", g1.transcription_engine)
            assert.are.equal("hello", p.strokes[1].transcription)
            assert.are.equal("g1", p.strokes[2].transcription_group_id)
            assert.is_nil(g2.transcription)
            assert.are.equal("bad key", g2.transcription_error)
            assert.is_nil(p.strokes[3].transcription)
            assert.are.equal(1, p.saved)
        end)

        it("clears an earlier error once recognition works", function()
            local p = new_pencil()
            local group = p.annotation_groups[1]
            group.transcription_error = "old"
            p:applyRecognitionResults({ { group = group } }, { { text = "fine" } })
            assert.is_nil(group.transcription_error)
        end)

        it("finds a group that was rebuilt while recognizing", function()
            local p = new_pencil()
            local old = p.annotation_groups[1]
            p.annotation_groups[1] = { id = "g1", stroke_indices = { 1, 2 }, page = 1 }
            p:applyRecognitionResults({ { group = old } }, { { text = "late" } })
            assert.are.equal("late", p.annotation_groups[1].transcription)
            assert.is_nil(old.transcription)
        end)

        it("skips a group that no longer exists", function()
            local p = new_pencil()
            local gone = { id = "deleted", stroke_indices = { 1 } }
            local recognized, failed = p:applyRecognitionResults({ { group = gone } }, { { text = "x" } })
            assert.are.equal(0, recognized)
            assert.are.equal(0, failed)
            assert.is_nil(p.strokes[1].transcription)
        end)

        it("counts a missing result as a failure", function()
            local p = new_pencil()
            local _, failed = p:applyRecognitionResults({ { group = p.annotation_groups[1] } }, {})
            assert.are.equal(1, failed)
        end)
    end)

    describe("waitForRecognition", function()
        local function wait(timeout)
            local outcome = {}
            Pencil.waitForRecognition({}, 4242, 7, timeout or 60, function(results, message)
                outcome.results, outcome.message, outcome.called = results, message, true
            end)
            return outcome
        end

        it("keeps polling while the child is still working", function()
            local outcome = wait()
            assert.is_nil(outcome.called)
            assert.are.equal(1, #scheduled)
        end)

        it("hands over the results once the child has written them", function()
            local outcome = wait()
            pipe.data = json.encode({ results = { { text = "hi" } } })
            pipe.size, pipe.child_done = #pipe.data, true
            run_scheduled()
            assert.are.same({ { text = "hi" } }, outcome.results)
            assert.are.equal(0, #scheduled)
        end)

        it("stops polling when the child exits without writing anything", function()
            local outcome = wait()
            pipe.child_done, pipe.data, pipe.size = true, "", 0
            run_scheduled()
            assert.is_nil(outcome.results)
            assert.is_truthy(outcome.message:find("ended without a result"))
            assert.are.equal(0, #scheduled)
        end)

        it("still reads what a child wrote just before exiting", function()
            local outcome = wait()
            pipe.child_done = true
            pipe.data = json.encode({ results = { { text = "last words" } } })
            run_scheduled() -- size still reads 0: the data only shows up on the final read
            assert.are.equal("last words", outcome.results[1].text)
        end)

        it("kills a child that takes too long", function()
            local now = 1000
            local real_time = os.time
            os.time = function() return now end
            local outcome = wait(30)
            now = 1031
            run_scheduled()
            os.time = real_time
            assert.are.equal(1, util_calls.terminated)
            assert.is_truthy(outcome.message:find("timed out"))
            pipe.child_done = true -- the kill took effect
            run_scheduled() -- the cleanup after the kill
            assert.are.equal(0, #scheduled)
        end)

        it("reports an unreadable result", function()
            local outcome = wait()
            pipe.data, pipe.size, pipe.child_done = "not json", 8, true
            run_scheduled()
            assert.is_nil(outcome.results)
            assert.is_truthy(outcome.message:find("could not be read"))
        end)

        it("reports a failure the child caught", function()
            local outcome = wait()
            pipe.data = json.encode({ fatal = "child blew up" })
            pipe.size, pipe.child_done = #pipe.data, true
            run_scheduled()
            assert.are.equal("child blew up", outcome.message)
        end)
    end)

    describe("recognizeAllAnnotationGroups", function()
        it("opens the settings instead when no keys are set", function()
            local p = new_pencil()
            p.myscript_hmac_key = ""
            p:recognizeAllAnnotationGroups()
            assert.are.equal(1, #dialogs)
            assert.are.equal(0, util_calls.started)
        end)

        it("runs in a subprocess, not on the UI thread", function()
            local p = new_pencil()
            p:recognizeAllAnnotationGroups()
            assert.are.equal(1, util_calls.started)
            assert.is_true(util_calls.with_pipe)
            assert.are.equal(0, #p.client_calls) -- no network in the parent
            assert.is_truthy(shown[1].text:find("Recognizing 2"))
        end)

        it("applies the child's results in the parent, then reports", function()
            local p = new_pencil()
            p:recognizeAllAnnotationGroups()
            finish_child()
            -- The child did the network work; nothing is stored until the parent applies it.
            assert.are.equal(2, #p.client_calls)
            assert.is_nil(p.annotation_groups[1].transcription)
            run_scheduled()
            assert.are.equal("text of g1", p.annotation_groups[1].transcription)
            assert.are.equal("text of g2", p.annotation_groups[2].transcription)
            assert.are.equal("text of g1", p.strokes[1].transcription)
            assert.are.equal(1, p.saved)
            assert.are.equal(shown[1], closed[1]) -- progress message dismissed
            assert.is_truthy(last_message():find("Recognized 2"))
        end)

        it("does not wait forever when the child dies", function()
            local p = new_pencil()
            p:recognizeAllAnnotationGroups()
            pipe.child_done = true
            run_scheduled()
            assert.are.equal(0, #scheduled)
            assert.is_truthy(last_message():find("ended without a result"))
            assert.are.equal(shown[1], closed[1])
        end)

        it("reports when the subprocess cannot start", function()
            local p = new_pencil()
            pipe.fail_to_start = true
            p:recognizeAllAnnotationGroups()
            assert.is_truthy(last_message():find("Failed to start"))
        end)

        it("counts groups whose strokes cannot be converted as failed", function()
            local p = new_pencil()
            p.getMyScriptStrokesForGroup = function(_, group)
                if group.id == "g2" then return nil, { message = "bad stroke" } end
                return { { x = { 1 }, y = { 1 }, id = group.id } }
            end
            p:recognizeAllAnnotationGroups()
            finish_child()
            run_scheduled()
            assert.are.equal(1, #p.client_calls)
            assert.are.equal("bad stroke", p.annotation_groups[2].transcription_error)
            assert.is_truthy(last_message():find("Failed: 1"))
        end)
    end)

    describe("recognizeAnnotationGroup", function()
        it("shows the recognized text once the parent has stored it", function()
            local p = new_pencil()
            p:recognizeAnnotationGroup(p.annotation_groups[1])
            assert.are.equal(0, #p.client_calls)
            finish_child()
            run_scheduled()
            assert.are.equal("text of g1", p.viewed.text)
            assert.are.equal("text of g1", p.annotation_groups[1].transcription)
        end)

        it("says why recognition failed", function()
            local p = new_pencil()
            p.createMyScriptClient = function()
                return { recognize_text = function() return nil, { kind = "http", message = "bad key" } end }
            end
            p:recognizeAnnotationGroup(p.annotation_groups[1])
            finish_child()
            run_scheduled()
            assert.is_nil(p.viewed)
            assert.is_truthy(last_message():find("bad key"))
        end)
    end)

    describe("settings dialog", function()
        it("says in the dialog itself that strokes go to MyScript's cloud", function()
            new_pencil():showMyScriptSettingsDialog()
            local dialog = dialogs[1]
            local text = dialog.title
            for _, field in ipairs(dialog.fields) do text = text .. " " .. field.description end
            assert.is_truthy(text:find("MyScript's cloud", 1, true))
            assert.is_truthy(dialog.title:find("cloud", 1, true))
        end)
    end)

    describe("onDrawHold", function()
        local function pencil_with_annotation()
            local p = new_pencil()
            p.isEnabled = function() return true end
            p.isOverlayActive = function() return false end
            p.findGroupBadgeAtPoint = function() return nil end
            p.findAnnotationGroupAtPoint = function() return p.annotation_groups[1] end
            p.isPenInput = function() return true end
            p.menu_for = nil
            p.showAnnotationHoldMenu = function(_, group) p.menu_for = group end
            return p
        end

        it("does not open the annotation menu while the pen is writing", function()
            local p = pencil_with_annotation()
            p.pen_down = true
            assert.is_true(p:onDrawHold({ pos = { x = 10, y = 10 } }))
            assert.is_nil(p.menu_for)
        end)

        it("opens the menu on a hold when the pen is not writing", function()
            local p = pencil_with_annotation()
            p.pen_down = false
            assert.is_true(p:onDrawHold({ pos = { x = 10, y = 10 } }))
            assert.are.equal(p.annotation_groups[1], p.menu_for)
        end)
    end)
end)
