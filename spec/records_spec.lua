local helper = require("spec.helper")

describe("Records", function()
	local Records

	before_each(function()
		Records = helper.load({ "Logic/Result.lua", "Logic/Stats.lua", "Logic/Records.lua" }).Records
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

	local KEYS = { "longest", "shortest", "mostHonor", "mostHonorableKills", "mostKillingBlows" }

	describe("Compute", function()
		it("has no record without matches", function()
			for _, input in ipairs({ {}, nil, "junk", 42 }) do
				local records = Records.Compute(input)
				for _, key in ipairs(KEYS) do
					assert.is_nil(records[key])
				end
			end
		end)

		it("skips entries that are not recorded games", function()
			local records = Records.Compute({ "junk", match({ result = "pending" }), match({ result = NIL }), 7 })
			for _, key in ipairs(KEYS) do
				assert.is_nil(records[key])
			end
		end)

		it("gives every record to a single match", function()
			local only = match()
			local records = Records.Compute({ only })
			assert.are.same({ match = only, value = 1000 }, records.longest)
			assert.are.same({ match = only, value = 1000 }, records.shortest)
			assert.are.same({ match = only, value = 50 }, records.mostHonor)
			assert.are.same({ match = only, value = 10 }, records.mostHonorableKills)
			assert.are.same({ match = only, value = 3 }, records.mostKillingBlows)
			assert.are.equal(only, records.longest.match)
		end)

		it("picks the longest and the shortest duration", function()
			local a = match({ duration = 900, startedAt = 1 })
			local b = match({ duration = 1500, startedAt = 2 })
			local c = match({ duration = 600, startedAt = 3 })
			local records = Records.Compute({ a, b, c })
			assert.are.equal(b, records.longest.match)
			assert.are.equal(1500, records.longest.value)
			assert.are.equal(c, records.shortest.match)
			assert.are.equal(600, records.shortest.value)
		end)

		it("skips matches without a duration, never counting them as 0", function()
			local timed = match({ duration = 900 })
			local records = Records.Compute({
				match({ duration = NIL }),
				match({ duration = "300" }),
				match({ duration = 0 / 0 }),
				match({ duration = 0 }),
				match({ duration = -5 }),
				match({ duration = math.huge }),
				timed,
			})
			assert.are.equal(timed, records.shortest.match)
			assert.are.equal(timed, records.longest.match)
			assert.is_nil(Records.Compute({ match({ duration = NIL }) }).shortest)
			assert.is_nil(Records.Compute({ match({ duration = NIL }) }).longest)
		end)

		it("excludes early leaves from the shortest match only", function()
			local left = match({ result = "left", duration = 60 })
			local loss = match({ result = "loss", duration = 1200 })
			local records = Records.Compute({ left, loss })
			assert.are.equal(loss, records.shortest.match)
			assert.are.equal(1200, records.longest.value)
			assert.is_nil(Records.Compute({ left }).shortest)
			assert.are.equal(left, Records.Compute({ left }).longest.match)
		end)

		it("reads the honor from the currency difference first", function()
			local scored = match({ score = { honorableKills = 1, killingBlows = 1, honorGained = 400 } })
			local currency = match({ honorBefore = 0, honorAfter = 300, score = NIL })
			local records = Records.Compute({ scored, currency })
			assert.are.equal(currency, records.mostHonor.match)
			assert.are.equal(300, records.mostHonor.value)
			local credited = match({
				honorBefore = 0,
				honorAfter = 480,
				score = { honorableKills = 1, killingBlows = 1, honorGained = 400 },
			})
			records = Records.Compute({ credited, currency })
			assert.are.equal(credited, records.mostHonor.match)
			assert.are.equal(480, records.mostHonor.value)
		end)

		it("falls back to the scoreboard honor without a currency difference", function()
			local noCurrency = match({
				honorBefore = NIL,
				honorAfter = NIL,
				score = { honorableKills = 1, killingBlows = 1, honorGained = 400 },
			})
			local records = Records.Compute({ match(), noCurrency })
			assert.are.equal(noCurrency, records.mostHonor.match)
			assert.are.equal(400, records.mostHonor.value)
		end)

		it("falls back to the currency difference for the honor", function()
			local old = match({ honorBefore = 1000, honorAfter = 1300, score = NIL })
			local records = Records.Compute({ match(), old })
			assert.are.equal(old, records.mostHonor.match)
			assert.are.equal(300, records.mostHonor.value)
		end)

		it("skips matches without a known honor, never counting them as 0", function()
			local records = Records.Compute({
				match({ honorBefore = NIL }),
				match({ honorBefore = 500, honorAfter = 100 }),
			})
			assert.is_nil(records.mostHonor)
			local zero = match({ honorBefore = 100, honorAfter = 100 })
			records = Records.Compute({ match({ honorAfter = NIL }), zero })
			assert.are.equal(zero, records.mostHonor.match)
			assert.are.equal(0, records.mostHonor.value)
		end)

		it("reads the kills from the scoreboard and skips missing ones", function()
			local big = match({ score = { honorableKills = 40, killingBlows = 12 } })
			local records = Records.Compute({
				match({ score = NIL }),
				match({ score = "junk" }),
				match({ score = { honorableKills = "50", killingBlows = 0 / 0 } }),
				big,
			})
			assert.are.equal(big, records.mostHonorableKills.match)
			assert.are.equal(40, records.mostHonorableKills.value)
			assert.are.equal(big, records.mostKillingBlows.match)
			assert.are.equal(12, records.mostKillingBlows.value)

			records = Records.Compute({ match({ score = NIL }), match({ score = {} }) })
			assert.is_nil(records.mostHonorableKills)
			assert.is_nil(records.mostKillingBlows)
		end)

		it("keeps the earliest match on a tie", function()
			local later = match({ startedAt = 5000, map = "Arathi Basin" })
			local earlier = match({ startedAt = 3000, map = "Alterac Valley" })
			local records = Records.Compute({ later, earlier })
			for _, key in ipairs(KEYS) do
				assert.are.equal(earlier, records[key].match)
			end
			records = Records.Compute({ earlier, later })
			for _, key in ipairs(KEYS) do
				assert.are.equal(earlier, records[key].match)
			end
		end)

		it("dates a match by endedAt without a start, and keeps list order otherwise", function()
			local ended = match({ startedAt = NIL, endedAt = 500 })
			local first = match({ startedAt = NIL, endedAt = NIL })
			local second = match({ startedAt = NIL, endedAt = NIL })
			assert.are.equal(ended, Records.Compute({ first, ended }).longest.match)
			assert.are.equal(ended, Records.Compute({ ended, first }).longest.match)
			assert.are.equal(first, Records.Compute({ first, second }).longest.match)
			local same1, same2 = match({ startedAt = 10 }), match({ startedAt = 10 })
			assert.are.equal(same1, Records.Compute({ same1, same2 }).longest.match)
		end)

		it("does not modify the matches", function()
			local m = match()
			local before = match()
			Records.Compute({ m })
			assert.are.same(before, m)
		end)
	end)

	describe("Lines", function()
		local function formatDate(at)
			return "day " .. at
		end

		it("is empty without records", function()
			assert.are.same({}, Records.Lines({}, formatDate))
			assert.are.same({}, Records.Lines(nil, formatDate))
			assert.are.same({}, Records.Lines(Records.Compute({}), formatDate))
		end)

		it("lists every record in a fixed order with the exact value, map and date", function()
			local long = match({ duration = 3723, startedAt = 100, map = "Alterac Valley" })
			local short = match({ duration = 45, startedAt = 200, map = "Warsong Gulch" })
			local hk = match({
				duration = 1514,
				startedAt = 300,
				map = "Arathi Basin",
				honorBefore = 100,
				honorAfter = 912.5,
				score = { honorableKills = 57, killingBlows = 9, honorGained = 700 },
			})
			local lines = Records.Lines(Records.Compute({ long, short, hk }), formatDate)
			assert.are.same({
				"Longest match: 1h 02m 03s - Alterac Valley, day 100",
				"Shortest match: 45s - Warsong Gulch, day 200",
				"Most honor: 812.5 - Arathi Basin, day 300",
				"Most honorable kills: 57 - Arathi Basin, day 300",
				"Most killing blows: 9 - Arathi Basin, day 300",
			}, lines)
		end)

		it("formats minutes and seconds", function()
			local lines = Records.Lines({ longest = { match = match({ startedAt = 1 }), value = 1514 } }, formatDate)
			assert.are.same({ "Longest match: 25m 14s - Warsong Gulch, day 1" }, lines)
		end)

		it("skips missing records", function()
			local left = match({ result = "left", score = NIL, honorBefore = NIL })
			local lines = Records.Lines(Records.Compute({ left }), formatDate)
			assert.are.same({ "Longest match: 16m 40s - Warsong Gulch, day 1000" }, lines)
		end)

		it("passes the start time, or the end time, to the formatter", function()
			local seen = {}
			local function spy(at)
				seen[#seen + 1] = at
				return "x"
			end
			Records.Lines({ longest = { match = match({ startedAt = 11, endedAt = 22 }), value = 5 } }, spy)
			Records.Lines({ longest = { match = match({ startedAt = NIL, endedAt = 22 }), value = 5 } }, spy)
			assert.are.same({ 11, 22 }, seen)
		end)

		it("leaves the date out when it cannot be formatted", function()
			local record = { longest = { match = match(), value = 5 } }
			assert.are.same({ "Longest match: 5s - Warsong Gulch" }, Records.Lines(record))
			assert.are.same(
				{ "Longest match: 5s - Warsong Gulch" },
				Records.Lines(record, function()
					return nil
				end)
			)
			local undated = { longest = { match = match({ startedAt = NIL, endedAt = NIL }), value = 5 } }
			assert.are.same({ "Longest match: 5s - Warsong Gulch" }, Records.Lines(undated, formatDate))
		end)

		it("names a match without a map", function()
			local record = { mostKillingBlows = { match = match({ map = NIL }), value = 4 } }
			assert.are.same({ "Most killing blows: 4 - Unknown map, day 1000" }, Records.Lines(record, formatDate))
		end)

		it("skips malformed records", function()
			local lines = Records.Lines({
				longest = "junk",
				shortest = { value = 5 },
				mostHonor = { match = match(), value = "5" },
			}, formatDate)
			assert.are.same({}, lines)
		end)
	end)
end)
