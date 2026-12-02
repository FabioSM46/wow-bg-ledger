local helper = require("spec.helper")

describe("Query", function()
	local Query, Stats

	before_each(function()
		local ns = helper.load({ "Logic/Result.lua", "Logic/Stats.lua", "Logic/Query.lua" })
		Query, Stats = ns.Query, ns.Stats
	end)

	-- Stands for nil in the overrides of match(): pairs never sees a nil value.
	local NIL = {}

	-- A v1 match record (Logic/Session.lua), with overrides.
	local function match(fields)
		local m = {
			map = "Warsong Gulch",
			instanceId = 7,
			startedAt = 1000,
			endedAt = 2000,
			duration = 1000,
			faction = "Horde",
			result = "win",
			winnerRaw = 0,
			honorBefore = 100,
			honorAfter = 150,
			score = { killingBlows = 3, honorableKills = 10, deaths = 2 },
		}
		for k, v in pairs(fields or {}) do
			if v == NIL then
				m[k] = nil
			else
				m[k] = v
			end
		end
		return m
	end

	-- The ids of rows, in order, to compare orders without comparing whole records.
	local function ids(rows)
		local out = {}
		for i, row in ipairs(rows) do
			out[i] = row.id
		end
		return out
	end

	describe("Apply", function()
		local matches

		before_each(function()
			matches = {
				match({ id = 1, map = "Warsong Gulch", result = "win", endedAt = 1000 }),
				match({ id = 2, map = "Arathi Basin", result = "loss", endedAt = 2000 }),
				match({ id = 3, map = "Warsong Gulch", result = "draw", endedAt = 3000 }),
				match({ id = 4, map = "Alterac Valley", result = "left", endedAt = 4000 }),
				match({ id = 5, map = "Warsong Gulch", result = "loss", endedAt = 5000 }),
			}
		end)

		it("returns every match, in order, for an empty or missing filter", function()
			assert.are.same({ 1, 2, 3, 4, 5 }, ids(Query.Apply(matches, {})))
			assert.are.same({ 1, 2, 3, 4, 5 }, ids(Query.Apply(matches, nil)))
		end)

		it("returns a new array and leaves the input untouched", function()
			local before = helper.copy(matches)
			local out = Query.Apply(matches, {})
			assert.are_not.equal(matches, out)
			assert.are.same(before, matches)
		end)

		it("returns an empty array for an empty or missing list", function()
			assert.are.same({}, Query.Apply({}, { map = "Warsong Gulch" }))
			assert.are.same({}, Query.Apply(nil, {}))
			assert.are.same({}, Query.Apply(nil, { from = 0 }))
		end)

		it("filters by map", function()
			assert.are.same({ 1, 3, 5 }, ids(Query.Apply(matches, { map = "Warsong Gulch" })))
			assert.are.same({}, ids(Query.Apply(matches, { map = "Eye of the Storm" })))
		end)

		it("filters by result", function()
			assert.are.same({ 2, 5 }, ids(Query.Apply(matches, { result = "loss" })))
			assert.are.same({ 1 }, ids(Query.Apply(matches, { result = "win" })))
			assert.are.same({ 3 }, ids(Query.Apply(matches, { result = "draw" })))
			assert.are.same({ 4 }, ids(Query.Apply(matches, { result = "left" })))
		end)

		it("filters by from and to as a half-open range", function()
			assert.are.same({ 3, 4, 5 }, ids(Query.Apply(matches, { from = 3000 })))
			assert.are.same({ 1, 2 }, ids(Query.Apply(matches, { to = 3000 })))
			assert.are.same({ 2, 3 }, ids(Query.Apply(matches, { from = 2000, to = 4000 })))
		end)

		it("uses the same time rule as Stats.Filter", function()
			local mixed = {
				match({ id = 1, endedAt = NIL, startedAt = 1500 }),
				match({ id = 2, endedAt = 2500 }),
				match({ id = 3, endedAt = NIL, startedAt = NIL }),
			}
			assert.are.same(ids(Stats.Filter(mixed, 1000, 3000)), ids(Query.Apply(mixed, { from = 1000, to = 3000 })))
			assert.are.same({ 1, 2 }, ids(Query.Apply(mixed, { from = 1000 })))
		end)

		it("keeps a match with no time when no time bound is set", function()
			local timeless = { match({ id = 1, endedAt = NIL, startedAt = NIL }) }
			assert.are.same({ 1 }, ids(Query.Apply(timeless, {})))
			assert.are.same({ 1 }, ids(Query.Apply(timeless, { map = "Warsong Gulch" })))
		end)

		it("combines every filter", function()
			assert.are.same(
				{ 5 },
				ids(Query.Apply(matches, { map = "Warsong Gulch", result = "loss", from = 2000, to = 6000 }))
			)
			assert.are.same({}, ids(Query.Apply(matches, { map = "Warsong Gulch", result = "loss", to = 5000 })))
		end)

		it("skips entries that are not tables and stays dense", function()
			local holey = { match({ id = 1 }), "junk", match({ id = 2 }) }
			local out = Query.Apply(holey, {})
			assert.are.same({ 1, 2 }, ids(out))
			assert.are.equal(2, #out)
		end)
	end)

	describe("Sort", function()
		it("returns an empty array for an empty or missing list", function()
			assert.are.same({}, Query.Sort({}, "date", true))
			assert.are.same({}, Query.Sort(nil, "map", false))
		end)

		it("returns a new array and leaves the input untouched", function()
			local rows = { match({ id = 1, endedAt = 2 }), match({ id = 2, endedAt = 1 }) }
			local before = helper.copy(rows)
			local out = Query.Sort(rows, "date", false)
			assert.are_not.equal(rows, out)
			assert.are.same(before, rows)
			assert.are.same({ 2, 1 }, ids(out))
		end)

		it("sorts by date: endedAt, else startedAt, nil last", function()
			local rows = {
				match({ id = 1, endedAt = 3000 }),
				match({ id = 2, endedAt = NIL, startedAt = NIL }),
				match({ id = 3, endedAt = NIL, startedAt = 2000 }),
				match({ id = 4, endedAt = 1000 }),
			}
			assert.are.same({ 4, 3, 1, 2 }, ids(Query.Sort(rows, "date", false)))
			assert.are.same({ 1, 3, 4, 2 }, ids(Query.Sort(rows, "date", true)))
		end)

		it("sorts by an unknown column as by date", function()
			local rows = { match({ id = 1, endedAt = 1 }), match({ id = 2, endedAt = 2 }) }
			assert.are.same({ 2, 1 }, ids(Query.Sort(rows, "nope", true)))
			assert.are.same({ 1, 2 }, ids(Query.Sort(rows, nil, false)))
		end)

		it("sorts by map, nil last", function()
			local rows = {
				match({ id = 1, map = "Warsong Gulch" }),
				match({ id = 2, map = NIL }),
				match({ id = 3, map = "Alterac Valley" }),
				match({ id = 4, map = "Arathi Basin" }),
			}
			assert.are.same({ 3, 4, 1, 2 }, ids(Query.Sort(rows, "map", false)))
			assert.are.same({ 1, 4, 3, 2 }, ids(Query.Sort(rows, "map", true)))
		end)

		it("sorts by result as win, loss, draw, left, unknown last", function()
			local rows = {
				match({ id = 1, result = "left" }),
				match({ id = 2, result = "draw" }),
				match({ id = 3, result = NIL }),
				match({ id = 4, result = "win" }),
				match({ id = 5, result = "loss" }),
				match({ id = 6, result = "bogus" }),
			}
			assert.are.same({ 4, 5, 2, 1 }, { unpack(ids(Query.Sort(rows, "result", false)), 1, 4) })
			assert.are.same({ 1, 2, 5, 4 }, { unpack(ids(Query.Sort(rows, "result", true)), 1, 4) })
			local last = { unpack(ids(Query.Sort(rows, "result", true)), 5, 6) }
			table.sort(last)
			assert.are.same({ 3, 6 }, last)
		end)

		it("sorts by duration, nil last", function()
			local rows = {
				match({ id = 1, duration = 600 }),
				match({ id = 2, duration = NIL }),
				match({ id = 3, duration = 300 }),
				match({ id = 4, duration = 0 / 0 }),
			}
			assert.are.same({ 3, 1 }, { unpack(ids(Query.Sort(rows, "duration", false)), 1, 2) })
			assert.are.same({ 1, 3 }, { unpack(ids(Query.Sort(rows, "duration", true)), 1, 2) })
		end)

		it("sorts by honor delta as Stats computes it, nil last", function()
			local rows = {
				match({ id = 1, honorBefore = 100, honorAfter = 300 }),
				match({ id = 2, honorBefore = 100, honorAfter = 50 }),
				match({ id = 3, honorBefore = 100, honorAfter = 110 }),
				match({ id = 4, honorBefore = NIL }),
			}
			assert.are.same({ 3, 1, 2, 4 }, ids(Query.Sort(rows, "honor", false)))
			assert.are.same({ 1, 3, 2, 4 }, ids(Query.Sort(rows, "honor", true)))
		end)

		it("sorts by the currency delta ahead of the scoreboard honor", function()
			local rows = {
				match({ id = 1, honorBefore = 100, honorAfter = 300 }),
				match({
					id = 2,
					honorBefore = 100,
					honorAfter = 110,
					score = { killingBlows = 0, honorableKills = 0, deaths = 0, honorGained = 5 },
				}),
				match({
					id = 3,
					honorBefore = NIL,
					score = { killingBlows = 0, honorableKills = 0, deaths = 0, honorGained = 150 },
				}),
			}
			assert.are.same({ 1, 3, 2 }, ids(Query.Sort(rows, "honor", true)))
		end)

		local SCORE_COLUMNS = { kb = "killingBlows", hk = "honorableKills", deaths = "deaths" }
		for column, field in pairs(SCORE_COLUMNS) do
			it("sorts by " .. column .. " (score." .. field .. "), nil last", function()
				local rows = {
					match({ id = 1, score = { [field] = 5 } }),
					match({ id = 2, score = NIL }),
					match({ id = 3, score = { [field] = 1 } }),
					match({ id = 4, score = {} }),
					match({ id = 5, score = { [field] = 9 } }),
				}
				local asc = ids(Query.Sort(rows, column, false))
				local desc = ids(Query.Sort(rows, column, true))
				assert.are.same({ 3, 1, 5 }, { unpack(asc, 1, 3) })
				assert.are.same({ 5, 1, 3 }, { unpack(desc, 1, 3) })
				assert.are.same({ 2, 4 }, { unpack(asc, 4, 5) })
				assert.are.same({ 2, 4 }, { unpack(desc, 4, 5) })
			end)
		end

		it("breaks ties by date descending, then by original position", function()
			local rows = {
				match({ id = 1, map = "Arathi Basin", endedAt = 1000 }),
				match({ id = 2, map = "Arathi Basin", endedAt = 3000 }),
				match({ id = 3, map = "Arathi Basin", endedAt = 2000 }),
				match({ id = 4, map = "Arathi Basin", endedAt = 2000 }),
				match({ id = 5, map = "Arathi Basin", endedAt = NIL, startedAt = NIL }),
			}
			assert.are.same({ 2, 3, 4, 1, 5 }, ids(Query.Sort(rows, "map", false)))
			assert.are.same({ 2, 3, 4, 1, 5 }, ids(Query.Sort(rows, "map", true)))
		end)

		it("breaks ties among nil values by date descending too", function()
			local rows = {
				match({ id = 1, duration = NIL, endedAt = 1000 }),
				match({ id = 2, duration = 10 }),
				match({ id = 3, duration = NIL, endedAt = 3000 }),
			}
			assert.are.same({ 2, 3, 1 }, ids(Query.Sort(rows, "duration", false)))
			assert.are.same({ 2, 3, 1 }, ids(Query.Sort(rows, "duration", true)))
		end)

		it("skips entries that are not tables and stays dense", function()
			local out = Query.Sort({ match({ id = 1 }), 42, match({ id = 2 }) }, "date", true)
			assert.are.equal(2, #out)
		end)
	end)

	describe("PeriodRange", function()
		-- Wednesday 2025-01-15 14:30:15 in a fixed fake clock: the timestamp is arbitrary,
		-- the date table is what date("*t", now) would return for it.
		local NOW = 1000000
		local WEDNESDAY = { year = 2025, month = 1, day = 15, wday = 4, hour = 14, min = 30, sec = 15 }
		local SINCE_MIDNIGHT = 14 * 3600 + 30 * 60 + 15

		it("lists the presets in order", function()
			assert.are.same({ "today", "week", "30days", "all" }, Query.PERIODS)
		end)

		it("today starts at midnight", function()
			local from, to = Query.PeriodRange("today", NOW, WEDNESDAY)
			assert.are.equal(NOW - SINCE_MIDNIGHT, from)
			assert.is_nil(to)
		end)

		it("week starts on Monday at midnight", function()
			local from, to = Query.PeriodRange("week", NOW, WEDNESDAY)
			assert.are.equal(NOW - SINCE_MIDNIGHT - 2 * 86400, from)
			assert.is_nil(to)
		end)

		it("today and week match Stats.PeriodBounds", function()
			local bounds = Stats.PeriodBounds(NOW, WEDNESDAY)
			assert.are.equal(bounds.today, (Query.PeriodRange("today", NOW, WEDNESDAY)))
			assert.are.equal(bounds.week, (Query.PeriodRange("week", NOW, WEDNESDAY)))
		end)

		it("30days starts thirty days before now", function()
			local from, to = Query.PeriodRange("30days", NOW, WEDNESDAY)
			assert.are.equal(NOW - 30 * 86400, from)
			assert.is_nil(to)
			assert.are.equal(NOW - 30 * 86400, (Query.PeriodRange("30days", NOW, nil)))
		end)

		it("all is unbounded", function()
			local from, to = Query.PeriodRange("all", NOW, WEDNESDAY)
			assert.is_nil(from)
			assert.is_nil(to)
		end)

		it("an unknown period behaves as all", function()
			for _, period in ipairs({ "year", "", 7 }) do
				local from, to = Query.PeriodRange(period, NOW, WEDNESDAY)
				assert.is_nil(from)
				assert.is_nil(to)
			end
			local from, to = Query.PeriodRange(nil, NOW, WEDNESDAY)
			assert.is_nil(from)
			assert.is_nil(to)
		end)

		it("is unbounded when the clock is not usable", function()
			assert.is_nil((Query.PeriodRange("today", nil, WEDNESDAY)))
			assert.is_nil((Query.PeriodRange("week", NOW, nil)))
			assert.is_nil((Query.PeriodRange("week", NOW, { wday = 4 })))
			assert.is_nil((Query.PeriodRange("30days", "now", WEDNESDAY)))
		end)

		it("feeds Apply", function()
			local matches = {
				match({ id = 1, endedAt = NOW - 40 * 86400 }),
				match({ id = 2, endedAt = NOW - 10 * 86400 }),
				match({ id = 3, endedAt = NOW - 2 * 86400 - 3600 }),
				match({ id = 4, endedAt = NOW - 60 }),
			}
			local from, to = Query.PeriodRange("30days", NOW, WEDNESDAY)
			assert.are.same({ 2, 3, 4 }, ids(Query.Apply(matches, { from = from, to = to })))
			from, to = Query.PeriodRange("week", NOW, WEDNESDAY)
			assert.are.same({ 3, 4 }, ids(Query.Apply(matches, { from = from, to = to })))
			from, to = Query.PeriodRange("today", NOW, WEDNESDAY)
			assert.are.same({ 4 }, ids(Query.Apply(matches, { from = from, to = to })))
		end)
	end)

	describe("Maps", function()
		it("returns the distinct map names in alphabetical order", function()
			local matches = {
				match({ map = "Warsong Gulch" }),
				match({ map = "Arathi Basin" }),
				match({ map = "Warsong Gulch" }),
				match({ map = "Alterac Valley" }),
				match({ map = "Arathi Basin" }),
			}
			assert.are.same({ "Alterac Valley", "Arathi Basin", "Warsong Gulch" }, Query.Maps(matches))
		end)

		it("ignores matches with no map name and entries that are not tables", function()
			local matches = { match({ map = NIL }), "junk", match({ map = 12 }), match({ map = "Arathi Basin" }) }
			assert.are.same({ "Arathi Basin" }, Query.Maps(matches))
		end)

		it("returns an empty array for an empty or missing list", function()
			assert.are.same({}, Query.Maps({}))
			assert.are.same({}, Query.Maps(nil))
		end)
	end)

	describe("MatchHonor", function()
		it("is the rule Stats uses", function()
			assert.are.equal(Stats.MatchHonor, Query.MatchHonor)
		end)

		it("is honorAfter - honorBefore when it is the larger, else the scoreboard honor", function()
			local scored = match({ honorBefore = 100, honorAfter = 150 })
			scored.score = { killingBlows = 1, honorableKills = 2, deaths = 3, honorGained = 40 }
			assert.are.equal(50, Query.MatchHonor(scored))
			scored.honorAfter = nil
			assert.are.equal(40, Query.MatchHonor(scored))
			assert.are.equal(50, Query.MatchHonor(match({ honorBefore = 100, honorAfter = 150 })))
			assert.are.equal(0, Query.MatchHonor(match({ honorBefore = 100, honorAfter = 100 })))
		end)

		it("is nil for a negative delta, a missing side or a non-table", function()
			assert.is_nil(Query.MatchHonor(match({ honorBefore = 100, honorAfter = 90 })))
			assert.is_nil(Query.MatchHonor(match({ honorBefore = NIL })))
			assert.is_nil(Query.MatchHonor(match({ honorAfter = "150" })))
			assert.is_nil(Query.MatchHonor(nil))
		end)
	end)
end)
