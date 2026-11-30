local helper = require("spec.helper")

describe("TurnInStats", function()
	local TurnInStats

	before_each(function()
		TurnInStats = helper.load({ "Logic/Result.lua", "Logic/Stats.lua", "Logic/TurnInStats.lua" }).TurnInStats
	end)

	-- Synthetic item and faction IDs: the logic only uses them as keys.
	local MARK_A, MARK_B = 101, 102
	local FACTION_A, FACTION_B, FACTION_C = 501, 502, 503

	local MON_2024_01_01 = 1704067200 -- Monday 2024-01-01 00:00:00 UTC
	local DAY = 86400

	local function turnin(at, marks, honor, reputation)
		return { at = at, questId = 9001, marks = marks, honor = honor, reputation = reputation }
	end

	it("refuses to load without Logic/Stats.lua", function()
		assert.has_error(function()
			helper.load("Logic/TurnInStats.lua")
		end)
	end)

	describe("Summarize", function()
		it("returns empty totals for no turn-ins", function()
			local empty = { count = 0, marks = {}, reputation = {} }
			assert.are.same(empty, TurnInStats.Summarize({}))
			assert.are.same(empty, TurnInStats.Summarize(nil))
			assert.are.same(empty, TurnInStats.Summarize("junk", 1, 2))
			assert.is_nil(TurnInStats.Summarize({}).honor)
		end)

		it("sums marks by item, honor and reputation by faction", function()
			local turnins = {
				turnin(1000, { [MARK_A] = 3 }, 200, { [FACTION_A] = 35 }),
				turnin(2000, { [MARK_A] = 1, [MARK_B] = 3 }, 150, { [FACTION_A] = 10, [FACTION_B] = 25 }),
			}
			assert.are.same({
				count = 2,
				marks = { [MARK_A] = 4, [MARK_B] = 3 },
				honor = 350,
				reputation = { [FACTION_A] = 45, [FACTION_B] = 25 },
			}, TurnInStats.Summarize(turnins))
		end)

		it("counts records with missing fields without adding the missing field", function()
			local turnins = {
				{ at = 1000, questId = 9001 },
				turnin(1100, nil, 120, nil),
				turnin(1200, { [MARK_B] = 3 }, nil, { [FACTION_C] = 50 }),
				turnin(1300, "junk", "120", "junk"),
			}
			assert.are.same({
				count = 4,
				marks = { [MARK_B] = 3 },
				honor = 120,
				reputation = { [FACTION_C] = 50 },
			}, TurnInStats.Summarize(turnins))
		end)

		it("leaves honor nil when no record has a numeric honor", function()
			local turnins = {
				turnin(1000, { [MARK_A] = 3 }, nil, nil),
				turnin(1100, nil, "200", nil),
				turnin(1200, nil, 0 / 0, nil),
			}
			local summary = TurnInStats.Summarize(turnins)
			assert.are.equal(3, summary.count)
			assert.is_nil(summary.honor)
		end)

		it("keeps a zero honor as a known value", function()
			assert.are.equal(0, TurnInStats.Summarize({ turnin(1000, nil, 0, nil) }).honor)
		end)

		it("skips non-numeric counts and unusable keys inside marks and reputation", function()
			local turnins = {
				turnin(1000, { [MARK_A] = "3", [MARK_B] = 2, [""] = 1 }, nil, { [FACTION_A] = 0 / 0, [FACTION_B] = 5 }),
			}
			local summary = TurnInStats.Summarize(turnins)
			assert.are.same({ [MARK_B] = 2 }, summary.marks)
			assert.are.same({ [FACTION_B] = 5 }, summary.reputation)
		end)

		it("skips entries that are not tables", function()
			local summary = TurnInStats.Summarize({ turnin(1000, { [MARK_A] = 1 }, 10, nil), "junk", 42 })
			assert.are.equal(1, summary.count)
		end)

		it("keeps turn-ins in [from, to)", function()
			local turnins = {
				turnin(999, { [MARK_A] = 1 }, 1, nil),
				turnin(1000, { [MARK_A] = 2 }, 10, nil),
				turnin(1999, { [MARK_A] = 4 }, 100, nil),
				turnin(2000, { [MARK_A] = 8 }, 1000, nil),
			}
			local summary = TurnInStats.Summarize(turnins, 1000, 2000)
			assert.are.equal(2, summary.count)
			assert.are.same({ [MARK_A] = 6 }, summary.marks)
			assert.are.equal(110, summary.honor)

			assert.are.equal(3, TurnInStats.Summarize(turnins, 1000, nil).count)
			assert.are.equal(3, TurnInStats.Summarize(turnins, nil, 2000).count)
			assert.are.equal(4, TurnInStats.Summarize(turnins, nil, nil).count)
		end)

		it("counts a record without a time only when the range is unbounded", function()
			local turnins = { turnin(nil, { [MARK_A] = 3 }, 50, nil), turnin("1500", nil, 10, nil) }
			assert.are.equal(2, TurnInStats.Summarize(turnins).count)
			assert.are.equal(0, TurnInStats.Summarize(turnins, 0, nil).count)
			assert.are.equal(0, TurnInStats.Summarize(turnins, nil, 3000).count)
		end)

		it("does not modify the records", function()
			local turnins = { turnin(1000, { [MARK_A] = 3 }, 200, { [FACTION_A] = 35 }) }
			local summary = TurnInStats.Summarize(turnins)
			summary.marks[MARK_A] = 99
			summary.reputation[FACTION_A] = 99
			assert.are.same(turnin(1000, { [MARK_A] = 3 }, 200, { [FACTION_A] = 35 }), turnins[1])
		end)
	end)

	describe("Periods", function()
		local function periods(turnins, now)
			return TurnInStats.Periods(turnins, now, os.date("!*t", now))
		end

		it("returns empty summaries for no turn-ins", function()
			local empty = { count = 0, marks = {}, reputation = {} }
			local now = MON_2024_01_01 + 12 * 3600
			assert.are.same({ today = empty, week = empty, all = empty }, periods({}, now))
		end)

		it("splits turn-ins across today, this week and all time", function()
			local now = MON_2024_01_01 + 3 * DAY + 12 * 3600 -- Thursday noon
			local turnins = {
				turnin(MON_2024_01_01 - 1, { [MARK_A] = 3 }, 100, { [FACTION_A] = 10 }), -- last week
				turnin(MON_2024_01_01, { [MARK_B] = 3 }, 200, { [FACTION_B] = 20 }), -- Monday 00:00
				turnin(MON_2024_01_01 + 3 * DAY - 1, { [MARK_A] = 1 }, 300, nil), -- Wednesday 23:59:59
				turnin(MON_2024_01_01 + 3 * DAY, { [MARK_A] = 2 }, 400, { [FACTION_A] = 5 }), -- today 00:00
				turnin(now - 60, nil, nil, { [FACTION_C] = 7 }), -- today, no marks or honor
			}
			local p = periods(turnins, now)

			assert.are.same({
				count = 2,
				marks = { [MARK_A] = 2 },
				honor = 400,
				reputation = { [FACTION_A] = 5, [FACTION_C] = 7 },
			}, p.today)
			assert.are.same({
				count = 4,
				marks = { [MARK_A] = 3, [MARK_B] = 3 },
				honor = 900,
				reputation = { [FACTION_A] = 5, [FACTION_B] = 20, [FACTION_C] = 7 },
			}, p.week)
			assert.are.same({
				count = 5,
				marks = { [MARK_A] = 6, [MARK_B] = 3 },
				honor = 1000,
				reputation = { [FACTION_A] = 15, [FACTION_B] = 20, [FACTION_C] = 7 },
			}, p.all)
		end)

		it("uses the week that started on Monday when now is a Sunday", function()
			local now = MON_2024_01_01 - 1 -- Sunday 2023-12-31 23:59:59
			local turnins = {
				turnin(MON_2024_01_01 - 7 * DAY - 1, { [MARK_A] = 1 }, nil, nil), -- the week before
				turnin(MON_2024_01_01 - 7 * DAY, { [MARK_A] = 1 }, nil, nil), -- Monday 2023-12-25
				turnin(MON_2024_01_01 - DAY, { [MARK_A] = 1 }, nil, nil), -- Sunday 00:00
			}
			local p = periods(turnins, now)
			assert.are.equal(1, p.today.count)
			assert.are.equal(2, p.week.count)
			assert.are.equal(3, p.all.count)
		end)

		it("leaves today and week nil when the bounds cannot be computed", function()
			local turnins = { turnin(1000, { [MARK_A] = 3 }, 10, nil) }
			local p = TurnInStats.Periods(turnins, nil, nil)
			assert.is_nil(p.today)
			assert.is_nil(p.week)
			assert.are.equal(1, p.all.count)
		end)
	end)

	describe("FactionLines", function()
		local names = { [FACTION_A] = "Alpha League", [FACTION_B] = "Beta Riders", [FACTION_C] = "Gamma Guard" }

		it("returns no rows for no reputation", function()
			assert.are.same({}, TurnInStats.FactionLines({}, names))
			assert.are.same({}, TurnInStats.FactionLines(nil, names))
		end)

		it("sorts by value descending, then by name", function()
			local rows = TurnInStats.FactionLines({ [FACTION_A] = 10, [FACTION_B] = 40, [FACTION_C] = 10 }, names)
			assert.are.same({
				{ factionId = FACTION_B, name = "Beta Riders", value = 40 },
				{ factionId = FACTION_A, name = "Alpha League", value = 10 },
				{ factionId = FACTION_C, name = "Gamma Guard", value = 10 },
			}, rows)
		end)

		it("names a faction without a name by its ID", function()
			local rows = TurnInStats.FactionLines({ [FACTION_A] = 5, [999] = 5 }, { [FACTION_A] = "" })
			assert.are.same({
				{ factionId = FACTION_A, name = "Faction 501", value = 5 },
				{ factionId = 999, name = "Faction 999", value = 5 },
			}, rows)
			assert.are.same(
				{ { factionId = FACTION_A, name = "Faction 501", value = 5 } },
				TurnInStats.FactionLines({ [FACTION_A] = 5 }, nil)
			)
		end)

		it("skips non-numeric values and returns a dense array", function()
			local rows = TurnInStats.FactionLines({ [FACTION_A] = "10", [FACTION_B] = 0 / 0, [FACTION_C] = 3 }, names)
			assert.are.equal(1, #rows)
			assert.are.same({ factionId = FACTION_C, name = "Gamma Guard", value = 3 }, rows[1])
		end)

		it("takes a summary's reputation", function()
			local summary = TurnInStats.Summarize({
				turnin(1000, nil, nil, { [FACTION_A] = 10 }),
				turnin(2000, nil, nil, { [FACTION_A] = 15, [FACTION_B] = 20 }),
			})
			local rows = TurnInStats.FactionLines(summary.reputation, names)
			assert.are.same({
				{ factionId = FACTION_A, name = "Alpha League", value = 25 },
				{ factionId = FACTION_B, name = "Beta Riders", value = 20 },
			}, rows)
		end)
	end)

	describe("MarkTotal", function()
		it("sums the marks of a summary", function()
			local summary = TurnInStats.Summarize({
				turnin(1000, { [101] = 3 }),
				turnin(2000, { [101] = 3, [102] = 2 }),
			})
			assert.are.equal(8, TurnInStats.MarkTotal(summary.marks))
		end)

		it("is 0 with no marks and skips unusable entries", function()
			assert.are.equal(0, TurnInStats.MarkTotal(nil))
			assert.are.equal(0, TurnInStats.MarkTotal({}))
			assert.are.equal(2, TurnInStats.MarkTotal({ [101] = 2, [102] = "3", [103] = 0 / 0, [""] = 4 }))
		end)
	end)

	describe("MarkLines", function()
		it("names the marks and sorts them by count descending, then by name", function()
			local rows = TurnInStats.MarkLines({ [101] = 3, [102] = 6, [103] = 3 }, {
				[101] = "Alpha Mark",
				[102] = "Beta Mark",
				[103] = "Gamma Mark",
			})
			assert.are.same({
				{ itemId = 102, name = "Beta Mark", value = 6 },
				{ itemId = 101, name = "Alpha Mark", value = 3 },
				{ itemId = 103, name = "Gamma Mark", value = 3 },
			}, rows)
		end)

		it("names a mark without a name by its ID", function()
			assert.are.same(
				{ { itemId = 101, name = "Mark 101", value = 3 } },
				TurnInStats.MarkLines({ [101] = 3 }, nil)
			)
			assert.are.same({}, TurnInStats.MarkLines(nil, nil))
		end)
	end)
end)
