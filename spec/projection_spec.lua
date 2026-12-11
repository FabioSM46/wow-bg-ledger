local helper = require("spec.helper")

describe("Projection", function()
	local Projection

	before_each(function()
		Projection = helper.load({
			"Logic/Result.lua",
			"Logic/Stats.lua",
			"Logic/Form.lua",
			"Logic/Rank.lua",
			"Logic/Projection.lua",
		}).Projection
	end)

	local DAY = 86400
	local NOW = 100 * DAY

	-- Synthetic faction IDs: the specs need keys, not the game's real ones.
	local FACTION = 9001
	local OTHER = 9002

	-- Stands for nil in the overrides of match(): pairs never sees a nil value.
	local NIL = {}

	-- A match that ended at endedAt, lasted 600 s and earned honor (the currency difference,
	-- with the same scoreboard value), with overrides. A nil honor leaves both unknown.
	local function match(endedAt, honor, fields)
		local m = {
			map = "Warsong Gulch",
			startedAt = endedAt - 600,
			endedAt = endedAt,
			duration = 600,
			faction = "Horde",
			result = "win",
			honorBefore = 0,
			honorAfter = honor,
			score = { honorGained = honor },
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

	-- count matches, one an hour back from NOW, each earning honor (a number or a function
	-- of the index, 1 = oldest).
	local function series(count, honor)
		local list = {}
		for i = 1, count do
			local h = type(honor) == "function" and honor(i) or honor
			list[i] = match(NOW - (count - i + 1) * 3600, h)
		end
		return list
	end

	describe("HonorPace", function()
		it("gives no pace with fewer than three matches, but keeps the basis", function()
			local pace = Projection.HonorPace(series(2, 100))
			assert.is_nil(pace.perMatch)
			assert.is_nil(pace.perHour)
			assert.are.same(
				{ kind = "lastN", n = 20, matches = 2, seconds = 1200, turnins = 0, turninValue = 0 },
				pace.basis
			)
		end)

		it("gives no pace for no matches or a non-table argument", function()
			assert.is_nil(Projection.HonorPace({}).perMatch)
			assert.is_nil(Projection.HonorPace(nil).perMatch)
			assert.are.equal(0, Projection.HonorPace("x").basis.matches)
		end)

		it("averages honor per match and per hour over the last n matches", function()
			local pace = Projection.HonorPace(series(3, 100))
			assert.are.equal(100, pace.perMatch)
			-- 300 honor over 1800 s of play is 600 an hour.
			assert.are.equal(600, pace.perHour)
			assert.are.same(
				{ kind = "lastN", n = 20, matches = 3, seconds = 1800, turnins = 0, turninValue = 0 },
				pace.basis
			)
		end)

		it("reads only the last n matches, newest by time, whatever the input order", function()
			-- 25 matches: the oldest 5 earn 1000, the newest 20 earn 100.
			local list = series(25, function(i)
				return i <= 5 and 1000 or 100
			end)
			local reversed = {}
			for i = #list, 1, -1 do
				reversed[#reversed + 1] = list[i]
			end
			local pace = Projection.HonorPace(reversed)
			assert.are.equal(100, pace.perMatch)
			assert.are.equal(20, pace.basis.matches)

			local five = Projection.HonorPace(list, { n = 5 })
			assert.are.equal(100, five.perMatch)
			assert.are.same(
				{ kind = "lastN", n = 5, matches = 5, seconds = 3000, turnins = 0, turninValue = 0 },
				five.basis
			)
		end)

		it("skips matches without known honor or without one of the four results", function()
			local list = series(3, 90)
			list[#list + 1] = match(NOW - 10, nil, { honorAfter = NIL })
			list[#list + 1] = match(NOW - 5, 5000, { result = "unknown" })
			local pace = Projection.HonorPace(list)
			assert.are.equal(90, pace.perMatch)
			assert.are.equal(3, pace.basis.matches)
		end)

		it("falls back to the scoreboard honor when the currency difference is missing", function()
			local list = series(2, 60)
			list[3] = match(NOW - 1, nil, { score = { honorGained = 60 } })
			assert.are.equal(60, Projection.HonorPace(list).perMatch)
		end)

		it("prefers the currency difference over the scoreboard honor", function()
			local list = series(3, 100)
			for _, m in ipairs(list) do
				m.score = { honorGained = 20 }
			end
			assert.are.equal(100, Projection.HonorPace(list).perMatch)
		end)

		it("computes the hourly pace only over matches with a known duration", function()
			local list = series(3, 100)
			list[4] = match(NOW - 1, 400, { duration = NIL, startedAt = NIL })
			local pace = Projection.HonorPace(list)
			assert.are.equal(175, pace.perMatch)
			assert.are.equal(600, pace.perHour)
			assert.are.equal(1800, pace.basis.seconds)
		end)

		it("uses endedAt - startedAt when the duration is missing", function()
			local list = series(3, 100)
			for _, m in ipairs(list) do
				m.duration = nil
				m.startedAt = m.endedAt - 1200
			end
			assert.are.equal(300, Projection.HonorPace(list).perHour)
		end)

		it("gives no hourly pace with fewer than three timed matches", function()
			local list = series(3, 100)
			list[1].duration, list[1].startedAt = nil, nil
			local pace = Projection.HonorPace(list)
			assert.are.equal(100, pace.perMatch)
			assert.is_nil(pace.perHour)
		end)

		it("reads the last d days before now when asked", function()
			-- Three recent matches at 200, three from ten days ago at 50.
			local list = series(3, 200)
			for i = 1, 3 do
				list[#list + 1] = match(NOW - 10 * DAY - i, 50)
			end
			local recent = Projection.HonorPace(list, { kind = "days", now = NOW })
			assert.are.equal(200, recent.perMatch)
			assert.are.same(
				{ kind = "days", days = 7, matches = 3, seconds = 1800, turnins = 0, turninValue = 0 },
				recent.basis
			)

			local longer = Projection.HonorPace(list, { kind = "days", days = 30, now = NOW })
			assert.are.equal(125, longer.perMatch)
			assert.are.equal(30, longer.basis.days)

			-- The last 20 matches reach back past the window.
			assert.are.equal(125, Projection.HonorPace(list).perMatch)
		end)

		it("gives no days pace without now", function()
			local pace = Projection.HonorPace(series(5, 100), { kind = "days" })
			assert.is_nil(pace.perMatch)
			assert.are.equal(0, pace.basis.matches)
		end)

		it("falls back to the defaults for unusable options", function()
			local pace = Projection.HonorPace(series(3, 100), { kind = "weeks", n = -1 })
			assert.are.equal("lastN", pace.basis.kind)
			assert.are.equal(20, pace.basis.n)
		end)

		it("does not modify the matches", function()
			local list = series(4, 100)
			local before = helper.copy(list)
			Projection.HonorPace(list, { kind = "days", now = NOW })
			assert.are.same(before, list)
		end)
	end)

	describe("ReputationPace", function()
		local function withReputation(list, values)
			for i, value in ipairs(values) do
				if value ~= false then
					list[i].reputation = { [FACTION] = value }
				end
			end
			return list
		end

		it("averages the faction's reputation over the matches that carry it", function()
			local list = withReputation(series(5, 100), { 30, false, 60, false, 90 })
			list[2].reputation = { [OTHER] = 500 }
			local pace = Projection.ReputationPace(list, FACTION)
			assert.are.equal(60, pace.perMatch)
			assert.are.same(
				{ kind = "lastN", n = 20, matches = 3, seconds = 0, turnins = 0, turninValue = 0 },
				pace.basis
			)
		end)

		it("gives no pace with fewer than three matches for that faction", function()
			local list = withReputation(series(5, 100), { 30, false, 60, false, false })
			local pace = Projection.ReputationPace(list, FACTION)
			assert.is_nil(pace.perMatch)
			assert.are.equal(2, pace.basis.matches)
			assert.is_nil(Projection.ReputationPace(list, nil).perMatch)
		end)

		it("takes the last n matches that carry the faction", function()
			local list = withReputation(series(6, 100), { 1000, 10, false, 20, false, 30 })
			local pace = Projection.ReputationPace(list, FACTION, { n = 3 })
			assert.are.equal(20, pace.perMatch)
			assert.are.equal(3, pace.basis.matches)
		end)

		it("reads the last d days before now when asked", function()
			local list = withReputation(series(3, 100), { 10, 20, 30 })
			for i = 1, 3 do
				list[#list + 1] = match(NOW - 9 * DAY - i, 100, { reputation = { [FACTION] = 400 } })
			end
			local pace = Projection.ReputationPace(list, FACTION, { kind = "days", days = 7, now = NOW })
			assert.are.equal(20, pace.perMatch)
			assert.are.same(
				{ kind = "days", days = 7, matches = 3, seconds = 0, turnins = 0, turninValue = 0 },
				pace.basis
			)
		end)

		it("keeps a zero or negative pace", function()
			assert.are.equal(0, Projection.ReputationPace(withReputation(series(3, 0), { 0, 0, 0 }), FACTION).perMatch)
			assert.are.equal(
				-20,
				Projection.ReputationPace(withReputation(series(3, 0), { -10, -20, -30 }), FACTION).perMatch
			)
		end)
	end)

	describe("mark turn-ins", function()
		-- A turn-in record of Logic/TurnIns.lua at time at, with honor and reputation.
		local function turnin(at, honor, reputation)
			return { at = at, questId = 9100, marks = { [9200] = 3 }, honor = honor, reputation = reputation }
		end

		-- series(3, 100) ends at NOW - 3h, NOW - 2h and NOW - 1h; the oldest started 600 s
		-- before it ended. The window runs from FROM to NOW (with now) or LAST (without).
		local FROM = NOW - 3 * 3600 - 600
		local LAST = NOW - 3600

		it("adds the turn-in honor before dividing by the matches and the match time", function()
			local pace = Projection.HonorPace(series(3, 100), { turnins = { turnin(NOW - 2 * 3600, 300) } })
			-- 300 match honor + 300 turn-in honor over 3 matches and 1800 s.
			assert.are.equal(200, pace.perMatch)
			assert.are.equal(1200, pace.perHour)
			assert.are.same(
				{ kind = "lastN", n = 20, matches = 3, seconds = 1800, turnins = 1, turninValue = 300 },
				pace.basis
			)
		end)

		it("counts both edges of the window, up to the last match without now", function()
			local list = { turnin(FROM - 1, 1000), turnin(FROM, 30), turnin(LAST, 60), turnin(LAST + 1, 1000) }
			local pace = Projection.HonorPace(series(3, 100), { turnins = list })
			assert.are.equal(2, pace.basis.turnins)
			assert.are.equal(90, pace.basis.turninValue)
			assert.are.equal(130, pace.perMatch)
		end)

		it("runs the window up to now when it is given", function()
			local list = { turnin(LAST + 1, 30), turnin(NOW, 60), turnin(NOW + 1, 1000) }
			local pace = Projection.HonorPace(series(3, 100), { now = NOW, turnins = list })
			assert.are.equal(2, pace.basis.turnins)
			assert.are.equal(90, pace.basis.turninValue)

			local days = Projection.HonorPace(series(3, 100), { kind = "days", now = NOW, turnins = list })
			assert.are.equal(2, days.basis.turnins)
			assert.are.equal(130, days.perMatch)
		end)

		it("starts the window at the earliest match's end when it has no start time", function()
			local matches = series(3, 100)
			matches[1].startedAt = nil
			local list = { turnin(FROM, 1000), turnin(NOW - 3 * 3600, 30) }
			local pace = Projection.HonorPace(matches, { turnins = list })
			assert.are.equal(1, pace.basis.turnins)
			assert.are.equal(30, pace.basis.turninValue)
		end)

		it("starts the window at the oldest picked match, not at older ones", function()
			-- 25 matches: the last 20 are picked; a turn-in before the 20th from the end is out.
			local matches = series(25, 100)
			local list = { turnin(NOW - 21 * 3600, 1000), turnin(NOW - 20 * 3600, 40) }
			local pace = Projection.HonorPace(matches, { turnins = list })
			assert.are.equal(1, pace.basis.turnins)
			assert.are.equal(102, pace.perMatch)
		end)

		it("adds the faction's turn-in reputation and ignores the other factions", function()
			local matches = series(3, 100)
			for _, m in ipairs(matches) do
				m.reputation = { [FACTION] = 20 }
			end
			local list = {
				turnin(NOW - 2 * 3600, 75, { [FACTION] = 30, [OTHER] = 500 }),
				turnin(NOW - 2 * 3600, 75, { [OTHER] = 500 }),
				turnin(NOW - 2 * 3600, 75),
			}
			local pace = Projection.ReputationPace(matches, FACTION, { turnins = list })
			assert.are.equal(30, pace.perMatch)
			assert.are.same(
				{ kind = "lastN", n = 20, matches = 3, seconds = 0, turnins = 1, turninValue = 30 },
				pace.basis
			)
			local other = Projection.ReputationPace(matches, OTHER, { turnins = list })
			assert.is_nil(other.perMatch)
			assert.are.equal(0, other.basis.turnins)
			assert.are.equal(0, Projection.ReputationPace(matches, nil, { turnins = list }).basis.turnins)
		end)

		it("ignores malformed turn-ins and modifies nothing", function()
			local matches = series(3, 100)
			local inside = NOW - 2 * 3600
			local list = {
				"not a record",
				turnin(nil, 1000),
				turnin("soon", 1000),
				turnin(inside, nil),
				turnin(inside, "75"),
				turnin(inside, 0 / 0),
				turnin(inside, 150),
			}
			list[4].reputation = { [FACTION] = "50" }
			local before, listBefore = helper.copy(matches), helper.copy(list)
			local pace = Projection.HonorPace(matches, { turnins = list })
			assert.are.equal(1, pace.basis.turnins)
			assert.are.equal(150, pace.basis.turninValue)
			assert.are.equal(0, Projection.ReputationPace(matches, FACTION, { turnins = list }).basis.turnins)
			assert.are.same(before, matches)
			assert.are.equal(#listBefore, #list)
			for i = 2, #list do
				assert.are.same(listBefore[i].at, list[i].at)
				assert.are.same(listBefore[i].reputation, list[i].reputation)
			end
		end)

		it("gives the old result without turn-ins", function()
			local matches = series(4, 120)
			local old = Projection.HonorPace(matches)
			assert.are.same(old, Projection.HonorPace(matches, { turnins = {} }))
			assert.are.same(old, Projection.HonorPace(matches, { turnins = "x" }))
			assert.are.equal(0, old.basis.turnins)
			assert.are.equal(0, old.basis.turninValue)
		end)

		it("never makes a pace appear with too few matches", function()
			local pace = Projection.HonorPace(series(2, 100), { now = NOW, turnins = { turnin(NOW - 3600, 5000) } })
			assert.is_nil(pace.perMatch)
			assert.is_nil(pace.perHour)
			assert.are.equal(2, pace.basis.matches)
			assert.are.equal(1, pace.basis.turnins)

			local none = Projection.HonorPace({}, { now = NOW, turnins = { turnin(NOW - 3600, 5000) } })
			assert.is_nil(none.perMatch)
			assert.are.equal(0, none.basis.turnins)
		end)
	end)

	describe("MatchesPerDay", function()
		it("counts the matches a day over the last d days", function()
			local pace = Projection.MatchesPerDay(series(14, 100), NOW, 7)
			assert.are.equal(2, pace.perDay)
			assert.are.same({ kind = "days", days = 7, matches = 14, seconds = 0 }, pace.basis)
		end)

		it("gives nothing without enough matches or without now", function()
			assert.is_nil(Projection.MatchesPerDay(series(2, 100), NOW).perDay)
			assert.is_nil(Projection.MatchesPerDay(series(5, 100), nil).perDay)
			assert.are.equal(7, Projection.MatchesPerDay({}, NOW).basis.days)
		end)
	end)

	describe("Remaining", function()
		it("gives what is left to the target", function()
			assert.are.equal(250, Projection.Remaining(750, 1000))
		end)

		it("gives zero when the target is already met", function()
			assert.are.equal(0, Projection.Remaining(1000, 1000))
			assert.are.equal(0, Projection.Remaining(1200, 1000))
		end)

		it("gives nil when either side is unknown", function()
			assert.is_nil(Projection.Remaining(nil, 1000))
			assert.is_nil(Projection.Remaining(100, nil))
			assert.is_nil(Projection.Remaining("100", 1000))
			assert.is_nil(Projection.Remaining(0 / 0, 1000))
		end)
	end)

	describe("Estimate", function()
		local basis = { kind = "lastN", n = 20, matches = 20, seconds = 12000 }

		it("rounds the matches up and keeps hours and days exact", function()
			local estimate = Projection.Estimate(1000, { perMatch = 300, perHour = 400, basis = basis }, 2, NOW)
			assert.are.equal(4, estimate.matches)
			assert.are.equal(2.5, estimate.hours)
			assert.are.equal(2, estimate.days)
			assert.are.equal(NOW + 2 * DAY, estimate.date)
			assert.are.equal(basis, estimate.basis)
		end)

		it("gives exact matches when the pace divides the remaining", function()
			assert.are.equal(5, Projection.Estimate(1000, { perMatch = 200 }).matches)
		end)

		it("gives zero when the goal is met", function()
			local estimate = Projection.Estimate(0, { perMatch = 100, perHour = 600, basis = basis }, 3, NOW)
			assert.are.same({ matches = 0, hours = 0, days = 0, date = NOW, basis = basis }, estimate)
		end)

		it("gives nil fields for a zero or negative pace", function()
			for _, perMatch in ipairs({ 0, -5 }) do
				local estimate =
					Projection.Estimate(100, { perMatch = perMatch, perHour = perMatch, basis = basis }, 2, NOW)
				assert.is_nil(estimate.matches)
				assert.is_nil(estimate.hours)
				assert.is_nil(estimate.days)
				assert.is_nil(estimate.date)
				assert.are.equal(basis, estimate.basis)
			end
		end)

		it("gives nil fields for missing inputs", function()
			local pace = { perMatch = 100, perHour = 600, basis = basis }
			assert.is_nil(Projection.Estimate(nil, pace, 2, NOW).matches)
			assert.is_nil(Projection.Estimate(-1, pace, 2, NOW).matches)
			assert.are.same({}, Projection.Estimate(100, nil, 2, NOW))

			local noRate = Projection.Estimate(100, pace, nil, NOW)
			assert.are.equal(1, noRate.matches)
			assert.is_nil(noRate.days)
			assert.is_nil(noRate.date)
			assert.is_nil(Projection.Estimate(100, pace, 0, NOW).days)

			local noNow = Projection.Estimate(100, pace, 2)
			assert.are.equal(0.5, noNow.days)
			assert.is_nil(noNow.date)

			local noHourly = Projection.Estimate(100, { perMatch = 100, basis = basis }, 2, NOW)
			assert.is_nil(noHourly.hours)
			assert.are.equal(1, noHourly.matches)
		end)

		it("estimates from a pace computed from matches", function()
			local list = series(3, 100)
			local pace = Projection.HonorPace(list)
			local estimate = Projection.Estimate(Projection.Remaining(750, 1000), pace, 2, NOW)
			assert.are.equal(3, estimate.matches)
			assert.are.equal(250 / 600, estimate.hours)
			assert.are.equal(1.5, estimate.days)
			assert.are.equal("lastN", estimate.basis.kind)
		end)
	end)

	describe("NextStanding", function()
		it("gives the reputation left to the next standing and to Exalted", function()
			-- Friendly (5): 3000 .. 9000.
			local standing = Projection.NextStanding(5000, 3000, 9000, 5)
			assert.are.same({
				toNext = 4000,
				nextReaction = 6,
				toExalted = 37000,
				exalted = false,
				current = 2000,
				span = 6000,
			}, standing)
		end)

		it("starts the next standing's count once a threshold is crossed", function()
			-- Just below Honored, then just past it: the game moves the range with the standing.
			local below = Projection.NextStanding(8999, 3000, 9000, 5)
			assert.are.equal(1, below.toNext)
			assert.are.equal(6, below.nextReaction)
			local past = Projection.NextStanding(9001, 9000, 21000, 6)
			assert.are.equal(11999, past.toNext)
			assert.are.equal(7, past.nextReaction)
			assert.are.equal(1, past.current)
			assert.are.equal(32999, past.toExalted)
		end)

		it("gives nothing more to reach at Exalted", function()
			local standing = Projection.NextStanding(42500, 42000, 42999, 8)
			assert.is_nil(standing.toNext)
			assert.is_nil(standing.nextReaction)
			assert.are.equal(0, standing.toExalted)
			assert.is_true(standing.exalted)
			assert.are.equal(500, standing.current)
		end)

		it("counts from below Neutral", function()
			-- Hostile (2): -6000 .. -3000.
			local standing = Projection.NextStanding(-4000, -6000, -3000, 2)
			assert.are.equal(1000, standing.toNext)
			assert.are.equal(46000, standing.toExalted)
		end)

		it("uses the thresholds passed in", function()
			local standing = Projection.NextStanding(50, 0, 100, 2, { 0, 100, 300 })
			assert.are.equal(50, standing.toNext)
			assert.are.equal(250, standing.toExalted)
			assert.is_false(standing.exalted)
			assert.is_true(Projection.NextStanding(300, 300, 301, 3, { 0, 100, 300 }).exalted)
		end)

		it("gives nil when an input is not a number", function()
			assert.is_nil(Projection.NextStanding(nil, 0, 3000, 4))
			assert.is_nil(Projection.NextStanding(100, nil, 3000, 4))
			assert.is_nil(Projection.NextStanding(100, 0, nil, 4))
			assert.is_nil(Projection.NextStanding(100, 0, 3000, nil))
		end)
	end)

	describe("RankPace", function()
		local function rankMatch(i, points, opts)
			opts = opts or {}
			local before = 8000 + i * 1000
			return {
				map = "Arathi Basin",
				result = "win",
				startedAt = NOW - (20 - i) * DAY,
				endedAt = NOW - (20 - i) * DAY + 1200,
				duration = opts.duration == nil and 1200 or opts.duration or nil,
				rankBefore = { level = 6, earned = 0, total = before },
				rankAfter = { level = 6, earned = 0, total = before + points, weekCapTotal = opts.cap or 99999 },
			}
		end

		it("gives rank points per match and per hour", function()
			local pace = Projection.RankPace({ rankMatch(1, 200), rankMatch(2, 300), rankMatch(3, 400) })
			assert.are.equal(300, pace.perMatch)
			assert.are.equal(900, pace.perHour)
			assert.are.equal(3, pace.basis.matches)
			assert.are.equal(0, pace.basis.capped)
			assert.are.equal("lastN", pace.basis.kind)
		end)

		it("leaves out the matches that ended at the cap", function()
			local capped = rankMatch(4, 10, { cap = 8000 + 4 * 1000 + 10 })
			local pace = Projection.RankPace({ rankMatch(1, 200), rankMatch(2, 300), rankMatch(3, 400), capped })
			assert.are.equal(300, pace.perMatch)
			assert.are.equal(3, pace.basis.matches)
			assert.are.equal(1, pace.basis.capped)
		end)

		it("is nil below MIN_MATCHES, and skips matches without rank points", function()
			local pace = Projection.RankPace({ rankMatch(1, 200), rankMatch(2, 300), { map = "x", result = "win" } })
			assert.is_nil(pace.perMatch)
			assert.is_nil(pace.perHour)
			assert.are.equal(2, pace.basis.matches)
		end)

		it("reads the last n matches with rank points, and the last days", function()
			local list = {}
			for i = 1, 6 do
				list[i] = rankMatch(i, i * 100)
			end
			local pace = Projection.RankPace(list, { kind = "lastN", n = 3 })
			assert.are.equal(500, pace.perMatch)
			pace = Projection.RankPace(list, { kind = "days", days = 16, now = NOW })
			assert.are.equal(3, pace.basis.matches)
		end)
	end)
end)
