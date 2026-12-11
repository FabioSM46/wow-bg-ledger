local helper = require("spec.helper")

describe("Rank", function()
	local Rank

	before_each(function()
		Rank = helper.load("Logic/Rank.lua").Rank
	end)

	-- GetMajorFactionProgressionInfo(2800) as WoW Forever answered it in game.
	local function progress(overrides)
		local info = {
			renownLevel = 6,
			renownReputationEarned = 1410,
			renownLevelThreshold = 1650,
			maxLevel = 14,
			currentWeekProgressiveMaxLevel = 11,
			previousWeekProgressiveMaxLevel = 9,
			weekNumber = 6,
		}
		for key, value in pairs(overrides or {}) do
			info[key] = value
		end
		return info
	end

	it("reads the rank of faction 2800", function()
		assert.are.equal(2800, Rank.FACTION_ID)
	end)

	describe("Reading", function()
		it("derives the season total as the tab shows it (6750 + 1410 = 8160)", function()
			assert.are.same({
				level = 6,
				earned = 1410,
				threshold = 1650,
				total = 8160,
				weekMaxLevel = 11,
				maxLevel = 14,
				weekCapTotal = 16600,
			}, Rank.Reading(progress(), 6750, 16600))
		end)

		it("keeps a reading without totals, with total and cap nil, never 0", function()
			local reading = Rank.Reading(progress(), nil, "16600")
			assert.are.equal(6, reading.level)
			assert.are.equal(1410, reading.earned)
			assert.is_nil(reading.total)
			assert.is_nil(reading.weekCapTotal)
		end)

		it("is nil without a level or the points earned in it", function()
			assert.is_nil(Rank.Reading(nil, 6750, 16600))
			assert.is_nil(Rank.Reading("info", 6750, 16600))
			assert.is_nil(Rank.Reading(progress({ renownLevel = "6" }), 6750, 16600))
			assert.is_nil(Rank.Reading(progress({ renownReputationEarned = 0 / 0 }), 6750, 16600))
			assert.is_nil(Rank.Reading(progress({ renownLevel = -1 }), 6750, 16600))
		end)

		it("drops optional fields of the wrong type", function()
			local reading = Rank.Reading(
				progress({ renownLevelThreshold = "1650", maxLevel = math.huge, currentWeekProgressiveMaxLevel = {} }),
				-5,
				16600
			)
			assert.is_nil(reading.threshold)
			assert.is_nil(reading.maxLevel)
			assert.is_nil(reading.weekMaxLevel)
			assert.is_nil(reading.total)
			assert.are.equal(16600, reading.weekCapTotal)
		end)
	end)

	describe("Before and After", function()
		local reading = {
			level = 6,
			earned = 1410,
			threshold = 1650,
			total = 8160,
			weekMaxLevel = 11,
			maxLevel = 14,
			weekCapTotal = 16600,
		}

		it("keep the raw facts of each moment", function()
			assert.are.same({ level = 6, earned = 1410, total = 8160 }, Rank.Before(reading))
			assert.are.same(
				{ level = 6, earned = 1410, total = 8160, weekMaxLevel = 11, weekCapTotal = 16600 },
				Rank.After(reading)
			)
		end)

		it("are nil for anything but a usable reading", function()
			for _, bad in ipairs({ nil, 5, {}, { level = 6 }, { earned = 3 }, { level = "6", earned = 3 } }) do
				assert.is_nil(Rank.Before(bad))
				assert.is_nil(Rank.After(bad))
			end
		end)

		it("return new tables", function()
			assert.are_not.equal(Rank.Before(reading), Rank.Before(reading))
		end)
	end)

	describe("Same", function()
		it("compares the stored fields", function()
			local a = { level = 6, earned = 1, total = 6751, weekMaxLevel = 11, weekCapTotal = 16600 }
			assert.is_true(Rank.Same(a, helper.copy(a)))
			local b = helper.copy(a)
			b.total = 6752
			assert.is_false(Rank.Same(a, b))
			assert.is_false(Rank.Same(nil, a))
			assert.is_true(Rank.Same(nil, nil))
		end)
	end)

	describe("MatchPoints", function()
		local function match(before, after)
			return {
				rankBefore = before and { level = 6, earned = 0, total = before } or nil,
				rankAfter = after and { level = 6, earned = 0, total = after } or nil,
			}
		end

		it("is the difference of the season totals", function()
			assert.are.equal(250, Rank.MatchPoints(match(8160, 8410)))
			assert.are.equal(0, Rank.MatchPoints(match(8160, 8160)))
		end)

		it("counts a level up through the totals, not the points earned in the level", function()
			local m = {
				rankBefore = { level = 6, earned = 1600, total = 8350 },
				rankAfter = { level = 7, earned = 100, total = 8500 },
			}
			assert.are.equal(150, Rank.MatchPoints(m))
		end)

		it("is nil when a total is missing or the total went down", function()
			assert.is_nil(Rank.MatchPoints(match(nil, 8410)))
			assert.is_nil(Rank.MatchPoints(match(8160, nil)))
			assert.is_nil(Rank.MatchPoints(match(8160, 100)))
			assert.is_nil(
				Rank.MatchPoints({ rankBefore = { level = 6, earned = 0 }, rankAfter = { level = 6, earned = 9 } })
			)
			assert.is_nil(Rank.MatchPoints(nil))
			assert.is_nil(Rank.MatchPoints({}))
		end)
	end)

	describe("EndedAtCap", function()
		it("is true when the total after the end reached the week's cap", function()
			assert.is_true(Rank.EndedAtCap({ rankAfter = { total = 16600, weekCapTotal = 16600 } }))
			assert.is_true(Rank.EndedAtCap({ rankAfter = { total = 16700, weekCapTotal = 16600 } }))
		end)

		it("is false below the cap or when either value is unknown", function()
			assert.is_false(Rank.EndedAtCap({ rankAfter = { total = 8160, weekCapTotal = 16600 } }))
			assert.is_false(Rank.EndedAtCap({ rankAfter = { total = 16600 } }))
			assert.is_false(Rank.EndedAtCap({ rankAfter = { weekCapTotal = 16600 } }))
			assert.is_false(Rank.EndedAtCap({}))
			assert.is_false(Rank.EndedAtCap(nil))
		end)
	end)

	-- A match with rank points: before and after totals, map, length and end time.
	local function played(map, before, after, seconds, endedAt, extra)
		local m = {
			map = map,
			duration = seconds,
			endedAt = endedAt or 1000,
			rankBefore = { level = 6, earned = 0, total = before },
			rankAfter = { level = 6, earned = 0, total = after, weekCapTotal = 16600 },
		}
		for key, value in pairs(extra or {}) do
			m[key] = value
		end
		return m
	end

	describe("ByMap", function()
		it("gives each map's points, per match and per hour, fastest first", function()
			local rows = Rank.ByMap({
				played("Warsong Gulch", 8000, 8100, 900),
				played("Arathi Basin", 8100, 8400, 1200),
				played("Warsong Gulch", 8400, 8460, 900),
				played("Arathi Basin", 8460, 8760, 1200),
			})
			assert.are.equal(2, #rows)
			assert.are.equal("Arathi Basin", rows[1].map)
			assert.are.equal(2, rows[1].matches)
			assert.are.equal(600, rows[1].points)
			assert.are.equal(300, rows[1].perMatch)
			assert.are.equal(900, rows[1].perHour)
			assert.are.equal(2400, rows[1].seconds)
			assert.are.equal("Warsong Gulch", rows[2].map)
			assert.are.equal(80, rows[2].perMatch)
			assert.are.equal(320, rows[2].perHour)
		end)

		it("leaves capped matches out of the rates and counts them", function()
			local capped = played("Alterac Valley", 16500, 16600, 1800)
			local rows = Rank.ByMap({ played("Alterac Valley", 8000, 8200, 1800), capped })
			assert.are.equal(2, rows[1].matches)
			assert.are.equal(1, rows[1].capped)
			assert.are.equal(1, rows[1].counted)
			assert.are.equal(200, rows[1].points)
			assert.are.equal(400, rows[1].perHour)
		end)

		it("puts a map without timed matches after the timed ones", function()
			local rows = Rank.ByMap({
				played("Warsong Gulch", 0, 500, nil, 1000, { endedAt = 1000, startedAt = nil }),
				played("Arathi Basin", 0, 10, 3600),
			})
			assert.are.equal("Arathi Basin", rows[1].map)
			assert.are.equal("Warsong Gulch", rows[2].map)
			assert.is_nil(rows[2].perHour)
			assert.are.equal(500, rows[2].perMatch)
		end)

		it("is empty without any match carrying rank points", function()
			assert.are.same({}, Rank.ByMap({ { map = "Arathi Basin", result = "win" } }))
			assert.are.same({}, Rank.ByMap(nil))
			assert.are.same({}, Rank.ByMap({ "x", played(nil, 0, 10, 60) }))
		end)
	end)

	describe("Progress", function()
		it("lists the totals after each match in time order, with level ups", function()
			local points = Rank.Progress({
				played("Arathi Basin", 8350, 8450, 900, 3000, {
					rankBefore = { level = 6, earned = 1600, total = 8350 },
					rankAfter = { level = 7, earned = 50, total = 8450, weekCapTotal = 16600 },
				}),
				played("Warsong Gulch", 8160, 8350, 900, 2000),
				{ map = "Old", endedAt = 500 },
				played("No time", 1, 2, 9, nil, { endedAt = "x" }),
			})
			assert.are.equal(2, #points)
			assert.are.same({
				at = 2000,
				map = "Warsong Gulch",
				total = 8350,
				level = 6,
				cap = 16600,
				points = 190,
				levelUp = false,
			}, points[1])
			assert.are.equal(8450, points[2].total)
			assert.is_true(points[2].levelUp)
			assert.are.equal(100, points[2].points)
		end)
	end)

	describe("Goal", function()
		-- A totalOf that answers total for any level, and records the levels it was asked.
		local asked
		local function totals(total)
			asked = {}
			return function(level)
				asked[#asked + 1] = level
				return total
			end
		end

		it("reads the total of the level it resolved, not the one asked for", function()
			local goal = Rank.Goal({ level = 6, earned = 1410, total = 8160, maxLevel = 14 }, 6, function(level)
				return ({ [6] = 6750, [7] = 8400 })[level]
			end)
			assert.are.equal(7, goal.targetLevel)
			assert.are.equal(8400, goal.targetTotal)
			assert.are.equal(240, goal.remaining)
			assert.is_false(goal.reached)
			Rank.Goal({ level = 6, earned = 0, maxLevel = 9 }, 12, totals(1))
			assert.are.same({ 9 }, asked)
		end)

		it("leaves the target total nil when totalOf raises or gives no number", function()
			local base = { level = 6, earned = 0, total = 6750 }
			assert.is_nil(Rank.Goal(base, nil, function()
				error("boom")
			end).targetTotal)
			assert.is_nil(Rank.Goal(base, nil, function()
				return "8400"
			end).remaining)
			assert.is_nil(Rank.Goal(base, nil, 8400).targetTotal)
		end)

		local reading = {
			level = 6,
			earned = 1410,
			threshold = 1650,
			total = 8160,
			weekMaxLevel = 11,
			maxLevel = 14,
			weekCapTotal = 16600,
		}

		it("aims at the next rank by default", function()
			local goal = Rank.Goal(reading, nil, totals(8400))
			assert.are.equal(7, goal.targetLevel)
			assert.are.equal(240, goal.remaining)
			assert.is_false(goal.reached)
			assert.are.equal(8440, goal.toCap)
			assert.is_false(goal.atCap)
			assert.is_false(goal.beyondCap)
			assert.is_false(goal.max)
		end)

		it("says when the target is above the week's cap", function()
			local goal = Rank.Goal(reading, 13, totals(22000))
			assert.are.equal(13, goal.targetLevel)
			assert.is_true(goal.beyondCap)
			assert.are.equal(11, goal.capLevel)
			assert.are.equal(13840, goal.remaining)
		end)

		it("reads a target at or below the current rank as the next one, and caps it to the last", function()
			assert.are.equal(7, Rank.Goal(reading, 6).targetLevel)
			assert.are.equal(7, Rank.Goal(reading, 2).targetLevel)
			assert.are.equal(14, Rank.Goal(reading, 20).targetLevel)
		end)

		it("is reached at the target and at the cap at the week's total", function()
			local top =
				{ level = 11, earned = 0, total = 16600, weekMaxLevel = 11, maxLevel = 14, weekCapTotal = 16600 }
			local goal = Rank.Goal(top, 11, totals(16600))
			assert.are.equal(12, goal.targetLevel)
			assert.is_true(goal.atCap)
			assert.are.equal(0, goal.toCap)
			assert.is_true(Rank.Goal(reading, 7, totals(8000)).reached)
			local last = { level = 14, earned = 0, total = 24750, maxLevel = 14 }
			assert.is_true(Rank.Goal(last).max)
		end)

		it("leaves the remaining nil without totals, and is nil without a reading", function()
			local goal = Rank.Goal({ level = 6, earned = 1410 }, nil, nil)
			assert.is_nil(goal.remaining)
			assert.is_nil(goal.toCap)
			assert.is_false(goal.beyondCap)
			assert.is_nil(Rank.Goal(nil))
			assert.is_nil(Rank.Goal({ level = "6" }))
		end)
	end)
end)
