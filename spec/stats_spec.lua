local helper = require("spec.helper")

describe("Stats", function()
	local Stats

	before_each(function()
		Stats = helper.load({ "Logic/Result.lua", "Logic/Stats.lua" }).Stats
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

	local function defaults()
		return { marks = { win = 3, draw = 1, loss = 1, left = 0 }, winrateCountsDrawsAndLeaves = true }
	end

	describe("MatchHonor", function()
		local function scored(honorGained, fields)
			local m = match(fields)
			m.score = { killingBlows = 1, honorableKills = 2, deaths = 3, honorGained = honorGained }
			return m
		end

		it("prefers the currency delta, the honor the game credited, when it is the larger", function()
			assert.are.equal(50, Stats.MatchHonor(scored(40)))
			assert.are.equal(50, Stats.MatchHonor(scored(50)))
			assert.are.equal(50, Stats.MatchHonor(scored(0)))
			-- An Arathi Basin loss seen in game: the scoreboard said 391, the currency rose 471.
			assert.are.equal(471, Stats.MatchHonor(scored(391, { honorBefore = 1000, honorAfter = 1471 })))
		end)

		it("takes the scoreboard honor when the currency delta is below it (issue #105)", function()
			-- Two Arathi Basin losses seen in game at the 25000 honor cap: the first reached it
			-- mid-match, the second started on it and the currency did not move at all.
			assert.are.equal(294, Stats.MatchHonor(scored(294, { honorBefore = 24789, honorAfter = 25000 })))
			assert.are.equal(497, Stats.MatchHonor(scored(497, { honorBefore = 25000, honorAfter = 25000 })))
			-- A spend inside the settle window cuts the delta short the same way.
			assert.are.equal(400, Stats.MatchHonor(scored(400)))
		end)

		it("is the currency delta without a numeric scoreboard honor", function()
			assert.are.equal(50, Stats.MatchHonor(match()))
			assert.are.equal(50, Stats.MatchHonor(match({ score = NIL })))
			assert.are.equal(50, Stats.MatchHonor(scored("400")))
			assert.are.equal(50, Stats.MatchHonor(scored(0 / 0)))
			assert.are.equal(50, Stats.MatchHonor(match({ score = "junk" })))
		end)

		it("falls back to the scoreboard honor without a usable currency delta", function()
			assert.are.equal(400, Stats.MatchHonor(scored(400, { honorBefore = NIL, honorAfter = NIL })))
			assert.are.equal(400, Stats.MatchHonor(scored(400, { honorAfter = NIL })))
			assert.are.equal(400, Stats.MatchHonor(scored(400, { honorBefore = "100" })))
			assert.are.equal(0, Stats.MatchHonor(scored(0, { honorBefore = 0 / 0 })))
			-- A negative delta (a spend or a reset between the readings) is not usable.
			assert.are.equal(400, Stats.MatchHonor(scored(400, { honorBefore = 500, honorAfter = 100 })))
		end)

		it("reads the currency delta of a match left early too", function()
			-- Session.OnQueueSlotGone records a left match without a score line, so only the
			-- delta exists; should a scoreboard honor ever be present, the same rule applies.
			assert.are.equal(0, Stats.MatchHonor(match({ result = "left", honorAfter = 100, score = NIL })))
			assert.are.equal(
				120,
				Stats.MatchHonor(scored(40, { result = "left", honorBefore = 1000, honorAfter = 1120 }))
			)
		end)

		it("is nil when neither is known", function()
			assert.is_nil(Stats.MatchHonor(match({ honorAfter = NIL })))
			assert.is_nil(Stats.MatchHonor(match({ honorBefore = 500, honorAfter = 100 })))
			assert.is_nil(Stats.MatchHonor(nil))
			assert.is_nil(Stats.MatchHonor("junk"))
		end)

		it("keeps HonorDelta as the plain currency rule", function()
			assert.are.equal(50, Stats.HonorDelta(scored(400)))
		end)
	end)

	describe("Summarize", function()
		it("returns zero counts and no winrate for an empty list", function()
			assert.are.same(
				{ games = 0, wins = 0, losses = 0, draws = 0, left = 0, honor = 0, marks = 0 },
				Stats.Summarize({}, defaults())
			)
			assert.is_nil(Stats.Summarize({}, defaults()).winrate)
		end)

		it("treats a missing list like an empty one", function()
			assert.are.equal(0, Stats.Summarize(nil, defaults()).games)
		end)

		it("counts each result kind", function()
			local matches = {
				match({ result = "win" }),
				match({ result = "win" }),
				match({ result = "loss" }),
				match({ result = "draw" }),
				match({ result = "left" }),
			}
			local s = Stats.Summarize(matches, defaults())
			assert.are.equal(5, s.games)
			assert.are.equal(2, s.wins)
			assert.are.equal(1, s.losses)
			assert.are.equal(1, s.draws)
			assert.are.equal(1, s.left)
		end)

		it("skips entries without one of the four results", function()
			local matches = { match({ result = "victory" }), match({ result = NIL }), "junk", match() }
			local s = Stats.Summarize(matches, defaults())
			assert.are.equal(1, s.games)
			assert.are.equal(1, s.wins)
			assert.are.equal(3, s.marks)
			assert.are.equal(50, s.honor)
		end)

		it("counts draws and early leaves in the winrate by default (D5)", function()
			local matches = {
				match({ result = "win" }),
				match({ result = "loss" }),
				match({ result = "draw" }),
				match({ result = "left" }),
			}
			assert.are.equal(0.25, Stats.Summarize(matches, defaults()).winrate)
		end)

		it("counts only wins and losses with the toggle off", function()
			local settings = defaults()
			settings.winrateCountsDrawsAndLeaves = false
			local matches = {
				match({ result = "win" }),
				match({ result = "loss" }),
				match({ result = "draw" }),
				match({ result = "left" }),
			}
			local s = Stats.Summarize(matches, settings)
			assert.are.equal(0.5, s.winrate)
			assert.are.equal(4, s.games)
			assert.are.equal(1, s.draws)
			assert.are.equal(1, s.left)
		end)

		it("counts every result when the toggle is missing or not false", function()
			local matches = { match({ result = "win" }), match({ result = "draw" }) }
			assert.are.equal(0.5, Stats.Summarize(matches, {}).winrate)
			assert.are.equal(0.5, Stats.Summarize(matches, nil).winrate)
			assert.are.equal(0.5, Stats.Summarize(matches, { winrateCountsDrawsAndLeaves = "no" }).winrate)
		end)

		it("gives a nil winrate for a zero denominator, never NaN", function()
			local settings = defaults()
			settings.winrateCountsDrawsAndLeaves = false
			local s = Stats.Summarize({ match({ result = "draw" }), match({ result = "left" }) }, settings)
			assert.is_nil(s.winrate)
			assert.are.equal(2, s.games)
		end)

		it("gives a winrate of 0 and 1 at the extremes", function()
			assert.are.equal(0, Stats.Summarize({ match({ result = "loss" }) }, defaults()).winrate)
			assert.are.equal(1, Stats.Summarize({ match({ result = "win" }) }, defaults()).winrate)
		end)

		it("sums the honor deltas", function()
			local matches = {
				match({ honorBefore = 100, honorAfter = 150 }),
				match({ honorBefore = 150, honorAfter = 150 }),
				match({ honorBefore = 0, honorAfter = 25, result = "loss" }),
			}
			assert.are.equal(75, Stats.Summarize(matches, defaults()).honor)
		end)

		it("sums the currency delta, the scoreboard honor only where it is missing", function()
			local recorded = match({ honorBefore = 100, honorAfter = 900 })
			recorded.score = { killingBlows = 1, honorableKills = 2, deaths = 3, honorGained = 400 }
			local noCurrency = match({ honorBefore = NIL, honorAfter = NIL, result = "loss" })
			noCurrency.score = { killingBlows = 1, honorableKills = 2, deaths = 3, honorGained = 25 }
			assert.are.equal(825, Stats.Summarize({ recorded, noCurrency }, defaults()).honor)
		end)

		it("skips missing, non-numeric and negative honor", function()
			local nan = 0 / 0
			local matches = {
				match({ honorBefore = NIL, honorAfter = 150 }),
				match({ honorBefore = 100, honorAfter = NIL }),
				match({ honorBefore = "100", honorAfter = 150 }),
				match({ honorBefore = nan, honorAfter = 150 }),
				match({ honorBefore = 500, honorAfter = 100 }),
				match({ honorBefore = 10, honorAfter = 20 }),
			}
			local s = Stats.Summarize(matches, defaults())
			assert.are.equal(10, s.honor)
			assert.are.equal(6, s.games)
		end)

		it("sums the default marks", function()
			local matches = {
				match({ result = "win" }),
				match({ result = "loss" }),
				match({ result = "draw" }),
				match({ result = "left" }),
			}
			assert.are.equal(5, Stats.Summarize(matches, defaults()).marks)
			assert.are.equal(5, Stats.Summarize(matches, nil).marks)
		end)

		it("sums custom marks, falling back to D3 for a missing entry", function()
			local settings = defaults()
			settings.marks = { win = 2, loss = 0.5 }
			local matches = {
				match({ result = "win" }),
				match({ result = "loss" }),
				match({ result = "draw" }),
				match({ result = "left" }),
			}
			assert.are.equal(3.5, Stats.Summarize(matches, settings).marks)
		end)

		it("does not modify the matches or the settings", function()
			local matches = { match(), match({ result = "loss", honorAfter = NIL }) }
			local settings = defaults()
			local before, settingsBefore = helper.copy(matches), helper.copy(settings)
			Stats.Summarize(matches, settings)
			assert.are.same(before, matches)
			assert.are.same(settingsBefore, settings)
		end)
	end)

	describe("ByMap", function()
		it("returns an empty array for no matches", function()
			assert.are.same({}, Stats.ByMap({}, defaults()))
			assert.are.same({}, Stats.ByMap(nil, defaults()))
		end)

		it("sorts by games descending, then by map name", function()
			local matches = {
				match({ map = "Warsong Gulch" }),
				match({ map = "Arathi Basin", result = "loss" }),
				match({ map = "Alterac Valley" }),
				match({ map = "Arathi Basin" }),
				match({ map = "Warsong Gulch", result = "draw" }),
				match({ map = "Eye of the Storm", result = "left" }),
			}
			local rows = Stats.ByMap(matches, defaults())
			local maps = {}
			for i, row in ipairs(rows) do
				maps[i] = row.map
			end
			assert.are.same({ "Arathi Basin", "Warsong Gulch", "Alterac Valley", "Eye of the Storm" }, maps)
		end)

		it("returns a dense array", function()
			local matches = { match({ map = "B" }), match({ map = "A" }), match({ map = "C" }) }
			local rows = Stats.ByMap(matches, defaults())
			assert.are.equal(3, #rows)
			local count = 0
			for _ in pairs(rows) do
				count = count + 1
			end
			assert.are.equal(3, count)
		end)

		it("summarizes each map with the same rules as Summarize", function()
			local settings = defaults()
			settings.winrateCountsDrawsAndLeaves = false
			local matches = {
				match({ map = "Arathi Basin", result = "win", honorBefore = 0, honorAfter = 40 }),
				match({ map = "Arathi Basin", result = "loss", honorBefore = 40, honorAfter = 30 }),
				match({ map = "Arathi Basin", result = "left" }),
				match({ map = "Warsong Gulch", result = "draw" }),
			}
			local rows = Stats.ByMap(matches, settings)
			assert.are.equal("Arathi Basin", rows[1].map)
			assert.are.same(Stats.Summarize({ matches[1], matches[2], matches[3] }, settings), rows[1].summary)
			assert.are.equal(0.5, rows[1].summary.winrate)
			assert.are.equal(40 + 50, rows[1].summary.honor)
			assert.are.equal("Warsong Gulch", rows[2].map)
			assert.is_nil(rows[2].summary.winrate)
		end)

		it("sums the honor of each map by the same rule as MatchHonor", function()
			local scored = match({ map = "Arathi Basin" })
			scored.score = { killingBlows = 1, honorableKills = 2, deaths = 3, honorGained = 40 }
			local noCurrency = match({ map = "Arathi Basin", honorAfter = NIL })
			noCurrency.score = { killingBlows = 1, honorableKills = 2, deaths = 3, honorGained = 300 }
			local rows = Stats.ByMap({ scored, noCurrency }, defaults())
			assert.are.equal(50 + 300, rows[1].summary.honor)
		end)

		it("leaves out matches without a map name or a valid result", function()
			local matches = {
				match({ map = NIL }),
				match({ map = 12 }),
				match({ map = "Arathi Basin", result = "victory" }),
				match({ map = "Warsong Gulch" }),
				"junk",
			}
			local rows = Stats.ByMap(matches, defaults())
			assert.are.equal(1, #rows)
			assert.are.equal("Warsong Gulch", rows[1].map)
			assert.are.equal(1, rows[1].summary.games)
		end)
	end)

	describe("Filter", function()
		it("keeps endedAt in [fromTime, toTime)", function()
			local matches = {
				match({ startedAt = 0, endedAt = 99 }),
				match({ startedAt = 0, endedAt = 100 }),
				match({ startedAt = 0, endedAt = 150 }),
				match({ startedAt = 0, endedAt = 199 }),
				match({ startedAt = 0, endedAt = 200 }),
			}
			local kept = Stats.Filter(matches, 100, 200)
			assert.are.same({ matches[2], matches[3], matches[4] }, kept)
		end)

		it("uses endedAt, not startedAt, for a finished match", function()
			local started = match({ startedAt = 50, endedAt = 150 })
			assert.are.same({ started }, Stats.Filter({ started }, 100, 200))
			assert.are.same({}, Stats.Filter({ started }, 0, 100))
		end)

		it("uses startedAt for a match that has not ended", function()
			local open = match({ startedAt = 120, endedAt = NIL, result = NIL })
			assert.are.same({ open }, Stats.Filter({ open }, 100, 200))
			assert.are.same({}, Stats.Filter({ open }, 0, 120))
		end)

		it("drops a match with neither time", function()
			local timeless = match({ startedAt = NIL, endedAt = NIL })
			assert.are.same({}, Stats.Filter({ timeless, "junk" }, nil, nil))
		end)

		it("leaves a nil bound open", function()
			local matches = { match({ endedAt = 10 }), match({ endedAt = 1e9 }) }
			assert.are.same(matches, Stats.Filter(matches, nil, nil))
			assert.are.same({ matches[2] }, Stats.Filter(matches, 100, nil))
			assert.are.same({ matches[1] }, Stats.Filter(matches, nil, 100))
		end)

		it("returns a new dense array in the original order", function()
			local matches = { match({ endedAt = 300 }), match({ endedAt = 5 }), match({ endedAt = 200 }) }
			local kept = Stats.Filter(matches, 100, 1000)
			assert.are_not.equal(matches, kept)
			assert.are.equal(2, #kept)
			assert.are.equal(matches[1], kept[1])
			assert.are.equal(matches[3], kept[2])
			assert.are.equal(3, #matches)
		end)

		it("returns an empty array for a missing list", function()
			assert.are.same({}, Stats.Filter(nil, 0, 100))
		end)
	end)

	describe("PeriodBounds", function()
		-- Timestamps in UTC; the date table is the matching UTC view, as the logic only
		-- reads its fields. The game passes date("*t", now), the local view.
		local MON_2024_01_01 = 1704067200 -- Monday 2024-01-01 00:00:00
		local DAY = 86400

		local function bounds(now)
			return Stats.PeriodBounds(now, os.date("!*t", now))
		end

		it("starts the week today on a Monday", function()
			local now = MON_2024_01_01 + 15 * 3600 + 30 * 60 + 12
			assert.are.equal(2, os.date("!*t", now).wday)
			assert.are.same({ today = MON_2024_01_01, week = MON_2024_01_01 }, bounds(now))
		end)

		it("starts the week six days back on a Sunday, across a year boundary", function()
			-- Sunday 2023-12-31 23:59:59: the week started on Monday 2023-12-25.
			local now = MON_2024_01_01 - 1
			assert.are.equal(1, os.date("!*t", now).wday)
			assert.are.same({ today = MON_2024_01_01 - DAY, week = MON_2024_01_01 - 7 * DAY }, bounds(now))
		end)

		it("returns now itself at midnight", function()
			local now = MON_2024_01_01 + 2 * DAY -- Wednesday 2024-01-03 00:00:00
			assert.are.same({ today = now, week = MON_2024_01_01 }, bounds(now))
		end)

		it("crosses a month boundary, leap day included", function()
			-- Friday 2024-03-01 10:00: the week started on Monday 2024-02-26.
			local MAR_01 = MON_2024_01_01 + 60 * DAY
			local now = MAR_01 + 10 * 3600
			assert.are.equal(6, os.date("!*t", now).wday)
			assert.are.same({ today = MAR_01, week = MAR_01 - 4 * DAY }, bounds(now))
			assert.are.equal(26, os.date("!*t", MAR_01 - 4 * DAY).day)
		end)

		it("gives bounds that Filter uses for today and this week", function()
			local now = MON_2024_01_01 + 3 * DAY + 12 * 3600 -- Thursday noon
			local b = bounds(now)
			local matches = {
				match({ endedAt = MON_2024_01_01 - 1 }), -- last week
				match({ endedAt = MON_2024_01_01 + DAY }), -- Tuesday
				match({ endedAt = b.today + 60 }), -- today
			}
			assert.are.same({ matches[3] }, Stats.Filter(matches, b.today, now + 1))
			assert.are.same({ matches[2], matches[3] }, Stats.Filter(matches, b.week, now + 1))
		end)

		it("returns nil for an unusable clock or date table", function()
			local t = os.date("!*t", MON_2024_01_01)
			assert.is_nil(Stats.PeriodBounds(nil, t))
			assert.is_nil(Stats.PeriodBounds("now", t))
			assert.is_nil(Stats.PeriodBounds(MON_2024_01_01, nil))
			t.wday = nil
			assert.is_nil(Stats.PeriodBounds(MON_2024_01_01, t))
		end)
	end)
end)
