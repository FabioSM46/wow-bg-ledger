-- Logic/Account.lua — the matches of one character or of the whole account (v0.4).
--
-- Pure layer: no WoW API, no frame, no global. The store is the one account-wide
-- BGLedgerDB of D9: matches are kept per character under db.chars["Name-Realm"] (or
-- db.chars["Name"] when the client reports no realm, issue #37).
--
-- Stored records are read, never modified and never copied: every array returned here is
-- new, but its elements are the stored match (or turn-in) tables themselves. The character
-- a record belongs to is therefore never written into the record; it travels next to it in
-- two forms, so a caller can use whichever survives what it does to the list:
--
--   keys   a dense array parallel to the records: keys[i] is the character of records[i].
--          It holds as long as the list is used as returned.
--   keyOf  a map from the record table itself to its character key: keyOf[record]. It
--          holds after the list is filtered or sorted (Query.Apply, Query.Sort), because
--          those return the same tables in a new order.
--
-- The records lists are plain dense arrays of stored records, so every statistic (Stats,
-- Query, Trends, Form, Records, ChartData) works on them unchanged.
--
-- The open match (char.open, the game in progress) is never part of any list: it is not a
-- finished game.
local _, ns = ...

local Account = {}
ns.Account = Account

-- The two scopes, in the order a switch cycles through them. The first is the default.
Account.SCOPES = { "character", "account" }

-- A real, finite number: not nil, not a string, not NaN, not infinite.
local function isNumber(value)
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

-- A sort key for a time field: the number, or +inf when it is missing, so a record with no
-- time sorts after every timed one.
local function timeKey(value)
	if isNumber(value) then
		return value
	end
	return math.huge
end

-- The character entries of the store, as a dense array of { key, char } sorted by key.
-- An entry whose key is not a non-empty string, or whose value is not a table, is skipped.
local function characterEntries(db)
	local entries = {}
	if type(db) ~= "table" or type(db.chars) ~= "table" then
		return entries
	end
	for key, char in pairs(db.chars) do
		if type(key) == "string" and key ~= "" and type(char) == "table" then
			entries[#entries + 1] = { key = key, char = char }
		end
	end
	table.sort(entries, function(a, b)
		return a.key < b.key
	end)
	return entries
end

-- The finished matches of one character entry, in stored order: a new dense array of the
-- stored tables. A non-table element, and the open match should it also sit in the list,
-- are skipped.
local function charMatches(char)
	local list = {}
	if type(char) ~= "table" or type(char.matches) ~= "table" then
		return list
	end
	local open = char.open
	for _, match in ipairs(char.matches) do
		if type(match) == "table" and not rawequal(match, open) then
			list[#list + 1] = match
		end
	end
	return list
end

-- The turn-ins of one character entry (issue #69), in stored order. A missing turnins
-- array reads as empty; a non-table element is skipped.
local function charTurnIns(char)
	local list = {}
	if type(char) ~= "table" or type(char.turnins) ~= "table" then
		return list
	end
	for _, turnin in ipairs(char.turnins) do
		if type(turnin) == "table" then
			list[#list + 1] = turnin
		end
	end
	return list
end

-- Gathers the records of every character into one time-ordered list. timeKeys(record)
-- returns the primary and secondary sort times. Ties keep the character order (by key)
-- and, within a character, the stored order.
-- Returns records, keys, keyOf (see the header).
local function gather(db, listOf, timeKeys)
	local entries = {}
	for charIndex, entry in ipairs(characterEntries(db)) do
		for index, record in ipairs(listOf(entry.char)) do
			local first, second = timeKeys(record)
			entries[#entries + 1] = {
				record = record,
				key = entry.key,
				first = first,
				second = second,
				charIndex = charIndex,
				index = index,
			}
		end
	end
	table.sort(entries, function(a, b)
		if a.first ~= b.first then
			return a.first < b.first
		end
		if a.second ~= b.second then
			return a.second < b.second
		end
		if a.charIndex ~= b.charIndex then
			return a.charIndex < b.charIndex
		end
		return a.index < b.index
	end)
	local records, keys, keyOf = {}, {}, {}
	for i, entry in ipairs(entries) do
		records[i] = entry.record
		keys[i] = entry.key
		keyOf[entry.record] = entry.key
	end
	return records, keys, keyOf
end

-- A match is dated like Form dates it: by endedAt, then startedAt.
local function matchTimes(match)
	return timeKey(match.endedAt), timeKey(match.startedAt)
end

-- A turn-in is dated by its at field.
local function turnInTimes(turnin)
	return timeKey(turnin.at), 0
end

-- Every finished match of every character.
--
-- Returns matches, keys, keyOf:
--   matches  a new dense array of the stored match tables, in time order (endedAt, then
--            startedAt; a match without a time comes last); ties keep the characters in key
--            order and each character's stored order
--   keys     a dense array parallel to matches: keys[i] is the character key of matches[i]
--   keyOf    a map { [match] = key } from each stored match table to its character key
-- All three are empty when db holds no character.
function Account.AllMatches(db)
	return gather(db, charMatches, matchTimes)
end

-- Every recorded mark turn-in (issue #69) of every character, shaped like AllMatches:
-- returns turnins, keys, keyOf, the turn-ins in time order (by at; one without a time
-- comes last). A character without a turnins array (a store older than schema v7) has
-- none.
function Account.AllTurnIns(db)
	return gather(db, charTurnIns, turnInTimes)
end

-- The characters of the store: a new dense array, sorted by key, of
--   { key = "Name-Realm", matches = <finished matches>, turnins = <turn-ins> }
-- A character with no match is listed with matches = 0. The counts are those AllMatches
-- and AllTurnIns return for that character.
function Account.Characters(db)
	local list = {}
	for _, entry in ipairs(characterEntries(db)) do
		list[#list + 1] = {
			key = entry.key,
			matches = #charMatches(entry.char),
			turnins = #charTurnIns(entry.char),
		}
	end
	return list
end

-- The matches a scope covers:
--   "account"    every character's matches, exactly as AllMatches returns them
--   "character"  the matches of charKey, in stored order; none when charKey is nil or
--                not in the store
-- Any other scope (nil included) reads as "character", the default.
--
-- Returns matches, keys, keyOf, shaped like AllMatches. The matches are always a new
-- array, never the stored list itself, so a caller cannot change the store through it.
function Account.Scope(db, scope, charKey)
	if scope == "account" then
		return Account.AllMatches(db)
	end
	local matches, keys, keyOf = {}, {}, {}
	if type(db) ~= "table" or type(db.chars) ~= "table" or type(charKey) ~= "string" or charKey == "" then
		return matches, keys, keyOf
	end
	matches = charMatches(db.chars[charKey])
	for i, match in ipairs(matches) do
		keys[i] = charKey
		keyOf[match] = charKey
	end
	return matches, keys, keyOf
end

-- The turn-ins a scope covers, as Scope does for matches:
--   "account"    every character's turn-ins, exactly as AllTurnIns returns them
--   "character"  the turn-ins of charKey, in stored order; none when charKey is nil or not
--                in the store, or when the character has no turnins array
-- Any other scope (nil included) reads as "character". The list is always a new array,
-- never the stored list itself.
function Account.ScopeTurnIns(db, scope, charKey)
	if scope == "account" then
		return (Account.AllTurnIns(db))
	end
	if type(db) ~= "table" or type(db.chars) ~= "table" or type(charKey) ~= "string" or charKey == "" then
		return {}
	end
	return charTurnIns(db.chars[charKey])
end
