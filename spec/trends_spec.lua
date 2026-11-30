local helper = require("spec.helper")

describe("Trends", function()
	local Trends

	before_each(function()
		Trends = helper.load({ "Logic/Result.lua", "Logic/Stats.lua", "Logic/Trends.lua" }).Trends
	end)

	local DAY = 86400

	-- A fixed, DST-free clock: timestamps are read as UTC, so every day is 86400 seconds.
	local function dateOf(ts)
		return os.date("!*t", ts)
	end

	-- Days from 1970-01-01 to a civil date (proleptic Gregorian), for synthetic timestamps.
	local function daysFromCivil(y, m, d)
		if m <= 2 then
			y = y - 1
		end
		local era = math.floor(y / 400)
		local yoe = y - era * 400
		local mp = (m + 9) % 12
		local doy = math.floor((153 * mp + 2) / 5) + d - 1
		local doe = yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy
		return era * 146097 + doe - 719468
	end

	-- The UTC timestamp of a date and an hour.
	local function at(y, m, d, h)
		return daysFromCivil(y, m, d) * DAY + (h or 0) * 3600
	end

	local function defaults()
		return { marks = { win = 3, draw = 1, loss = 1, left = 0 }, winrateCountsDrawsAndLeaves = true }
	end

	-- A match ending at endedAt with a result and the scoreboard honor it earned (no currency
	-- reading, so the scoreboard honor is the honor of the match).
	local function match(endedAt, result, honor)
		return {
			map = "Warsong Gulch",
			startedAt = endedAt and endedAt - 600 or nil,
			endedAt = endedAt,
			result = result or "win",
			score = { honorGained = honor },
		}
	end

	describe("Buckets", function()
		it("returns one empty bucket per day when there is no match", function()
			local from = at(2025, 11, 28)
			local buckets = Trends.Buckets({}, defaults(), "day", from, from + 3 * DAY, dateOf)
			assert.are.equal(3, #buckets)
			for i, bucket in ipairs(buckets) do
				assert.are.equal(from + (i - 1) * DAY, bucket.start)
				assert.are.equal(0, bucket.games)
				assert.are.equal(0, bucket.honor)
				assert.are.equal(0, bucket.marks)
				assert.is_nil(bucket.winrate)
			end
			assert.are.same({ "11-28", "11-29", "11-30" }, {
				buckets[1].label,
				buckets[2].label,
				buckets[3].label,
			})
		end)

		it("treats nil matches as no match", function()
			local from = at(2025, 11, 28)
			local buckets = Trends.Buckets(nil, nil, "day", from, from + DAY, dateOf)
			assert.are.equal(1, #buckets)
			assert.are.equal(0, buckets[1].games)
		end)

		it("returns an empty array for an unknown unit or an empty range", function()
			local from = at(2025, 11, 28)
			assert.are.same({}, Trends.Buckets({}, defaults(), "month", from, from + DAY, dateOf))
			assert.are.same({}, Trends.Buckets({}, defaults(), "day", from, from, dateOf))
			assert.are.same({}, Trends.Buckets({}, defaults(), "day", nil, from, dateOf))
			assert.are.same({}, Trends.Buckets({}, defaults(), "day", from, "x", dateOf))
		end)

		it("groups days across a month and a year boundary, empty days included", function()
			local from = at(2025, 12, 30)
			local matches = {
				match(at(2025, 12, 30, 10), "win", 100),
				match(at(2025, 12, 30, 22), "loss", 40),
				match(at(2026, 1, 1, 12), "draw", 60),
			}
			local buckets = Trends.Buckets(matches, defaults(), "day", from, from + 4 * DAY, dateOf)
			assert.are.equal(4, #buckets)
			assert.are.same({ "12-30", "12-31", "01-01", "01-02" }, {
				buckets[1].label,
				buckets[2].label,
				buckets[3].label,
				buckets[4].label,
			})

			assert.are.equal(2, buckets[1].games)
			assert.are.equal(1, buckets[1].wins)
			assert.are.equal(1, buckets[1].losses)
			assert.are.equal(0.5, buckets[1].winrate)
			assert.are.equal(140, buckets[1].honor)
			assert.are.equal(4, buckets[1].marks)

			assert.are.equal(0, buckets[2].games)
			assert.is_nil(buckets[2].winrate)

			assert.are.equal(1, buckets[3].games)
			assert.are.equal(1, buckets[3].draws)
			assert.are.equal(0, buckets[3].winrate)
			assert.are.equal(1, buckets[3].marks)

			assert.are.equal(0, buckets[4].games)
		end)

		it("groups weeks from Monday, across a year boundary", function()
			-- 2025-12-29 is a Monday; from falls on the Wednesday of that week.
			local monday = at(2025, 12, 29)
			local from = at(2025, 12, 31)
			local to = at(2026, 1, 19)
			local matches = {
				match(at(2025, 12, 30, 12), "win", 10), -- before from: ignored
				match(at(2026, 1, 1, 12), "win", 20),
				match(at(2026, 1, 4, 23), "loss", 30), -- Sunday: still the first week
				match(at(2026, 1, 5, 0), "win", 40), -- Monday midnight: the second week
			}
			local buckets = Trends.Buckets(matches, defaults(), "week", from, to, dateOf)
			assert.are.equal(3, #buckets)
			assert.are.equal(monday, buckets[1].start)
			assert.are.equal(monday + 7 * DAY, buckets[2].start)
			assert.are.equal(monday + 14 * DAY, buckets[3].start)
			assert.are.same({ "12-29", "01-05", "01-12" }, { buckets[1].label, buckets[2].label, buckets[3].label })

			assert.are.equal(2, buckets[1].games)
			assert.are.equal(50, buckets[1].honor)
			assert.are.equal(1, buckets[2].games)
			assert.are.equal(40, buckets[2].honor)
			assert.are.equal(0, buckets[3].games)
			assert.is_nil(buckets[3].winrate)
		end)

		it("puts a match exactly on a boundary in the later bucket and ignores one at to", function()
			local from = at(2025, 11, 1)
			local matches = {
				match(from, "win", 1),
				match(from + DAY, "loss", 2),
				match(from + 2 * DAY, "win", 4), -- equal to to: outside [from, to)
				match(from - 1, "win", 8), -- before from
			}
			local buckets = Trends.Buckets(matches, defaults(), "day", from, from + 2 * DAY, dateOf)
			assert.are.equal(2, #buckets)
			assert.are.equal(1, buckets[1].games)
			assert.are.equal(1, buckets[1].honor)
			assert.are.equal(1, buckets[2].games)
			assert.are.equal(2, buckets[2].honor)
		end)

		it("uses startedAt for a match with no end", function()
			local from = at(2025, 11, 1)
			local open = { map = "Arathi Basin", startedAt = from + DAY + 60, result = "left" }
			local buckets = Trends.Buckets({ open }, defaults(), "day", from, from + 2 * DAY, dateOf)
			assert.are.equal(0, buckets[1].games)
			assert.are.equal(1, buckets[2].games)
			assert.are.equal(1, buckets[2].left)
		end)

		it("follows the winrate setting and the marks setting", function()
			local from = at(2025, 11, 1)
			local matches = {
				match(from + 100, "win"),
				match(from + 200, "draw"),
				match(from + 300, "left"),
				match(from + 400, "loss"),
			}
			local all = Trends.Buckets(matches, defaults(), "day", from, from + DAY, dateOf)
			assert.are.equal(0.25, all[1].winrate)
			assert.are.equal(1, all[1].draws)
			assert.are.equal(1, all[1].left)

			local settings = defaults()
			settings.winrateCountsDrawsAndLeaves = false
			settings.marks = { win = 2, draw = 0, loss = 0, left = 0 }
			local winsAndLosses = Trends.Buckets(matches, settings, "day", from, from + DAY, dateOf)
			assert.are.equal(0.5, winsAndLosses[1].winrate)
			assert.are.equal(2, winsAndLosses[1].marks)
		end)

		it("reads the currency delta for honor, as Stats.MatchHonor", function()
			local from = at(2025, 11, 1)
			local old =
				{ map = "Warsong Gulch", endedAt = from + 10, result = "win", honorBefore = 10, honorAfter = 35 }
			local buckets = Trends.Buckets({ old }, defaults(), "day", from, from + DAY, dateOf)
			assert.are.equal(25, buckets[1].honor)
		end)

		it("keeps the newest 5000 units of a longer range", function()
			local to = at(2025, 11, 30)
			local from = to - 6000 * DAY
			local matches = { match(from + 100, "win", 1), match(to - 100, "win", 2) }
			local buckets = Trends.Buckets(matches, defaults(), "day", from, to, dateOf)
			assert.are.equal(5000, #buckets)
			assert.are.equal(to - 5000 * DAY, buckets[1].start)
			assert.are.equal(to - DAY, buckets[5000].start)
			assert.are.equal(0, buckets[1].games)
			assert.are.equal(1, buckets[5000].games)
			assert.are.equal(2, buckets[5000].honor)
		end)

		it("starts at from and labels nothing when dateOf is missing", function()
			local from = at(2025, 11, 1, 5)
			local buckets = Trends.Buckets({ match(from + 10) }, defaults(), "day", from, from + DAY, nil)
			assert.are.equal(1, #buckets)
			assert.are.equal(from, buckets[1].start)
			assert.are.equal("", buckets[1].label)
			assert.are.equal(1, buckets[1].games)
		end)
	end)

	describe("Cumulative", function()
		it("returns the running total of honor and marks aligned with the buckets", function()
			local from = at(2025, 11, 1)
			local matches = {
				match(from + 100, "win", 100),
				match(from + 2 * DAY + 100, "loss", 30),
				match(from + 2 * DAY + 200, "draw", 20),
			}
			local buckets = Trends.Buckets(matches, defaults(), "day", from, from + 4 * DAY, dateOf)
			assert.are.same({ 100, 100, 150, 150 }, Trends.Cumulative(buckets, "honor"))
			assert.are.same({ 3, 3, 5, 5 }, Trends.Cumulative(buckets, "marks"))
		end)

		it("skips a non-number field and handles no buckets", function()
			assert.are.same({}, Trends.Cumulative({}, "honor"))
			assert.are.same({}, Trends.Cumulative(nil, "honor"))
			assert.are.same({ 0, 2 }, Trends.Cumulative({ { winrate = nil }, { winrate = 2 } }, "winrate"))
		end)
	end)

	describe("PeriodRange", function()
		-- Sunday 2025-11-30 at 15:00.
		local now = at(2025, 11, 30, 15)
		local today = at(2025, 11, 30)

		it("covers 7 and 30 days ending today, by day", function()
			local from, to, unit = Trends.PeriodRange("7days", now, dateOf(now))
			assert.are.equal(today - 6 * DAY, from)
			assert.are.equal(today + DAY, to)
			assert.are.equal("day", unit)
			assert.are.equal(7, #Trends.Buckets({}, defaults(), unit, from, to, dateOf))

			from, to, unit = Trends.PeriodRange("30days", now, dateOf(now))
			assert.are.equal(today - 29 * DAY, from)
			assert.are.equal(today + DAY, to)
			assert.are.equal("day", unit)
			assert.are.equal(30, #Trends.Buckets({}, defaults(), unit, from, to, dateOf))
		end)

		it("covers only today for all with no match", function()
			local from, to, unit = Trends.PeriodRange("all", now, dateOf(now), {})
			assert.are.equal(today, from)
			assert.are.equal(today + DAY, to)
			assert.are.equal("day", unit)
		end)

		it("starts all on the day of the first match, by day up to 60 days", function()
			local first = today - 59 * DAY + 3600
			local matches = { match(now - 100), match(first), match(today - 10 * DAY) }
			local from, to, unit = Trends.PeriodRange("all", now, dateOf(now), matches)
			assert.are.equal(today - 59 * DAY, from)
			assert.are.equal(today + DAY, to)
			assert.are.equal("day", unit)
			assert.are.equal(60, #Trends.Buckets(matches, defaults(), unit, from, to, dateOf))
		end)

		it("switches all to weeks beyond 60 days, from Monday to the end of this week", function()
			-- 61 days: from 2025-10-01 (a Wednesday) to 2025-11-30.
			local matches = { match(at(2025, 10, 1, 20)) }
			local from, to, unit = Trends.PeriodRange("all", now, dateOf(now), matches)
			assert.are.equal("week", unit)
			assert.are.equal(at(2025, 9, 29), from)
			assert.are.equal(at(2025, 12, 1), to)
			local buckets = Trends.Buckets(matches, defaults(), unit, from, to, dateOf)
			assert.are.equal(9, #buckets)
			assert.are.equal(1, buckets[1].games)
			assert.are.equal("09-29", buckets[1].label)
			assert.are.equal("11-24", buckets[9].label)
		end)

		it("returns nil for an unknown period or an unreadable clock", function()
			assert.is_nil(Trends.PeriodRange("season", now, dateOf(now)))
			assert.is_nil(Trends.PeriodRange("7days", nil, dateOf(now)))
			assert.is_nil(Trends.PeriodRange("7days", now, nil))
		end)
	end)
end)
