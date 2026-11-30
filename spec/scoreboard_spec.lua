local helper = require("spec.helper")

describe("Scoreboard", function()
	local Scoreboard

	before_each(function()
		Scoreboard = helper.load("Logic/Scoreboard.lua").Scoreboard
	end)

	describe("BaseName", function()
		it("keeps the part before the first dash", function()
			assert.are.equal("Tester", Scoreboard.BaseName("Tester-Some Realm"))
			assert.are.equal("Tester", Scoreboard.BaseName("Tester-A-B"))
			assert.are.equal("Tester", Scoreboard.BaseName("Tester"))
		end)

		it("is nil for anything but a non-empty name", function()
			assert.is_nil(Scoreboard.BaseName(nil))
			assert.is_nil(Scoreboard.BaseName(""))
			assert.is_nil(Scoreboard.BaseName("-Realm"))
			assert.is_nil(Scoreboard.BaseName(42))
			assert.is_nil(Scoreboard.BaseName({}))
		end)
	end)

	describe("Match", function()
		local me = { name = "Tester", realm = "Realm", guid = "Player-1-0001" }

		it("matches by GUID first, whatever the name", function()
			assert.are.equal("guid", Scoreboard.Match({ name = "Other", guid = "Player-1-0001" }, me))
		end)

		it("rejects a row whose GUID differs, even with the player's name", function()
			assert.is_nil(Scoreboard.Match({ name = "Tester", guid = "Player-2-0002" }, me))
		end)

		it("matches by plain name and by Name-Realm with the player's realm", function()
			assert.are.equal("name", Scoreboard.Match({ name = "Tester" }, me))
			assert.are.equal("name", Scoreboard.Match({ name = "Tester-Realm" }, me))
			assert.are.equal("name", Scoreboard.Match({ name = "Tester", guid = "" }, me))
		end)

		it("matches Name-AnyRealm by its base name", function()
			assert.are.equal("baseName", Scoreboard.Match({ name = "Tester-OtherRealm" }, me))
			assert.are.equal("baseName", Scoreboard.Match({ name = "Tester-Realm" }, { name = "Tester" }))
		end)

		it("lets the names decide when the two GUIDs differ only in format", function()
			assert.are.equal("name", Scoreboard.Match({ name = "Tester", guid = "0x0000000000ABCDEF" }, me))
			assert.are.equal("baseName", Scoreboard.Match({ name = "Tester-OtherRealm", guid = "unknown" }, me))
			assert.is_nil(Scoreboard.Match({ name = "Other", guid = "0x0000000000ABCDEF" }, me))
		end)

		it("recognises only the Player-<server>-<hex> shape as a player GUID", function()
			assert.is_true(Scoreboard.IsPlayerGuid("Player-1-0001"))
			assert.is_true(Scoreboard.IsPlayerGuid("Player-4904-0A1B2C3D"))
			assert.is_false(Scoreboard.IsPlayerGuid("0x0000000000ABCDEF"))
			assert.is_false(Scoreboard.IsPlayerGuid("Creature-0-1-2-3-4-5"))
			assert.is_false(Scoreboard.IsPlayerGuid(nil))
		end)

		it("falls back to names when only one side has a GUID", function()
			assert.are.equal("name", Scoreboard.Match({ name = "Tester", guid = "Player-9-0009" }, { name = "Tester" }))
		end)

		it("compares names case-sensitively and never by prefix", function()
			assert.is_nil(Scoreboard.Match({ name = "tester" }, me))
			assert.is_nil(Scoreboard.Match({ name = "Testers" }, me))
			assert.is_nil(Scoreboard.Match({ name = "Test-Realm" }, me))
		end)

		it("skips a row whose name is not a string", function()
			assert.is_nil(Scoreboard.Match({ name = 7 }, me))
			assert.is_nil(Scoreboard.Match({ name = { "Tester" } }, me))
			assert.is_nil(Scoreboard.Match({}, me))
			assert.is_nil(Scoreboard.Match(nil, me))
			assert.is_nil(Scoreboard.Match({ name = "Tester" }, { name = nil }))
		end)
	end)

	describe("FindOwn", function()
		local me = { name = "Tester", realm = "Realm", guid = "Player-1-0001" }

		it("prefers a GUID match over an earlier name match", function()
			local rows = {
				{ name = "Tester-OtherRealm" },
				{ name = "Tester" },
				{ name = "Someone", guid = "Player-1-0001" },
			}
			assert.are.same({ 3, "guid" }, { Scoreboard.FindOwn(rows, me) })
		end)

		it("prefers an exact name over an earlier base-name match", function()
			local rows = { { name = "Tester-OtherRealm" }, { name = "Tester-Realm" } }
			assert.are.same({ 2, "name" }, { Scoreboard.FindOwn(rows, me) })
		end)

		it("takes the first row among rows found by exact name", function()
			local rows = { { name = "Other" }, { name = "Tester" }, { name = "Tester-Realm" } }
			assert.are.same({ 2, "name" }, { Scoreboard.FindOwn(rows, me) })
		end)

		it("takes a single base-name match", function()
			local rows = { { name = "Other-A" }, { name = "Tester-A" }, { name = "Testers-B" } }
			assert.are.same({ 2, "baseName" }, { Scoreboard.FindOwn(rows, me) })
		end)

		it("refuses to guess between two base-name matches", function()
			local rows = { { name = "Other" }, { name = "Tester-A" }, { name = "Tester-B" } }
			assert.is_nil(Scoreboard.FindOwn(rows, me))
			assert.is_nil(Scoreboard.FindOwn(rows, { name = "Tester" }))
		end)

		it("still takes a stronger match next to two base-name matches", function()
			local rows = { { name = "Tester-A" }, { name = "Tester-B" }, { name = "Tester-Realm" } }
			assert.are.same({ 3, "name" }, { Scoreboard.FindOwn(rows, me) })
		end)

		it("finds nothing in an empty or foreign scoreboard", function()
			assert.is_nil(Scoreboard.FindOwn({}, me))
			assert.is_nil(Scoreboard.FindOwn({ { name = "Other" }, { name = 3 }, {} }, me))
			assert.is_nil(Scoreboard.FindOwn(nil, me))
		end)
	end)

	describe("HonorFromRow", function()
		local me = { name = "Tester", realm = "Realm", guid = "Player-1-0001" }

		it("takes the honor of a row with the player's base name", function()
			assert.are.equal(400, Scoreboard.HonorFromRow({ name = "Tester", honorGained = 400 }, me))
			assert.are.equal(400, Scoreboard.HonorFromRow({ name = "Tester-AnyRealm", honorGained = 400 }, me))
			assert.are.equal(0, Scoreboard.HonorFromRow({ name = "Tester", honorGained = 0 }, me))
		end)

		it("refuses someone else's row, whatever its honor", function()
			assert.is_nil(Scoreboard.HonorFromRow({ name = "Other", honorGained = 400 }, me))
			assert.is_nil(Scoreboard.HonorFromRow({ name = "Testers", honorGained = 400 }, me))
			assert.is_nil(Scoreboard.HonorFromRow({ name = 42, honorGained = 400 }, me))
			assert.is_nil(Scoreboard.HonorFromRow({ honorGained = 400 }, me))
		end)

		it("is nil, never 0, for an honor that is not a number", function()
			for _, honor in ipairs({ "400", 0 / 0, true }) do
				assert.is_nil(Scoreboard.HonorFromRow({ name = "Tester", honorGained = honor }, me))
			end
			assert.is_nil(Scoreboard.HonorFromRow({ name = "Tester" }, me))
			assert.is_nil(Scoreboard.HonorFromRow(nil, me))
			assert.is_nil(Scoreboard.HonorFromRow({ name = "Tester", honorGained = 1 }, nil))
		end)
	end)

	describe("Score", function()
		it("returns the three columns when all are numbers", function()
			assert.are.same(
				{ killingBlows = 1, honorableKills = 2, deaths = 0 },
				Scoreboard.Score({ name = "Tester", killingBlows = 1, honorableKills = 2, deaths = 0 })
			)
		end)

		it("carries the scoreboard honor when it is a number", function()
			assert.are.same(
				{ killingBlows = 11, honorableKills = 38, deaths = 5, honorGained = 400 },
				Scoreboard.Score({ killingBlows = 11, honorableKills = 38, deaths = 5, honorGained = 400 })
			)
			assert.are.equal(
				0,
				Scoreboard.Score({ killingBlows = 0, honorableKills = 0, deaths = 0, honorGained = 0 }).honorGained
			)
		end)

		it("leaves a missing or non-numeric scoreboard honor nil, never 0, and keeps the line", function()
			for _, honor in ipairs({ "400", 0 / 0, true }) do
				local score =
					Scoreboard.Score({ killingBlows = 1, honorableKills = 2, deaths = 3, honorGained = honor })
				assert.are.same({ killingBlows = 1, honorableKills = 2, deaths = 3 }, score)
			end
			assert.is_nil(Scoreboard.Score({ killingBlows = 1, honorableKills = 2, deaths = 3 }).honorGained)
		end)

		it("is nil without the three columns, whatever the scoreboard honor", function()
			assert.is_nil(Scoreboard.Score({ killingBlows = 1, deaths = 3, honorGained = 400 }))
		end)

		it("is nil when any column is missing or not a number", function()
			assert.is_nil(Scoreboard.Score({ killingBlows = 1, honorableKills = nil, deaths = 0 }))
			assert.is_nil(Scoreboard.Score({ killingBlows = "1", honorableKills = 2, deaths = 0 }))
			assert.is_nil(Scoreboard.Score({ killingBlows = 0 / 0, honorableKills = 2, deaths = 0 }))
			assert.is_nil(Scoreboard.Score(nil))
		end)
	end)
end)
