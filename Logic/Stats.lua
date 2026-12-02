-- Logic/Stats.lua — totals, winrate, honor and marks over a list of matches.
--
-- Pure layer: no WoW API, no frame, no global, and no date() or time() call. The caller
-- reads the clock and hands it in, so every function here is testable outside the game.
-- Every number /bgl shows comes from here (AGENTS.md: "A number shown anywhere is
-- computed in layer 1 and has a spec").
--
-- Matches are the records of Logic/Session.lua: map, instanceId, startedAt, endedAt,
-- duration, faction, result, winnerRaw, honorBefore, honorAfter, score. They are read,
-- never modified.
local _, ns = ...

local Stats = {}
ns.Stats = Stats

-- Logic/Result.lua owns the marks rule (D3); BGLedger.toc loads it before this file.
local Result = assert(ns.Result, "Logic/Result.lua must be loaded before Logic/Stats.lua")

local SECONDS_PER_DAY = 86400

-- The counter in a summary for each of the four results (D4).
local COUNTER = { win = "wins", loss = "losses", draw = "draws", left = "left" }

-- A real number: not nil, not a string, not NaN.
local function isNumber(value)
	return type(value) == "number" and value == value
end

-- The honor currency difference over a match: honorAfter - honorBefore, or nil when
-- either side is not a number or the delta is negative (a reset or a spend between the
-- two readings is not honor earned in the match); a non-table argument has no delta.
-- The first choice of Stats.MatchHonor (D11): a view reads it through that rule.
function Stats.HonorDelta(match)
	if type(match) ~= "table" then
		return nil
	end
	if not isNumber(match.honorBefore) or not isNumber(match.honorAfter) then
		return nil
	end
	local delta = match.honorAfter - match.honorBefore
	if delta < 0 then
		return nil
	end
	return delta
end

-- The honor a match earned, by the one rule every view uses (D11): the larger of the
-- currency difference of Stats.HonorDelta, the honor the game credited, and the
-- scoreboard's own Honor value for the player's row (score.honorGained), each when it is a
-- number. The scoreboard leaves out an end-of-match bonus, so it is a lower bound of the
-- match's honor and the currency normally wins; a currency difference below it was cut
-- short by something outside the match: the honor cap (issue #105) or a spend inside the
-- settle window. nil when neither is known.
function Stats.MatchHonor(match)
	if type(match) ~= "table" then
		return nil
	end
	local delta = Stats.HonorDelta(match)
	local score = match.score
	local scoreboard = nil
	if type(score) == "table" and isNumber(score.honorGained) then
		scoreboard = score.honorGained
	end
	if delta == nil then
		return scoreboard
	end
	if scoreboard ~= nil and scoreboard > delta then
		return scoreboard
	end
	return delta
end

-- Summarizes a list of matches under settings (BGLedgerDB.settings).
--
-- Returns { games, wins, losses, draws, left, winrate, honor, marks }:
--   games    matches with one of the four results; any other entry is skipped
--   winrate  a ratio in [0, 1] (D5): wins over every result, or over wins and losses
--            only when settings.winrateCountsDrawsAndLeaves is false; nil when the
--            denominator is zero
--   honor    the sum of the honor earned (see Stats.MatchHonor); 0 when none is known
--   marks    the sum of Result.Marks(result, settings.marks)
-- A missing or malformed settings table uses the defaults.
function Stats.Summarize(matches, settings)
	local summary = { games = 0, wins = 0, losses = 0, draws = 0, left = 0, honor = 0, marks = 0 }
	if type(settings) ~= "table" then
		settings = {}
	end

	if type(matches) == "table" then
		for _, match in ipairs(matches) do
			local counter = type(match) == "table" and COUNTER[match.result]
			if counter then
				summary.games = summary.games + 1
				summary[counter] = summary[counter] + 1
				summary.marks = summary.marks + Result.Marks(match.result, settings.marks)
				local honor = Stats.MatchHonor(match)
				if honor then
					summary.honor = summary.honor + honor
				end
			end
		end
	end

	local denominator
	if settings.winrateCountsDrawsAndLeaves == false then
		denominator = summary.wins + summary.losses
	else
		denominator = summary.wins + summary.losses + summary.draws + summary.left
	end
	if denominator > 0 then
		summary.winrate = summary.wins / denominator
	end
	return summary
end

-- Groups matches by map and summarizes each group.
--
-- Returns a dense array of { map, summary }, sorted by games descending, then by map
-- name. A match with no map name, or with no valid result, belongs to no group.
function Stats.ByMap(matches, settings)
	local groups, order = {}, {}
	if type(matches) == "table" then
		for _, match in ipairs(matches) do
			if type(match) == "table" and type(match.map) == "string" and COUNTER[match.result] then
				local group = groups[match.map]
				if group == nil then
					group = {}
					groups[match.map] = group
					order[#order + 1] = match.map
				end
				group[#group + 1] = match
			end
		end
	end

	local rows = {}
	for _, map in ipairs(order) do
		rows[#rows + 1] = { map = map, summary = Stats.Summarize(groups[map], settings) }
	end
	table.sort(rows, function(a, b)
		if a.summary.games ~= b.summary.games then
			return a.summary.games > b.summary.games
		end
		return a.map < b.map
	end)
	return rows
end

-- Keeps the matches whose time falls in [fromTime, toTime): endedAt, or startedAt for a
-- match that has not ended. A nil bound leaves that side open. A match with neither
-- time is dropped. Returns a new dense array in the original order.
function Stats.Filter(matches, fromTime, toTime)
	local kept = {}
	if type(matches) ~= "table" then
		return kept
	end
	for _, match in ipairs(matches) do
		if type(match) == "table" then
			local at = match.endedAt
			if not isNumber(at) then
				at = match.startedAt
			end
			if isNumber(at) and (fromTime == nil or at >= fromTime) and (toTime == nil or at < toTime) then
				kept[#kept + 1] = match
			end
		end
	end
	return kept
end

-- The start of today and of this week, as timestamps comparable with now.
--
-- dateTable is the local calendar view of now, as date("*t", now) returns it:
-- { year, month, day, wday, hour, min, sec }, with wday 1 = Sunday. Weeks start on Monday.
-- Returns { today = <timestamp>, week = <timestamp> }, or nil when now or a field the
-- computation needs is not a number.
--
-- The bounds step back by whole days from midnight, so on the day a daylight saving
-- change happens inside the span, a bound is off by that hour.
function Stats.PeriodBounds(now, dateTable)
	if not isNumber(now) or type(dateTable) ~= "table" then
		return nil
	end
	local wday, hour, min, sec = dateTable.wday, dateTable.hour, dateTable.min, dateTable.sec
	if not (isNumber(wday) and isNumber(hour) and isNumber(min) and isNumber(sec)) then
		return nil
	end
	local today = now - (hour * 3600 + min * 60 + sec)
	-- Days since Monday: Monday (2) -> 0, Sunday (1) -> 6.
	local sinceMonday = (wday + 5) % 7
	return { today = today, week = today - sinceMonday * SECONDS_PER_DAY }
end
