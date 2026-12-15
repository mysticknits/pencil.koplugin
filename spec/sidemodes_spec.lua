--[[--
Tests for lib/sidemodes.lua.
Run with: busted spec/sidemodes_spec.lua
--]]--

package.path = package.path .. ";pencil.koplugin/?.lua"

local SideModes = require("lib/sidemodes")

describe("side button modes", function()
    it("offers highlight, note, hand note and select", function()
        assert.are.same({ "highlight", "note", "hand_note", "select" }, SideModes.ORDER)
    end)

    it("falls back to highlight for a missing or unknown mode", function()
        assert.are.equal("highlight", SideModes.normalizeMode(nil))
        assert.are.equal("highlight", SideModes.normalizeMode("doodle"))
        assert.are.equal("select", SideModes.normalizeMode("select"))
    end)

    it("gives every mode but select a color", function()
        assert.is_true(SideModes.hasColor("highlight"))
        assert.is_true(SideModes.hasColor("note"))
        assert.is_true(SideModes.hasColor("hand_note"))
        assert.is_false(SideModes.hasColor("select"))
        assert.is_false(SideModes.hasColor("doodle"))
    end)

    it("drops saved colors that make no sense", function()
        assert.are.same({}, SideModes.normalizeColors(nil))
        assert.are.same({}, SideModes.normalizeColors("red"))
        assert.are.same({ note = "blue" }, SideModes.normalizeColors({
            note = "blue", select = "red", hand_note = 5, doodle = "green",
        }))
        assert.are.same({ note = "blue" }, SideModes.normalizeColors(
            { note = "blue", highlight = "mauve" }, { blue = true }))
    end)
end)
