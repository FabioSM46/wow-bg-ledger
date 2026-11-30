-- Logic/Records.lua — the best single matches: longest, shortest, most honor and kills.
--
-- Pure layer: no WoW API, no frame, no global, and no date() or time() call. The caller
-- hands in the date formatter, so every function here is testable outside the game.
--
-- Matches are the records of Logic/Session.lua (map, startedAt, endedAt, duration, result,
-- honorBefore, honorAfter, score). They are read, never modified: a record holds a
-- reference to the match it comes from.
local _, ns = ...

local Records = {}
ns.Records = Records

-- Logic/Stats.lua owns the honor rule (D11); BGLedger.toc loads it before this file.
local Stats = assert(ns.Stats, "Logic/Stats.lua must be loaded before Logic/Records.lua")

-- The four results of D4: only a recorded game can hold a record.
local RESULTS = { win = true, loss = true, draw = true, left = true }

-- A real, finite number: not nil, not a string, not NaN, not infinite.
local function isNumber(value)
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

-- The time a match is dated by: startedAt, or endedAt when the start is unknown; nil
-- when neither is a number.
local function matchTime(match)
	if isNumber(match.startedAt) then
		return match.startedAt
	end
	if isNumber(match.endedAt) then
		return match.endedAt
	end
	return nil
end

-- True when candidate happened strictly before current. A match without a time is never
-- earlier than one with a time, and two matches with the same time (or none) keep the
-- list order: the one already held stays.
local function isEarlier(candidate, current)
	local a, b = matchTime(candidate), matchTime(current)
	if a == nil then
		return false
	end
	return b == nil or a < b
end

-- The value each record reads from a match, or nil when the match does not have it. A
-- missing value is skipped, never counted as 0.
local function duration(match)
	local value = match.duration
	if isNumber(value) and value > 0 then
		return value
	end
	return nil
end

local function scoreField(field)
	return function(match)
		local score = match.score
		if type(score) ~= "table" then
			return nil
		end
		local value = score[field]
		if isNumber(value) and value >= 0 then
			return value
		end
		return nil
	end
end

local function honor(match)
	local value = Stats.MatchHonor(match)
	if isNumber(value) then
		return value
	end
	return nil
end

-- Every record: its key, the value it reads, whether a bigger value wins, and whether an
-- early leave can hold it. The shortest match excludes early leaves, which would
-- otherwise always win it.
local RECORDS = {
	{ key = "longest", read = duration, bigger = true, label = "Longest match" },
	{ key = "shortest", read = duration, bigger = false, skipLeft = true, label = "Shortest match" },
	{ key = "mostHonor", read = honor, bigger = true, label = "Most honor" },
	{ key = "mostHonorableKills", read = scoreField("honorableKills"), bigger = true, label = "Most honorable kills" },
	{ key = "mostKillingBlows", read = scoreField("killingBlows"), bigger = true, label = "Most killing blows" },
}

-- The records over a list of matches.
--
-- Returns { longest, shortest, mostHonor, mostHonorableKills, mostKillingBlows }, each
-- { match = <the match record>, value = <number> }, or nil when no match has that value.
--   longest, shortest   match.duration in seconds (a positive number); the shortest
--                       excludes early leaves (result == "left")
--   mostHonor           Stats.MatchHonor (D11): the scoreboard honor, or the currency
--                       difference as the fallback
--   mostHonorableKills  match.score.honorableKills
--   mostKillingBlows    match.score.killingBlows
-- Only matches with one of the four results count. On a tie the earliest match keeps the
-- record (by startedAt, or endedAt; list order when the times are equal or unknown).
function Records.Compute(matches)
	local records = {}
	if type(matches) ~= "table" then
		return records
	end
	for _, match in ipairs(matches) do
		if type(match) == "table" and RESULTS[match.result] then
			for _, spec in ipairs(RECORDS) do
				local value = not (spec.skipLeft and match.result == "left") and spec.read(match)
				if value then
					local current = records[spec.key]
					local better
					if current == nil then
						better = true
					elseif value == current.value then
						better = isEarlier(match, current.match)
					elseif spec.bigger then
						better = value > current.value
					else
						better = value < current.value
					end
					if better then
						records[spec.key] = { match = match, value = value }
					end
				end
			end
		end
	end
	return records
end

-- An exact count as text: whole numbers without a decimal point, others with one decimal.
local function exact(value)
	if value == math.floor(value) then
		return string.format("%d", value)
	end
	return string.format("%.1f", value)
end

-- A duration in whole seconds as text: "1h 02m 03s", "25m 14s" or "45s".
local function clock(seconds)
	seconds = math.floor(seconds + 0.5)
	local hours = math.floor(seconds / 3600)
	local minutes = math.floor((seconds % 3600) / 60)
	local secs = seconds % 60
	if hours > 0 then
		return string.format("%dh %02dm %02ds", hours, minutes, secs)
	end
	if minutes > 0 then
		return string.format("%dm %02ds", minutes, secs)
	end
	return string.format("%ds", secs)
end

-- The text of one record's value.
local function valueText(spec, value)
	if spec.read == duration then
		return clock(value)
	end
	return exact(value)
end

-- The label lines of a Records.Compute result, one plain string per record that exists,
-- in a fixed order (longest, shortest, most honor, most honorable kills, most killing
-- blows): "<label>: <value> - <map>, <date>". The view applies the colour.
--
-- formatDate(timestamp) turns the match's time (startedAt, or endedAt) into text; the
-- caller passes it (for example a wrapper of date()), so this module reads no clock. The
-- date is left out when formatDate is not a function, the match has no time, or the
-- formatter does not return a string. A match without a map name shows "Unknown map".
-- Returns an empty array when there is no record.
function Records.Lines(records, formatDate)
	local lines = {}
	if type(records) ~= "table" then
		return lines
	end
	for _, spec in ipairs(RECORDS) do
		local record = records[spec.key]
		if type(record) == "table" and type(record.match) == "table" and isNumber(record.value) then
			local match = record.match
			local map = type(match.map) == "string" and match.map or "Unknown map"
			local where = map
			local at = matchTime(match)
			if at ~= nil and type(formatDate) == "function" then
				local dateText = formatDate(at)
				if type(dateText) == "string" then
					where = where .. ", " .. dateText
				end
			end
			lines[#lines + 1] = spec.label .. ": " .. valueText(spec, record.value) .. " - " .. where
		end
	end
	return lines
end
