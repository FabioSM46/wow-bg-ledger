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

		it("takes the first row among rows found the same way", function()
			local rows = { { name = "Other" }, { name = "Tester-A" }, { name = "Tester-B" } }
			assert.are.same({ 2, "baseName" }, { Scoreboard.FindOwn(rows, me) })
		end)

		it("finds nothing in an empty or foreign scoreboard", function()
			assert.is_nil(Scoreboard.FindOwn({}, me))
			assert.is_nil(Scoreboard.FindOwn({ { name = "Other" }, { name = 3 }, {} }, me))
			assert.is_nil(Scoreboard.FindOwn(nil, me))
		end)
	end)

	describe("Score", function()
		it("returns the three columns when all are numbers", function()
			assert.are.same(
				{ killingBlows = 1, honorableKills = 2, deaths = 0 },
				Scoreboard.Score({ name = "Tester", killingBlows = 1, honorableKills = 2, deaths = 0 })
			)
		end)

		it("is nil when any column is missing or not a number", function()
			assert.is_nil(Scoreboard.Score({ killingBlows = 1, honorableKills = nil, deaths = 0 }))
			assert.is_nil(Scoreboard.Score({ killingBlows = "1", honorableKills = 2, deaths = 0 }))
			assert.is_nil(Scoreboard.Score({ killingBlows = 0 / 0, honorableKills = 2, deaths = 0 }))
			assert.is_nil(Scoreboard.Score(nil))
		end)
	end)
end)
