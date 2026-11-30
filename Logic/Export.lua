-- Logic/Export.lua — the match history as CSV or JSON text, for use outside the game.
--
-- Pure layer: no WoW API, no frame, no global, no date() or time() call. The caller hands
-- in the records, the character key of each one (Account.Scope / Account.ScopeTurnIns
-- keyOf maps), and the values only the game knows: the time formatter, the schema version
-- and the current time. Every number the CSV shows comes from the existing pure rules
-- (Stats.MatchHonor, Result.Marks), never recomputed here. The JSON carries the raw
-- stored fields, not derived values.
--
-- Neither function modifies its input.
local _, ns = ...

local Export = {}
ns.Export = Export

local Result = assert(ns.Result, "Logic/Result.lua must be loaded before Logic/Export.lua")
local Stats = assert(ns.Stats, "Logic/Stats.lua must be loaded before Logic/Export.lua")
local Reputation = assert(ns.Reputation, "Logic/Reputation.lua must be loaded before Logic/Export.lua")

-- The CSV columns, in order (issue #91).
Export.CSV_COLUMNS = {
	"character",
	"ended",
	"map",
	"faction",
	"result",
	"duration",
	"honor",
	"honor_scoreboard",
	"honor_before",
	"honor_after",
	"killing_blows",
	"honorable_kills",
	"deaths",
	"marks",
	"reputation_faction",
	"reputation_gain",
}

-- A real, finite number: not nil, not a string, not NaN, not infinite.
local function finite(value)
	if type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge then
		return value
	end
	return nil
end

-- A finite number as text: an integer without a decimal point ("%.0f" holds any size,
-- where "%d" would overflow a 32-bit long on some clients), anything else with the 14
-- significant digits Lua's tostring uses. -0 is written as 0.
local function formatNumber(value)
	if value == 0 then
		return "0"
	end
	if value == math.floor(value) then
		return string.format("%.0f", value)
	end
	return string.format("%.14g", value)
end

---------------------------------------------------------------------------------------
-- CSV
---------------------------------------------------------------------------------------

-- A field per RFC 4180: quoted, with inner quotes doubled, only when it holds a comma, a
-- double quote, CR or LF.
local function csvField(text)
	if string.find(text, '[,"\r\n]') then
		return '"' .. string.gsub(text, '"', '""') .. '"'
	end
	return text
end

-- A numeric cell: the number as text, or "" when it is missing or not a finite number.
local function numberCell(value)
	value = finite(value)
	if value == nil then
		return ""
	end
	return formatNumber(value)
end

-- A text cell: a string as is, a finite number as text, anything else "".
local function textCell(value)
	if type(value) == "string" then
		return value
	end
	return numberCell(value)
end

-- The battleground faction of a match and its reputation gain, from match.reputation:
-- the faction of the match's map and side (Reputation.FactionFor) when the table holds
-- it, otherwise the table's only faction ID. Both nil when the table is absent, empty, or
-- holds several factions none of which is the match's own: guessing one of them could
-- export another faction's numbers.
local function reputationOf(match)
	local reputation = match.reputation
	if type(reputation) ~= "table" then
		return nil, nil
	end
	local id = Reputation.FactionFor(match.map, match.faction)
	if id == nil or reputation[id] == nil then
		local count = 0
		id = nil
		for key in pairs(reputation) do
			if finite(key) ~= nil then
				id = key
				count = count + 1
			end
		end
		if count ~= 1 then
			return nil, nil
		end
	end
	return id, reputation[id]
end

-- The ended cell: opts.formatTime(endedAt or startedAt), or the raw epoch seconds without
-- a formatter. "" when the match has no time or the formatter returns nothing usable.
local function endedCell(match, formatTime)
	local at = finite(match.endedAt) or finite(match.startedAt)
	if at == nil then
		return ""
	end
	if type(formatTime) == "function" then
		return textCell(formatTime(at))
	end
	return formatNumber(at)
end

local function csvRow(match, character, opts)
	local score = type(match.score) == "table" and match.score or {}
	local duration = finite(match.duration)
	if duration ~= nil then
		duration = math.floor(duration)
	end
	local factionId, gain = reputationOf(match)
	local cells = {
		textCell(character),
		endedCell(match, opts.formatTime),
		textCell(match.map),
		textCell(match.faction),
		textCell(match.result),
		numberCell(duration),
		numberCell(Stats.MatchHonor(match)),
		numberCell(score.honorGained),
		numberCell(match.honorBefore),
		numberCell(match.honorAfter),
		numberCell(score.killingBlows),
		numberCell(score.honorableKills),
		numberCell(score.deaths),
		numberCell(Result.Marks(match.result, opts.marks)),
		numberCell(factionId),
		numberCell(gain),
	}
	for i, cell in ipairs(cells) do
		cells[i] = csvField(cell)
	end
	return table.concat(cells, ",")
end

-- The matches as CSV: a header line (Export.CSV_COLUMNS), then one line per match in the
-- given order, lines separated by "\n" with no trailing newline. The separator is a comma.
--
--   matches  a dense array of match records (Logic/Session.lua); an entry that is not a
--            table is skipped
--   keyOf    { [match] = characterKey } (Account.Scope); a match without one has an empty
--            character
--   opts     { formatTime = function(epochSeconds) -> string, marks = settings.marks }
--            both optional: without formatTime, ended is the raw epoch seconds; marks
--            follow Result.Marks
-- A missing or non-numeric value is an empty field, never 0.
function Export.Csv(matches, keyOf, opts)
	if type(keyOf) ~= "table" then
		keyOf = {}
	end
	if type(opts) ~= "table" then
		opts = {}
	end
	local lines = { table.concat(Export.CSV_COLUMNS, ",") }
	if type(matches) == "table" then
		for _, match in ipairs(matches) do
			if type(match) == "table" then
				lines[#lines + 1] = csvRow(match, keyOf[match], opts)
			end
		end
	end
	return table.concat(lines, "\n")
end

---------------------------------------------------------------------------------------
-- JSON
---------------------------------------------------------------------------------------

-- A string per RFC 8259: quote and backslash escaped, every control character (0-31) as
-- \uXXXX. Other bytes pass through, so UTF-8 text stays as it is.
local function jsonString(text)
	local escaped = string.gsub(text, '[%z\1-\31"\\]', function(char)
		if char == '"' then
			return '\\"'
		elseif char == "\\" then
			return "\\\\"
		end
		return string.format("\\u%04x", string.byte(char))
	end)
	return '"' .. escaped .. '"'
end

-- The number of entries of a table that is a dense array 1..n, or nil when it is not one
-- (any other key, or a hole). An empty table counts as an array of 0.
local function arrayLength(value)
	local count = 0
	for _ in pairs(value) do
		count = count + 1
	end
	for i = 1, count do
		if value[i] == nil then
			return nil
		end
	end
	return count
end

-- An object key as text: a string as is, a finite number as formatNumber writes it.
-- Any other key (boolean, table, NaN) has no JSON form and is left out.
local function keyText(key)
	if type(key) == "string" then
		return key
	end
	key = finite(key)
	if key ~= nil then
		return formatNumber(key)
	end
	return nil
end

local encode

local function encodeObject(value, hints, visiting)
	local entries = {}
	for key, item in pairs(value) do
		local text = keyText(key)
		if text ~= nil then
			entries[#entries + 1] = { text = text, item = item }
		end
	end
	table.sort(entries, function(a, b)
		return a.text < b.text
	end)
	local parts = {}
	for _, entry in ipairs(entries) do
		local encoded = encode(entry.item, hints, visiting)
		if encoded ~= nil then
			parts[#parts + 1] = jsonString(entry.text) .. ":" .. encoded
		end
	end
	return "{" .. table.concat(parts, ",") .. "}"
end

local function encodeArray(value, length, hints, visiting)
	local parts = {}
	for i = 1, length do
		parts[i] = encode(value[i], hints, visiting) or "null"
	end
	return "[" .. table.concat(parts, ",") .. "]"
end

-- The JSON text of a value, or nil for one JSON cannot hold (a function, userdata,
-- thread): an object leaves such an entry out, an array writes null.
--
-- hints[table] forces the form of a table: "array" (written even when empty) or "object"
-- (written with string keys even when its keys are 1..n). A table without a hint is an
-- array when it is a non-empty dense 1..n table, an object otherwise. A table met again
-- inside itself (a cycle) is written as null.
encode = function(value, hints, visiting)
	local kind = type(value)
	if kind == "nil" then
		return "null"
	elseif kind == "boolean" then
		return value and "true" or "false"
	elseif kind == "number" then
		if finite(value) == nil then
			return "null"
		end
		return formatNumber(value)
	elseif kind == "string" then
		return jsonString(value)
	elseif kind ~= "table" then
		return nil
	end

	if visiting[value] then
		return "null"
	end
	visiting[value] = true
	local text
	local hint = hints[value]
	if hint == "object" then
		text = encodeObject(value, hints, visiting)
	else
		local length = arrayLength(value)
		if length ~= nil and (length > 0 or hint == "array") then
			text = encodeArray(value, length, hints, visiting)
		else
			text = encodeObject(value, hints, visiting)
		end
	end
	visiting[value] = nil
	return text
end

-- The integer-keyed tables of each record, written as objects even when their keys
-- happen to be 1..n.
local MATCH_OBJECT_FIELDS = { "reputation", "reputationBefore" }
local TURNIN_OBJECT_FIELDS = { "marks", "reputation" }

local function hintFields(record, fields, hints)
	for _, field in ipairs(fields) do
		if type(record[field]) == "table" then
			hints[record[field]] = "object"
		end
	end
end

-- Adds every record of list to characters[key][listName], in the given order. A record
-- that is not a table, or whose key is not a non-empty string, is left out.
local function group(characters, hints, list, keyOf, listName, objectFields)
	if type(list) ~= "table" then
		return
	end
	if type(keyOf) ~= "table" then
		keyOf = {}
	end
	for _, record in ipairs(list) do
		local key = type(record) == "table" and keyOf[record] or nil
		if type(key) == "string" and key ~= "" then
			local entry = characters[key]
			if entry == nil then
				entry = { matches = {}, turnins = {} }
				hints[entry.matches] = "array"
				hints[entry.turnins] = "array"
				characters[key] = entry
			end
			local records = entry[listName]
			records[#records + 1] = record
			hintFields(record, objectFields, hints)
		end
	end
end

-- The history as one JSON document:
--   { "addon": "BGLedger", "schemaVersion": n, "exportedAt": n,
--     "characters": { "<key>": { "matches": [...], "turnins": [...] } } }
--
--   matches, keyOf          match records and their character keys (Account.Scope)
--   turnins, turninKeyOf    turn-in records and their keys (Account.ScopeTurnIns)
--   opts                    { schemaVersion = Schema.VERSION, now = <epoch seconds> };
--                           either one missing is written as null
-- Each record carries its raw stored fields, in the given order per character; its
-- integer-keyed tables (reputation, reputationBefore, turn-in marks) are objects with
-- string keys. A record without a character key is left out. Object keys are sorted, so
-- the same input always gives the same text; NaN and infinities are written as null.
function Export.Json(matches, keyOf, turnins, turninKeyOf, opts)
	if type(opts) ~= "table" then
		opts = {}
	end
	local hints, characters = {}, {}
	hints[characters] = "object"
	group(characters, hints, matches, keyOf, "matches", MATCH_OBJECT_FIELDS)
	group(characters, hints, turnins, turninKeyOf, "turnins", TURNIN_OBJECT_FIELDS)
	-- The keys in sorted order, like every other object; an unknown schemaVersion or
	-- exportedAt stays in the document as null.
	local parts = {
		'"addon":' .. jsonString("BGLedger"),
		'"characters":' .. encode(characters, hints, {}),
		'"exportedAt":' .. encode(finite(opts.now), hints, {}),
		'"schemaVersion":' .. encode(finite(opts.schemaVersion), hints, {}),
	}
	return "{" .. table.concat(parts, ",") .. "}"
end

-- The encoder, for specs and for the views that might need it: Export.EncodeJson(value)
-- returns the JSON text of a plain Lua value under the rules of encode above.
function Export.EncodeJson(value)
	return encode(value, {}, {}) or "null"
end
