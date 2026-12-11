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
end)
