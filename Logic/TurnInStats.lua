-- Logic/TurnInStats.lua — totals of mark turn-ins: marks spent, honor and reputation.
--
-- Pure layer: no WoW API, no frame, no global, and no date() or time() call. The caller
-- reads the clock and hands it in, so every function here is testable outside the game.
--
-- A turn-in is the record the game integration writes when a mark quest is turned in:
--   { at, questId, marks = { [itemId] = n }, honor, reputation = { [factionId] = n } }
-- at is a timestamp, marks the marks handed in by item ID, honor the honor the quest gave
-- and reputation the reputation it gave by faction ID. Any field can be missing: such a
-- record is still counted, and the missing field adds nothing. Records are read, never
-- modified.
local _, ns = ...

local TurnInStats = {}
ns.TurnInStats = TurnInStats

-- Logic/Stats.lua owns the start of a day and of a week; BGLedger.toc loads it first.
local Stats = assert(ns.Stats, "Logic/Stats.lua must be loaded before Logic/TurnInStats.lua")

-- A real number: not nil, not a string, not NaN.
local function isNumber(value)
	return type(value) == "number" and value == value
end

-- A usable key of a marks or reputation table: an item or faction ID.
local function isId(key)
	return isNumber(key) or (type(key) == "string" and key ~= "")
end

-- Adds every numeric value of source into totals, by key. A non-table source adds nothing.
local function addInto(totals, source)
	if type(source) ~= "table" then
		return
	end
	for id, n in pairs(source) do
		if isId(id) and isNumber(n) then
			totals[id] = (totals[id] or 0) + n
		end
	end
end

-- Whether a turn-in falls in [from, to). A nil bound leaves that side open. With both
-- bounds open every record falls in, one without a time too; with a bound, a record
-- without a numeric time cannot be placed and falls out.
local function inRange(turnin, from, to)
	if from == nil and to == nil then
		return true
	end
	local at = turnin.at
	if not isNumber(at) then
		return false
	end
	return (from == nil or at >= from) and (to == nil or at < to)
end

-- Summarizes the turn-ins whose time falls in [from, to); nil from or to means unbounded.
--
-- Returns { count, marks, honor, reputation }:
--   count       the turn-ins in the range (entries that are not tables are skipped)
--   marks       { [itemId] = n }, the marks handed in by item ID
--   honor       the sum of the numeric honor values; nil when no turn-in has one
--   reputation  { [factionId] = n }, the reputation gained by faction ID
function TurnInStats.Summarize(turnins, from, to)
	local summary = { count = 0, marks = {}, reputation = {} }
	if type(turnins) ~= "table" then
		return summary
	end
	for _, turnin in ipairs(turnins) do
		if type(turnin) == "table" and inRange(turnin, from, to) then
			summary.count = summary.count + 1
			addInto(summary.marks, turnin.marks)
			addInto(summary.reputation, turnin.reputation)
			if isNumber(turnin.honor) then
				summary.honor = (summary.honor or 0) + turnin.honor
			end
		end
	end
	return summary
end

-- The summaries of today, this week and all time.
--
-- dateTable is the local calendar view of now, as date("*t", now) returns it (see
-- Stats.PeriodBounds). Returns { today, week, all }: today and week run from their start
-- to the open end, as the other period summaries do; both are nil when the period bounds
-- cannot be computed, while all is always there.
function TurnInStats.Periods(turnins, now, dateTable)
	local periods = { all = TurnInStats.Summarize(turnins, nil, nil) }
	local bounds = Stats.PeriodBounds(now, dateTable)
	if bounds ~= nil then
		periods.today = TurnInStats.Summarize(turnins, bounds.today, nil)
		periods.week = TurnInStats.Summarize(turnins, bounds.week, nil)
	end
	return periods
end

-- The marks spent in a marks table (a summary's marks): the sum of its numeric values, 0
-- when it holds none. Entries without a usable ID or a numeric value are skipped.
function TurnInStats.MarkTotal(marks)
	local total = 0
	if type(marks) ~= "table" then
		return total
	end
	for id, n in pairs(marks) do
		if isId(id) and isNumber(n) then
			total = total + n
		end
	end
	return total
end

-- The display rows of an { [id] = n } table, named from names (a missing name shows as
-- prefix .. " " .. id), keyed by key: a dense array sorted by value descending, then by
-- name, then by ID.
local function namedLines(map, names, prefix, key)
	local rows = {}
	if type(map) ~= "table" then
		return rows
	end
	if type(names) ~= "table" then
		names = {}
	end
	for id, value in pairs(map) do
		if isId(id) and isNumber(value) then
			local name = names[id]
			if type(name) ~= "string" or name == "" then
				name = prefix .. " " .. tostring(id)
			end
			rows[#rows + 1] = { [key] = id, name = name, value = value }
		end
	end
	table.sort(rows, function(a, b)
		if a.value ~= b.value then
			return a.value > b.value
		end
		if a.name ~= b.name then
			return a.name < b.name
		end
		return tostring(a[key]) < tostring(b[key])
	end)
	return rows
end

-- The display rows of a reputation table (a summary's reputation).
--
-- names maps a faction ID to its name; the caller reads the names from the game, this
-- layer does not. A faction without a string name shows as "Faction <id>".
-- Returns a dense array of { factionId, name, value }, sorted by value descending, then by
-- name, then by faction ID. Entries without a usable ID or a numeric value are skipped.
function TurnInStats.FactionLines(reputation, names)
	return namedLines(reputation, names, "Faction", "factionId")
end

-- The display rows of a marks table (a summary's marks), as FactionLines does for
-- reputation: names maps an item ID to its name, read by the game layer; a mark without a
-- string name shows as "Mark <id>". Returns a dense array of { itemId, name, value }, in
-- the same order.
function TurnInStats.MarkLines(marks, names)
	return namedLines(marks, names, "Mark", "itemId")
end
