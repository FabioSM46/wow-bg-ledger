-- Logic/Trends.lua — matches grouped per day or per week, and running totals over them.
--
-- Pure layer: no WoW API, no frame, no global, and no date() or time() call. The caller
-- reads the clock and hands it in: now, date("*t", now), and dateOf, a function that turns
-- a timestamp into its local calendar table (function(ts) return date("*t", ts) end).
--
-- Every number of a bucket comes from Stats.Summarize, so the rules (results, winrate per
-- D5 and its setting, honor per D11, marks per D3) have a single implementation.
--
-- Units step by whole days from midnight, as Stats.PeriodBounds: across a daylight saving
-- change a bucket boundary is off by that hour.
local _, ns = ...

local Trends = {}
ns.Trends = Trends

-- Logic/Stats.lua summarizes and filters; BGLedger.toc loads it before this file.
local Stats = assert(ns.Stats, "Logic/Stats.lua must be loaded before Logic/Trends.lua")

local SECONDS_PER_DAY = 86400

-- The length of each unit, in seconds.
local STEP = { day = SECONDS_PER_DAY, week = 7 * SECONDS_PER_DAY }

-- "all" switches from days to weeks when its range spans more than this many days.
local MAX_DAILY_DAYS = 60

-- A guard against a runaway range (a corrupt timestamp): no chart shows this many bars.
local MAX_BUCKETS = 5000

-- The fields Stats.Summarize returns, copied into each bucket.
local FIELDS = { "games", "wins", "losses", "draws", "left", "winrate", "honor", "marks" }

-- A real number: not nil, not a string, not NaN.
local function isNumber(value)
	return type(value) == "number" and value == value
end

-- The calendar table of ts through dateOf, or nil when dateOf is missing, fails or
-- returns something other than a table.
local function calendar(dateOf, ts)
	if type(dateOf) ~= "function" then
		return nil
	end
	local ok, t = pcall(dateOf, ts)
	if ok and type(t) == "table" then
		return t
	end
	return nil
end

-- The start of the unit holding ts: its midnight for a day, the midnight of its Monday for
-- a week, both from Stats.PeriodBounds so there is one rule for the start of a day and of a
-- week. ts itself when the calendar fields are not readable.
local function unitStart(unit, ts, dateOf)
	local bounds = Stats.PeriodBounds(ts, calendar(dateOf, ts))
	if not bounds then
		return ts
	end
	if unit == "week" then
		return bounds.week
	end
	return bounds.today
end

-- A short label for the unit starting at ts: "MM-DD" of the day, or of the Monday for a
-- week. An empty string when the calendar is not readable.
local function label(ts, dateOf)
	local t = calendar(dateOf, ts)
	if not t or not (isNumber(t.month) and isNumber(t.day)) then
		return ""
	end
	return string.format("%02d-%02d", t.month, t.day)
end

-- The time a match counts at: endedAt, or startedAt when it has no end (as Stats.Filter).
local function matchTime(match)
	if isNumber(match.endedAt) then
		return match.endedAt
	end
	return match.startedAt
end

-- Groups matches into the days or weeks of [from, to).
--
--   unit    "day" or "week" (weeks start on Monday, as Stats.PeriodBounds)
--   from    the first timestamp kept; the first bucket starts at the start of its unit
--   to      the first timestamp left out
--   dateOf  function(ts) returning date("*t", ts)
--
-- Returns a dense, time-ordered array with one entry per unit in [from, to), empty units
-- included (games 0, winrate nil), each
-- { start, label, games, wins, losses, draws, left, winrate, honor, marks }.
-- A match belongs to the bucket of its endedAt (startedAt when it has no end); matches
-- outside [from, to) are ignored. A range of more than 5000 units keeps the newest 5000.
-- Returns an empty array when unit is unknown or the
-- range is empty or not made of numbers.
function Trends.Buckets(matches, settings, unit, from, to, dateOf)
	local buckets = {}
	local step = STEP[unit]
	if not step or not isNumber(from) or not isNumber(to) or to <= from then
		return buckets
	end

	local first = unitStart(unit, from, dateOf)
	local count = math.ceil((to - first) / step)
	if count > MAX_BUCKETS then
		-- Keep the newest units: slide the first bucket forward by whole units.
		first = first + (count - MAX_BUCKETS) * step
		count = MAX_BUCKETS
	end

	local groups = {}
	for i = 1, count do
		groups[i] = {}
	end
	for _, match in ipairs(Stats.Filter(matches, from, to)) do
		local index = math.floor((matchTime(match) - first) / step) + 1
		if groups[index] then
			local group = groups[index]
			group[#group + 1] = match
		end
	end

	for i = 1, count do
		local start = first + (i - 1) * step
		local summary = Stats.Summarize(groups[i], settings)
		local bucket = { start = start, label = label(start, dateOf) }
		for _, field in ipairs(FIELDS) do
			bucket[field] = summary[field]
		end
		buckets[i] = bucket
	end
	return buckets
end

-- The running total of one numeric field of the buckets ("honor" or "marks"), as a dense
-- array aligned with the buckets: entry i is the sum of the field over buckets 1..i. A
-- field that is not a number in a bucket adds nothing.
function Trends.Cumulative(buckets, field)
	local totals = {}
	if type(buckets) ~= "table" then
		return totals
	end
	local sum = 0
	for i, bucket in ipairs(buckets) do
		local value = type(bucket) == "table" and bucket[field]
		if isNumber(value) then
			sum = sum + value
		end
		totals[i] = sum
	end
	return totals
end

-- The earliest time a match counts at, or nil when no match has a time.
local function firstTime(matches)
	local earliest
	if type(matches) ~= "table" then
		return nil
	end
	for _, match in ipairs(matches) do
		if type(match) == "table" then
			local at = matchTime(match)
			if isNumber(at) and (earliest == nil or at < earliest) then
				earliest = at
			end
		end
	end
	return earliest
end

-- The range and unit of a trends period, ending with today.
--
--   period     "7days", "30days" or "all"
--   now        the current timestamp
--   dateTable  date("*t", now)
--   matches    the recorded matches; only "all" reads them, to start from the first one
--
-- Returns from, to, unit: to is the start of tomorrow, so today is the last day. "7days"
-- and "30days" are that many days ending today, by day. "all" starts on the day of the
-- first recorded match (today when there is none) and is by day, unless it spans more than
-- 60 days: then it is by week, from the Monday of that first week to the end of this
-- week. Returns nil for an unknown period or an unreadable clock.
function Trends.PeriodRange(period, now, dateTable, matches)
	local bounds = Stats.PeriodBounds(now, dateTable)
	if not bounds then
		return nil
	end
	local today = bounds.today
	local to = today + SECONDS_PER_DAY

	if period == "7days" then
		return today - 6 * SECONDS_PER_DAY, to, "day"
	elseif period == "30days" then
		return today - 29 * SECONDS_PER_DAY, to, "day"
	elseif period ~= "all" then
		return nil
	end

	-- Whole days back from today to the day of the first match (0 when it is today or later).
	local daysBack = 0
	local earliest = firstTime(matches)
	if earliest and earliest < today then
		daysBack = math.ceil((today - earliest) / SECONDS_PER_DAY)
	end
	local from = today - daysBack * SECONDS_PER_DAY
	if daysBack + 1 <= MAX_DAILY_DAYS then
		return from, to, "day"
	end

	-- By week: back to the Monday of the first match's week, forward to next Monday. The
	-- week start comes from Stats.PeriodBounds for both ends.
	local sinceMondayToday = (today - bounds.week) / SECONDS_PER_DAY
	local sinceMondayFrom = (sinceMondayToday - daysBack) % 7
	return from - sinceMondayFrom * SECONDS_PER_DAY, bounds.week + 7 * SECONDS_PER_DAY, "week"
end
