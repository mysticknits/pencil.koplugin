--[[--
Tests for lib/myscript.lua, the MyScript cloud client. KOReader's HTTP,
socket and SHA-512 modules are replaced with recorders, so nothing touches
the network.
Run with: busted spec/myscript_spec.lua
--]]--

package.path = "pencil.koplugin/?.lua;" .. package.path

local json = require("dkjson")

local requests, timeouts, response

local function load_myscript()
    -- KOReader's LuaJIT "bit" module. bit32 is gone in Lua 5.3+, so do the
    -- XOR by hand to run on any Lua version.
    package.loaded["bit"] = {
        bxor = function(a, b)
            local result, place = 0, 1
            while a > 0 or b > 0 do
                if (a % 2) ~= (b % 2) then result = result + place end
                a, b, place = math.floor(a / 2), math.floor(b / 2), place * 2
            end
            return result
        end,
    }
    package.loaded["json"] = {
        encode = function(value) return json.encode(value) end,
        decode = function(text) return json.decode(text) end,
    }
    package.loaded["ltn12"] = {
        source = { string = function(s) return s end },
        sink = { table = function(t)
            return function(chunk) if chunk then t[#t + 1] = chunk end return 1 end
        end },
    }
    package.loaded["socket.http"] = {
        request = function(opts)
            requests[#requests + 1] = opts
            if response.raise then error(response.raise) end
            if response.fail then return nil, response.fail end
            opts.sink(response.body)
            return 1, response.code, response.headers or {}, "HTTP/1.1 " .. response.code
        end,
    }
    -- Not a real SHA-512, but 128 hex digits that depend on the input, which
    -- is all the client's HMAC wrapper needs to be exercised.
    package.loaded["ffi/sha2"] = {
        sha512 = function()
            local data = ""
            return function(chunk)
                if chunk then data = data .. chunk return end
                local sum, out = 7, {}
                for i = 1, #data do sum = (sum * 31 + data:byte(i)) % 4294967291 end
                for i = 1, 16 do
                    sum = (sum * 1103515245 + 12345) % 4294967296
                    out[i] = string.format("%08x", sum)
                end
                return table.concat(out)
            end
        end,
    }
    package.loaded["socketutil"] = {
        LARGE_BLOCK_TIMEOUT = 10,
        LARGE_TOTAL_TIMEOUT = 30,
        set_timeout = function(_, block, total) timeouts[#timeouts + 1] = { block, total } end,
        reset_timeout = function() timeouts[#timeouts + 1] = "reset" end,
    }
    package.loaded["lib/myscript"] = nil
    return dofile("pencil.koplugin/lib/myscript.lua")
end

local MyScript = load_myscript()

local function client(opts)
    opts = opts or {}
    opts.application_key = opts.application_key or "APP-KEY-123"
    opts.hmac_key = opts.hmac_key or "SECRET-HMAC-456"
    return assert(MyScript.new(opts))
end

local function stroke_input()
    return { { points = { { x = 1, y = 2 }, { x = 3, y = 4 } } } }
end

describe("MyScript client", function()
    before_each(function()
        requests, timeouts = {}, {}
        response = { code = 200, body = "hello\n", headers = { ["content-type"] = "text/plain" } }
    end)

    describe("parse_coordinate_string", function()
        it("splits x/y pairs", function()
            local stroke = MyScript.parse_coordinate_string("1 2 3.5 4")
            assert.are.same({ 1, 3.5 }, stroke.x)
            assert.are.same({ 2, 4 }, stroke.y)
        end)

        it("rejects empty, odd and non-numeric strings", function()
            assert.is_nil((MyScript.parse_coordinate_string("")))
            assert.is_nil((MyScript.parse_coordinate_string(nil)))
            assert.is_nil((MyScript.parse_coordinate_string("1 2 3")))
            local stroke, err = MyScript.parse_coordinate_string("1 two")
            assert.is_nil(stroke)
            assert.is_truthy(err:find("two", 1, true))
        end)
    end)

    describe("strokes_from_pencil", function()
        it("converts only the strokes a group references", function()
            local input = {
                strokes = {
                    { p = "0 0 1 1" }, { p = "5 5 6 6" }, { p = "9 9 8 8" },
                },
                annotation_groups = { { stroke_indices = { 1, 3 } } },
            }
            local strokes = MyScript.strokes_from_pencil(input, { group_index = 1 })
            assert.are.equal(2, #strokes)
            assert.are.same({ 0, 1 }, strokes[1].x)
            assert.are.same({ 9, 8 }, strokes[2].x)
            assert.are.equal("PEN", strokes[1].pointerType)
            assert.are.equal(0, strokes[1].pointerId)
        end)

        it("accepts point tables and honors the pointer type", function()
            local strokes = MyScript.strokes_from_pencil({ strokes = stroke_input() },
                { pointer_type = "TOUCH", pointer_id = 3 })
            assert.are.same({ 1, 3 }, strokes[1].x)
            assert.are.same({ 2, 4 }, strokes[1].y)
            assert.are.equal("TOUCH", strokes[1].pointerType)
            assert.are.equal(3, strokes[1].pointerId)
        end)

        it("fails on a missing referenced stroke", function()
            local strokes, err = MyScript.strokes_from_pencil({
                strokes = { { p = "0 0" } },
                annotation_groups = { { stroke_indices = { 1, 2 } } },
            })
            assert.is_nil(strokes)
            assert.are.equal("validation", err.kind)
        end)

        it("fails on input without strokes or with a bad stroke", function()
            local _, err = MyScript.strokes_from_pencil("nope")
            assert.are.equal("validation", err.kind)
            _, err = MyScript.strokes_from_pencil({ strokes = {} })
            assert.are.equal("validation", err.kind)
            _, err = MyScript.strokes_from_pencil({ strokes = { { p = "1 2 3" } } })
            assert.are.equal("validation", err.kind)
        end)
    end)

    describe("new", function()
        it("requires both keys", function()
            assert.is_nil((MyScript.new({ hmac_key = "k" })))
            local c, err = MyScript.new({ application_key = "a" })
            assert.is_nil(c)
            assert.are.equal("hmac_key is required", err)
            assert.is_nil((MyScript.new({ application_key = "  ", hmac_key = "" })))
        end)

        it("only talks HTTPS", function()
            local c, err = MyScript.new({ application_key = "a", hmac_key = "b",
                endpoint = "http://example.com" })
            assert.is_nil(c)
            assert.is_truthy(err:find("HTTPS"))
        end)

        it("uses KOReader's timeouts unless told otherwise", function()
            assert.are.equal(10, client().block_timeout)
            assert.are.equal(30, client().total_timeout)
            local c = client({ block_timeout = 5, total_timeout = 15 })
            assert.are.equal(5, c.block_timeout)
            assert.are.equal(15, c.total_timeout)
        end)
    end)

    describe("recognize_text", function()
        local strokes = { { x = { 1 }, y = { 2 }, pointerType = "PEN", pointerId = 0 } }

        it("signs and posts the strokes", function()
            local text = client({ language = "fr_FR" }):recognize_text(strokes)
            assert.are.equal("hello", text)
            local request = requests[1]
            assert.are.equal("POST", request.method)
            assert.is_truthy(request.url:match("^https://"))
            assert.are.equal("APP-KEY-123", request.headers.applicationKey)
            assert.is_truthy(request.headers.hmac:match("^%x+$"))
            assert.are.equal(128, #request.headers.hmac)
            assert.are.equal("application/json", request.headers["Content-Type"])
            local body = json.decode(request.source)
            assert.are.equal("Text", body.contentType)
            assert.are.equal("fr_FR", body.configuration.lang)
            assert.are.equal(1, #body.strokes)
        end)

        it("signs the payload, so a different payload gets a different signature", function()
            local c = client()
            c:recognize_text(strokes)
            c:recognize_text({ { x = { 9 }, y = { 9 } } })
            assert.are_not.equal(requests[1].headers.hmac, requests[2].headers.hmac)
        end)

        it("never sends the HMAC key itself", function()
            client():recognize_text(strokes)
            local request = requests[1]
            assert.is_nil(request.source:find("SECRET-HMAC-456", 1, true))
            for _, value in pairs(request.headers) do
                assert.is_nil(tostring(value):find("SECRET-HMAC-456", 1, true))
            end
        end)

        it("applies the request timeouts and resets them afterwards", function()
            client({ block_timeout = 5, total_timeout = 15 }):recognize_text(strokes)
            assert.are.same({ 5, 15 }, timeouts[1])
            assert.are.equal("reset", timeouts[2])
            client():recognize_text(strokes, { block_timeout = 2, total_timeout = 4 })
            assert.are.same({ 2, 4 }, timeouts[3])
        end)

        it("reads text out of a JSON response", function()
            response = { code = 200, body = '{"text":"recognized"}',
                headers = { ["Content-Type"] = "application/json" } }
            assert.are.equal("recognized", (client():recognize_text(strokes)))
        end)

        it("reports an HTTP error with the server's message", function()
            response = { code = 401, body = '{"message":"Invalid application key"}' }
            local text, err = client():recognize_text(strokes)
            assert.is_nil(text)
            assert.are.equal("http", err.kind)
            assert.are.equal(401, err.code)
            assert.are.equal("Invalid application key", err.message)
        end)

        it("reports a transport failure without exposing the keys", function()
            response = { fail = "connection refused" }
            local text, err = client():recognize_text(strokes)
            assert.is_nil(text)
            assert.are.equal("transport", err.kind)
            assert.is_truthy(err.message:find("connection refused", 1, true))
            local flat = json.encode(err)
            assert.is_nil(flat:find("SECRET-HMAC-456", 1, true))
            assert.is_nil(flat:find("APP-KEY-123", 1, true))
        end)

        it("turns an exception inside the HTTP call into a transport error", function()
            response = { raise = "timeout" }
            local _, err = client():recognize_text(strokes)
            assert.are.equal("transport", err.kind)
            assert.are.equal("reset", timeouts[#timeouts])
        end)

        it("rejects an empty stroke list without a request", function()
            local _, err = client():recognize_text({})
            assert.are.equal("validation", err.kind)
            assert.are.equal(0, #requests)
        end)
    end)
end)
