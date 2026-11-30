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

	describe("IsBattlegroundFaction", function()
		it("is true for each battleground's faction, either side", function()
			for _, id in ipairs({ 730, 729, 890, 889, 509, 510 }) do
				assert.is_true(Reputation.IsBattlegroundFaction(id))
			end
		end)

		it("is false for any other value", function()
			for _, value in ipairs({ 0, 72, 1, "730", 730.5, true }) do
				assert.is_false(Reputation.IsBattlegroundFaction(value))
			end
			assert.is_false(Reputation.IsBattlegroundFaction(nil))
		end)
	end)

	describe("DefaultFaction", function()
		local function match(gains)
			return { map = "any", reputation = gains }
		end

		it("is Alterac Valley's faction for the side without recorded reputation", function()
			assert.are.equal(730, Reputation.DefaultFaction({}, "Alliance"))
			assert.are.equal(729, Reputation.DefaultFaction(nil, "Horde"))
			assert.are.equal(729, Reputation.DefaultFaction({ { map = "Warsong Gulch" } }, "Horde"))
			assert.are.equal(729, Reputation.DefaultFaction({ match({ [889] = 0 }) }, "Horde"))
		end)

		it("picks the side's battleground faction with the most recorded reputation", function()
			local matches = {
				match({ [889] = 35 }),
				match({ [510] = 20 }),
				match({ [889] = 40 }),
				match({ [729] = 60 }),
				match({ [510] = 70 }),
			}
			assert.are.equal(510, Reputation.DefaultFaction(matches, "Horde"))
		end)

		it("counts only the side's factions", function()
			local matches = { match({ [890] = 500 }), match({ [889] = 10 }) }
			assert.are.equal(889, Reputation.DefaultFaction(matches, "Horde"))
			assert.are.equal(890, Reputation.DefaultFaction(matches, "Alliance"))
		end)

		it("keeps the earlier map on a tie", function()
			local matches = { match({ [890] = 50 }), match({ [730] = 50 }), match({ [509] = 50 }) }
			assert.are.equal(730, Reputation.DefaultFaction(matches, "Alliance"))
			matches = { match({ [509] = 50 }), match({ [890] = 50 }) }
			assert.are.equal(890, Reputation.DefaultFaction(matches, "Alliance"))
		end)

		it("skips unusable matches and gains, and modifies nothing", function()
			local matches = {
				"garbage",
				match("oops"),
				match({ [509] = "300", [890] = math.huge }),
				match({ [509] = 5 }),
			}
			local before = helper.copy(matches)
			assert.are.equal(509, Reputation.DefaultFaction(matches, "Alliance"))
			assert.are.same(before, matches)
		end)

		it("is nil for an unknown side", function()
			assert.is_nil(Reputation.DefaultFaction({}, nil))
			assert.is_nil(Reputation.DefaultFaction({}, "Neutral"))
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
