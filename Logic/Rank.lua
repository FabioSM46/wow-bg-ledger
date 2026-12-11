-- Logic/Rank.lua — the Season PvP rank: its reading, its stored form and the rank points of
-- a match (issue #113).
--
-- Pure layer: no WoW API, no frame, no global. Game/Tracker.lua asks the game and hands
-- the answers in as plain data.
--
-- On WoW Forever the PvP tab of the character window (PVPRankFrame) reads the rank from the
-- renown of faction 2800 (verified in game, ROADMAP.md):
--   C_MajorFactions.GetMajorFactionProgressionInfo(2800) = { renownLevel,
--     renownReputationEarned, renownLevelThreshold, maxLevel, currentWeekProgressiveMaxLevel,
--     previousWeekProgressiveMaxLevel, weekNumber }
--   C_MajorFactions.GetTotalReputationForRenownLevel(2800, level) = the rank points needed
--     to reach level (6 -> 6750, 7 -> 8400)
-- The tab's "Total Rank Progress" is the total of the current level plus the points earned
-- in it (6750 + 1410 = 8160), and its cap the total of the week's maximum level.
--
-- A reading (Rank.Reading):
--   { level, earned, threshold, total, weekMaxLevel, maxLevel, weekCapTotal }
-- level and earned are always numbers; every other field is nil, never 0, when the game
-- does not report it. total is the season's rank points so far: it keeps rising across a
-- level up, where earned starts again from zero, so the points of a match are measured on it.
--
-- A match stores the raw facts (Logic/Session.lua, schema v8):
--   rankBefore = { level, earned, total }                              -- on entering
--   rankAfter  = { level, earned, total, weekMaxLevel, weekCapTotal }  -- after the end
local _, ns = ...

local Rank = {}
ns.Rank = Rank

-- The renown faction that carries the PvP rank on WoW Forever.
Rank.FACTION_ID = 2800

-- A real number: not nil, not a string, not NaN.
local function number(value)
	if type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge then
		return value
	end
	return nil
end

-- A number that is not negative, else nil.
local function count(value)
	value = number(value)
	if value == nil or value < 0 then
		return nil
	end
	return value
end

-- Builds a reading from what the game reported:
--   progress       the table of GetMajorFactionProgressionInfo
--   levelTotal     GetTotalReputationForRenownLevel for progress.renownLevel
--   weekCapTotal   GetTotalReputationForRenownLevel for progress.currentWeekProgressiveMaxLevel
-- Returns nil unless progress carries a level and the points earned in it.
function Rank.Reading(progress, levelTotal, weekCapTotal)
	if type(progress) ~= "table" then
		return nil
	end
	local level, earned = count(progress.renownLevel), count(progress.renownReputationEarned)
	if level == nil or earned == nil then
		return nil
	end
	levelTotal = count(levelTotal)
	local total = nil
	if levelTotal ~= nil then
		total = levelTotal + earned
	end
	return {
		level = level,
		earned = earned,
		threshold = count(progress.renownLevelThreshold),
		total = total,
		weekMaxLevel = count(progress.currentWeekProgressiveMaxLevel),
		maxLevel = count(progress.maxLevel),
		weekCapTotal = count(weekCapTotal),
	}
end

-- The stored form of a reading on entering: { level, earned, total }, or nil when reading
-- is not a usable reading.
function Rank.Before(reading)
	if type(reading) ~= "table" then
		return nil
	end
	local level, earned = count(reading.level), count(reading.earned)
	if level == nil or earned == nil then
		return nil
	end
	return { level = level, earned = earned, total = count(reading.total) }
end

-- The stored form of a reading after the end: { level, earned, total, weekMaxLevel,
-- weekCapTotal }, or nil when reading is not a usable reading.
function Rank.After(reading)
	local after = Rank.Before(reading)
	if after == nil then
		return nil
	end
	after.weekMaxLevel = count(reading.weekMaxLevel)
	after.weekCapTotal = count(reading.weekCapTotal)
	return after
end

-- Whether two stored forms hold the same values.
function Rank.Same(a, b)
	if type(a) ~= "table" or type(b) ~= "table" then
		return a == b
	end
	for _, key in ipairs({ "level", "earned", "total", "weekMaxLevel", "weekCapTotal" }) do
		if a[key] ~= b[key] then
			return false
		end
	end
	return true
end

-- The rank points a match gave: rankAfter.total - rankBefore.total, or nil when either
-- total is missing or the difference is negative (a new season, a reset).
function Rank.MatchPoints(match)
	if type(match) ~= "table" or type(match.rankBefore) ~= "table" or type(match.rankAfter) ~= "table" then
		return nil
	end
	local before, after = count(match.rankBefore.total), count(match.rankAfter.total)
	if before == nil or after == nil or after < before then
		return nil
	end
	return after - before
end

-- Whether the match ended at the week's cap: its total after the end reached the total of
-- the week's maximum level, so the points it gave may be fewer than it earned. false when
-- either is unknown.
function Rank.EndedAtCap(match)
	if type(match) ~= "table" or type(match.rankAfter) ~= "table" then
		return false
	end
	local total, cap = count(match.rankAfter.total), count(match.rankAfter.weekCapTotal)
	return total ~= nil and cap ~= nil and total >= cap
end

-- The seconds a match lasted: its duration, or endedAt - startedAt; nil when neither is a
-- positive number.
local function matchSeconds(match)
	local duration = number(match.duration)
	if duration ~= nil and duration > 0 then
		return duration
	end
	local endedAt, startedAt = number(match.endedAt), number(match.startedAt)
	if endedAt ~= nil and startedAt ~= nil and endedAt > startedAt then
		return endedAt - startedAt
	end
	return nil
end

-- The time a match is placed at: endedAt, else startedAt; nil without either.
local function matchTime(match)
	return number(match.endedAt) or number(match.startedAt)
end

-- The rank points each battleground gave, over the matches that carry them (MatchPoints).
--
-- A match that ended at the week's cap (EndedAtCap) gave fewer points than it earned: it
-- is counted in matches and capped, never in the rates.
--
-- Returns a dense array, fastest first, of
--   { map, matches, capped, counted, points, seconds, timed, perMatch, perHour }
--   matches   the map's matches with rank points
--   capped    how many of them ended at the cap
--   counted   matches - capped: the matches the rates read
--   points    their rank points
--   seconds   the match time of the counted matches whose length is known, timed of them
--   perMatch  points / counted, nil when counted is 0
--   perHour   the points of the timed matches per hour of their time, nil without one
-- Order: perHour (a map without one last), then perMatch, then matches, then the map name.
-- A map with no match carrying rank points is absent, never a row of zeros.
function Rank.ByMap(matches)
	local groups, order = {}, {}
	for _, match in ipairs(type(matches) == "table" and matches or {}) do
		local points = type(match) == "table" and type(match.map) == "string" and Rank.MatchPoints(match) or nil
		if points ~= nil then
			local row = groups[match.map]
			if row == nil then
				row = { map = match.map, matches = 0, capped = 0, counted = 0, points = 0, seconds = 0, timed = 0 }
				row.timedPoints = 0
				groups[match.map] = row
				order[#order + 1] = row
			end
			row.matches = row.matches + 1
			if Rank.EndedAtCap(match) then
				row.capped = row.capped + 1
			else
				row.counted = row.counted + 1
				row.points = row.points + points
				local length = matchSeconds(match)
				if length ~= nil then
					row.seconds = row.seconds + length
					row.timed = row.timed + 1
					row.timedPoints = row.timedPoints + points
				end
			end
		end
	end
	for _, row in ipairs(order) do
		if row.counted > 0 then
			row.perMatch = row.points / row.counted
		end
		if row.seconds > 0 then
			row.perHour = row.timedPoints / row.seconds * 3600
		end
		row.timedPoints = nil
	end
	table.sort(order, function(a, b)
		if (a.perHour ~= nil) ~= (b.perHour ~= nil) then
			return a.perHour ~= nil
		end
		if a.perHour ~= nil and a.perHour ~= b.perHour then
			return a.perHour > b.perHour
		end
		if (a.perMatch or -1) ~= (b.perMatch or -1) then
			return (a.perMatch or -1) > (b.perMatch or -1)
		end
		if a.matches ~= b.matches then
			return a.matches > b.matches
		end
		return a.map < b.map
	end)
	return order
end

-- The season total over time: one point per match whose rankAfter carries a total, oldest
-- first (by endedAt, else startedAt; a match with neither is left out).
--
-- Returns a dense array of { at, map, total, level, cap, points, levelUp }:
--   total    rankAfter.total;  level rankAfter.level;  cap rankAfter.weekCapTotal (or nil)
--   points   MatchPoints (nil when the match has no total on entering)
--   levelUp  true when the match ended at a higher level than it started at
function Rank.Progress(matches)
	local points = {}
	for _, match in ipairs(type(matches) == "table" and matches or {}) do
		local after = type(match) == "table" and match.rankAfter or nil
		local at = type(match) == "table" and matchTime(match) or nil
		local total = type(after) == "table" and count(after.total) or nil
		if total ~= nil and at ~= nil then
			local before = type(match.rankBefore) == "table" and count(match.rankBefore.level) or nil
			local level = count(after.level)
			points[#points + 1] = {
				at = at,
				map = type(match.map) == "string" and match.map or nil,
				total = total,
				level = level,
				cap = count(after.weekCapTotal),
				points = Rank.MatchPoints(match),
				levelUp = before ~= nil and level ~= nil and level > before,
			}
		end
	end
	table.sort(points, function(a, b)
		return a.at < b.at
	end)
	return points
end

-- The rank goal: the level to reach, what is left to it, and whether the week's cap stops
-- the climb before it.
--
-- reading      the current Rank.Reading (Tracker.ReadRank)
-- targetLevel  the level asked for (settings.goals.rankTarget); nil or not above the
--              current level means the next one. It is capped to reading.maxLevel.
-- totalOf      a function(level) giving the season total of a level as the game reports
--              it (Tracker.ReadRankTotal), called once with the resolved targetLevel, so
--              the total always belongs to the level the goal aims at; nil, or a function
--              that raises or returns no number, leaves targetTotal nil
--
-- Returns nil without a reading, else
--   { level, targetLevel, targetTotal, total, remaining, reached, max,
--     capLevel, capTotal, toCap, atCap, beyondCap }
--   max        true at the season's last level: there is no next one
--   remaining  targetTotal - total, at least 0; nil without either total
--   reached    remaining is 0
--   capLevel, capTotal  the week's maximum level and its total (nil when unknown)
--   toCap      capTotal - total, at least 0; nil without either
--   atCap      toCap is 0: no more rank points this week
--   beyondCap  the target is above the week's maximum level: it cannot be reached this week
function Rank.Goal(reading, targetLevel, totalOf)
	if type(reading) ~= "table" or count(reading.level) == nil then
		return nil
	end
	local level, maxLevel = reading.level, count(reading.maxLevel)
	local goal = { level = level, total = count(reading.total), max = maxLevel ~= nil and level >= maxLevel }
	targetLevel = count(targetLevel)
	if targetLevel ~= nil then
		targetLevel = math.floor(targetLevel)
	end
	if targetLevel == nil or targetLevel <= level then
		targetLevel = level + 1
	end
	if maxLevel ~= nil and targetLevel > maxLevel then
		targetLevel = maxLevel
	end
	goal.targetLevel = targetLevel
	if type(totalOf) == "function" then
		local ok, total = pcall(totalOf, targetLevel)
		goal.targetTotal = ok and count(total) or nil
	end
	if goal.total ~= nil and goal.targetTotal ~= nil then
		goal.remaining = math.max(0, goal.targetTotal - goal.total)
		goal.reached = goal.remaining == 0
	end
	goal.capLevel = count(reading.weekMaxLevel)
	goal.capTotal = count(reading.weekCapTotal)
	if goal.total ~= nil and goal.capTotal ~= nil then
		goal.toCap = math.max(0, goal.capTotal - goal.total)
		goal.atCap = goal.toCap == 0
	end
	goal.beyondCap = goal.capLevel ~= nil and targetLevel > goal.capLevel
	return goal
end
