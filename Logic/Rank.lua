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
