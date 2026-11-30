-- Logic/Query.lua — the history query: filters, sorting and period presets.
--
-- Pure layer: no WoW API, no frame, no global, and no date() or time() call. The caller
-- reads the clock and hands in now and date("*t", now), as Views/Chat.lua does for Stats.
-- The History tab and its filter bar read their rows from here; they sort and filter
-- nothing themselves.
--
-- Matches are the records of Logic/Session.lua; any field may be nil. They are read,
-- never modified, and every function returns a new dense array.
local _, ns = ...

local Query = {}
ns.Query = Query

-- Logic/Stats.lua owns the time filter, the period bounds and the honor rule;
-- BGLedger.toc loads it before this file.
local Stats = assert(ns.Stats, "Logic/Stats.lua must be loaded before Logic/Query.lua")

local SECONDS_PER_DAY = 86400

-- The period presets of the filter bar, in the order it shows them.
Query.PERIODS = { "today", "week", "30days", "all" }

-- The honor a match earned, by the one rule Stats uses for its totals (D11).
Query.MatchHonor = Stats.MatchHonor

-- A real number: not nil, not a string, not NaN.
local function isNumber(value)
	return type(value) == "number" and value == value
end

-- endedAt, or startedAt for a match that has not ended; nil when neither is a number.
local function matchTime(match)
	if isNumber(match.endedAt) then
		return match.endedAt
	end
	if isNumber(match.startedAt) then
		return match.startedAt
	end
	return nil
end

-- Keeps the matches that satisfy filter = { map, result, from, to }; a nil field (or a
-- nil filter) means "any". The time bounds are those of Stats.Filter: [from, to) on
-- endedAt, else startedAt. Without any bound a match with no time is kept, since nothing
-- asked about its time. Returns a new dense array in the original order.
function Query.Apply(matches, filter)
	if type(filter) ~= "table" then
		filter = {}
	end
	local candidates
	if filter.from ~= nil or filter.to ~= nil then
		candidates = Stats.Filter(matches, filter.from, filter.to)
	else
		candidates = type(matches) == "table" and matches or {}
	end

	local kept = {}
	for _, match in ipairs(candidates) do
		if
			type(match) == "table"
			and (filter.map == nil or match.map == filter.map)
			and (filter.result == nil or match.result == filter.result)
		then
			kept[#kept + 1] = match
		end
	end
	return kept
end

-- Result order for the "result" column: the order a summary reads (D4).
local RESULT_RANK = { win = 1, loss = 2, draw = 3, left = 4 }

local function scoreField(name)
	return function(match)
		local score = match.score
		if type(score) ~= "table" or not isNumber(score[name]) then
			return nil
		end
		return score[name]
	end
end

-- The value each sortable column compares; nil means "unknown" and always sorts last.
local KEYS = {
	date = matchTime,
	map = function(match)
		return type(match.map) == "string" and match.map or nil
	end,
	result = function(match)
		return RESULT_RANK[match.result]
	end,
	duration = function(match)
		return isNumber(match.duration) and match.duration or nil
	end,
	honor = Stats.MatchHonor,
	kb = scoreField("killingBlows"),
	hk = scoreField("honorableKills"),
	deaths = scoreField("deaths"),
}

-- Sorts rows by column ("date", "map", "result", "duration", "honor", "kb", "hk",
-- "deaths"; an unknown column sorts by date), ascending or descending. Results sort as
-- win, loss, draw, left. A nil value sorts last in both directions. Ties are broken by
-- date descending, then by the original position, so the order is fully determined.
-- Returns a new dense array; rows is not modified.
function Query.Sort(rows, column, descending)
	local key = KEYS[column] or KEYS.date
	local entries = {}
	if type(rows) == "table" then
		for _, match in ipairs(rows) do
			if type(match) == "table" then
				local index = #entries + 1
				entries[index] = { match = match, value = key(match), date = matchTime(match), index = index }
			end
		end
	end

	table.sort(entries, function(a, b)
		if a.value ~= b.value then
			if a.value == nil then
				return false
			end
			if b.value == nil then
				return true
			end
			if descending then
				return a.value > b.value
			end
			return a.value < b.value
		end
		if a.date ~= b.date then
			if a.date == nil then
				return false
			end
			if b.date == nil then
				return true
			end
			return a.date > b.date
		end
		return a.index < b.index
	end)

	local sorted = {}
	for i, entry in ipairs(entries) do
		sorted[i] = entry.match
	end
	return sorted
end

-- The time bounds of a period preset, as from, to for Query.Apply (to is always nil).
--   "today", "week"  the bounds of Stats.PeriodBounds(now, dateTable)
--   "30days"         now - 30 days
--   "all"            nil, nil
-- An unknown period behaves as "all". When now (or the dateTable "today" and "week"
-- need) is not usable there is no bound to compute, and the period is unbounded too.
function Query.PeriodRange(period, now, dateTable)
	if period == "30days" then
		if not isNumber(now) then
			return nil, nil
		end
		return now - 30 * SECONDS_PER_DAY, nil
	end
	if period == "today" or period == "week" then
		local bounds = Stats.PeriodBounds(now, dateTable)
		if bounds == nil then
			return nil, nil
		end
		return bounds[period], nil
	end
	return nil, nil
end

-- The distinct map names of matches, sorted alphabetically: the choices of the map filter.
-- A match with no map name adds nothing. Returns a new dense array.
function Query.Maps(matches)
	local seen, maps = {}, {}
	if type(matches) == "table" then
		for _, match in ipairs(matches) do
			if type(match) == "table" and type(match.map) == "string" and not seen[match.map] then
				seen[match.map] = true
				maps[#maps + 1] = match.map
			end
		end
	end
	table.sort(maps)
	return maps
end
