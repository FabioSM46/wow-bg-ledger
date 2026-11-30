-- Logic/Form.lua — recent form, win and loss streaks and the rolling winrate.
--
-- Pure layer: no WoW API, no frame, no global, and no date() or time() call. The Summary
-- "Form" section and the Trends tab read these numbers; they compute nothing themselves.
--
-- Matches are the records of Logic/Session.lua; any field may be nil. They are read,
-- never modified, and every function returns new tables. Every function first puts the
-- matches in time order (see ordered below) and ignores a match without one of the four
-- results (D4). Every winrate goes through Stats.Summarize, so D5 and the
-- settings.winrateCountsDrawsAndLeaves setting apply exactly as they do in /bgl.
local _, ns = ...

local Form = {}
ns.Form = Form

-- Logic/Stats.lua owns the winrate rule (D5) and Logic/Result.lua the four results;
-- BGLedger.toc loads both before this file.
local Stats = assert(ns.Stats, "Logic/Stats.lua must be loaded before Logic/Form.lua")
local Result = assert(ns.Result, "Logic/Result.lua must be loaded before Logic/Form.lua")

-- A real number: not nil, not a string, not NaN.
local function isNumber(value)
	return type(value) == "number" and value == value
end

-- A sort key for a time field: the number, or +inf when it is missing, so a match with
-- no time sorts after every timed one.
local function timeKey(value)
	if isNumber(value) then
		return value
	end
	return math.huge
end

-- The matches with one of the four results, in time order: by endedAt, then startedAt,
-- then their position in the input, so equal times keep the order they were recorded in.
-- Returns a new dense array.
local function ordered(matches)
	local entries = {}
	if type(matches) ~= "table" then
		return entries
	end
	for index, match in ipairs(matches) do
		if type(match) == "table" and Result.DEFAULT_MARKS[match.result] ~= nil then
			entries[#entries + 1] = {
				match = match,
				ended = timeKey(match.endedAt),
				started = timeKey(match.startedAt),
				index = index,
			}
		end
	end
	table.sort(entries, function(a, b)
		if a.ended ~= b.ended then
			return a.ended < b.ended
		end
		if a.started ~= b.started then
			return a.started < b.started
		end
		return a.index < b.index
	end)
	local sorted = {}
	for i, entry in ipairs(entries) do
		sorted[i] = entry.match
	end
	return sorted
end

-- The finished matches in time order, oldest first (the ordering above), for the other pure
-- modules that read "the last n matches" by the same rule (Logic/Projection.lua). Returns a
-- new dense array; the matches themselves are not copied.
function Form.Ordered(matches)
	return ordered(matches)
end

-- A count argument as a whole number of at least 1, or nil when it is not usable.
local function count(value)
	if not isNumber(value) or value < 1 then
		return nil
	end
	return math.floor(value)
end

-- The last n of a time-ordered list, still oldest first.
local function lastN(sorted, n)
	local tail = {}
	for i = math.max(1, #sorted - n + 1), #sorted do
		tail[#tail + 1] = sorted[i]
	end
	return tail
end

-- The last n finished matches in time order, oldest first: a dense array of
-- { result, endedAt, map }, with fewer entries when fewer matches exist. An n that is not
-- a number of at least 1 gives an empty array; a fractional n is rounded down.
function Form.Recent(matches, n)
	local recent = {}
	n = count(n)
	if n == nil then
		return recent
	end
	for _, match in ipairs(lastN(ordered(matches), n)) do
		recent[#recent + 1] = { result = match.result, endedAt = match.endedAt, map = match.map }
	end
	return recent
end

-- The winrate of the last n finished matches, by Stats.Summarize under settings; nil when
-- none of them counts (no match, an unusable n, or only draws and early leaves with
-- settings.winrateCountsDrawsAndLeaves false).
function Form.RecentWinrate(matches, n, settings)
	n = count(n)
	if n == nil then
		return nil
	end
	return Stats.Summarize(lastN(ordered(matches), n), settings).winrate
end

-- The current, longest win and longest loss streaks, over the finished matches in time
-- order. A streak is a run of consecutive wins or consecutive losses; a draw or an early
-- leave breaks it.
--
-- Returns { current, longestWin, longestLoss }:
--   current      { kind = "win" | "loss", length } for the run the latest match belongs
--                to, or { kind = nil, length = 0 } when the latest match is a draw or an
--                early leave; nil when there is no match
--   longestWin   { length, from, to }: the longest run of wins, from and to being the
--                endedAt of its first and last match; between runs of equal length the
--                earliest wins; nil when there is no win
--   longestLoss  the same for losses; nil when there is no loss
function Form.Streaks(matches)
	local streaks = {}
	local longest = {}
	local kind, length, from, to

	-- Closes the run in progress, keeping it when it beats the longest of its kind.
	local function close()
		if kind ~= nil then
			local best = longest[kind]
			if best == nil or length > best.length then
				longest[kind] = { length = length, from = from, to = to }
			end
		end
	end

	local sorted = ordered(matches)
	for _, match in ipairs(sorted) do
		local result = match.result
		if result == "win" or result == "loss" then
			if result == kind then
				length = length + 1
			else
				close()
				kind, length, from = result, 1, match.endedAt
			end
			to = match.endedAt
		else
			close()
			kind, length, from, to = nil, 0, nil, nil
		end
	end
	close()

	if #sorted > 0 then
		streaks.current = { kind = kind, length = length }
	end
	streaks.longestWin = longest.win
	streaks.longestLoss = longest.loss
	return streaks
end

-- The rolling winrate: a dense array aligned with the finished matches in time order,
-- each { endedAt, winrate }, where winrate is Stats.Summarize under settings over the last
-- window matches up to and including that one (fewer at the start of the list). winrate
-- is nil while none of those matches counts. An unusable window gives an empty array; a
-- fractional window is rounded down. The Trends tab draws it with window 20.
function Form.RollingWinrate(matches, window, settings)
	local rolling = {}
	window = count(window)
	if window == nil then
		return rolling
	end
	local sorted = ordered(matches)
	for i, match in ipairs(sorted) do
		local span = {}
		for j = math.max(1, i - window + 1), i do
			span[#span + 1] = sorted[j]
		end
		rolling[i] = { endedAt = match.endedAt, winrate = Stats.Summarize(span, settings).winrate }
	end
	return rolling
end
