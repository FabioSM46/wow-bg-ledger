local helper = require("spec.helper")

describe("Reputation", function()
	local Reputation

	before_each(function()
		Reputation = helper.load("Logic/Reputation.lua").Reputation
	end)

	describe("FactionFor", function()
		it("gives each battleground's faction for each side", function()
			assert.are.equal(730, Reputation.FactionFor("Alterac Valley", "Alliance"))
			assert.are.equal(729, Reputation.FactionFor("Alterac Valley", "Horde"))
			assert.are.equal(890, Reputation.FactionFor("Warsong Gulch", "Alliance"))
			assert.are.equal(889, Reputation.FactionFor("Warsong Gulch", "Horde"))
			assert.are.equal(509, Reputation.FactionFor("Arathi Basin", "Alliance"))
			assert.are.equal(510, Reputation.FactionFor("Arathi Basin", "Horde"))
		end)

		it("is nil for an unknown map or faction", function()
			assert.is_nil(Reputation.FactionFor("Eye of the Storm", "Alliance"))
			assert.is_nil(Reputation.FactionFor("Alterac Valley", "Neutral"))
			assert.is_nil(Reputation.FactionFor(nil, "Horde"))
			assert.is_nil(Reputation.FactionFor("Alterac Valley", nil))
			assert.is_nil(Reputation.FactionFor(5, {}))
		end)
	end)

	describe("Delta", function()
		it("is after - before", function()
			assert.are.equal(350, Reputation.Delta(40653, 41003))
			assert.are.equal(0, Reputation.Delta(40653, 40653))
			assert.are.equal(-25, Reputation.Delta(100, 75))
		end)

		it("reads the value of Tracker.ReadReputation tables", function()
			local before = { id = 730, name = "Stormpike Guard", reaction = 6, value = 20900, min = 9000, max = 21000 }
			local after = { id = 730, name = "Stormpike Guard", reaction = 7, value = 21400, min = 21000, max = 42000 }
			assert.are.equal(500, Reputation.Delta(before, after))
			assert.are.equal(100, Reputation.Delta(21300, after))
		end)

		it("is nil, never 0, when either reading is missing or not a finite number", function()
			assert.is_nil(Reputation.Delta(nil, 100))
			assert.is_nil(Reputation.Delta(100, nil))
			assert.is_nil(Reputation.Delta("100", 200))
			assert.is_nil(Reputation.Delta(0 / 0, 200))
			assert.is_nil(Reputation.Delta(100, math.huge))
			assert.is_nil(Reputation.Delta({}, { value = 5 }))
		end)
	end)
end)
