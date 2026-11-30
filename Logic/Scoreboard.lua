-- Logic/Scoreboard.lua — which scoreboard row is the player's own, and its score line.
--
-- Pure layer: no WoW API, no frame, no global. The game integration (Game/Tracker.lua)
-- reads every row through whichever scoreboard API the client has and hands them here as
-- plain tables:
--
--   row = { name = <string?>, guid = <string?>, killingBlows, honorableKills, deaths,
--           honorGained = <number?> }
--   me  = { name = <string>, realm = <string?>, guid = <string?> }
--
-- The shape the WoW Forever client reports is not known yet (issue #39), so a row is
-- recognised in three ways, strongest first: the GUID, the exact name ("Name" or
-- "Name-Realm" with the player's realm), and the base name (the text before the first
-- "-", so "Name-AnyRealm" matches whatever the realm is spelled like).
local _, ns = ...

local Scoreboard = {}
ns.Scoreboard = Scoreboard

-- Methods from the strongest to the weakest: FindOwn prefers a row found by an earlier one.
Scoreboard.METHODS = { "guid", "name", "baseName" }

local RANK = {}
for i, method in ipairs(Scoreboard.METHODS) do
	RANK[method] = i
end

local function nonEmpty(value)
	if type(value) == "string" and value ~= "" then
		return value
	end
	return nil
end

-- The part of a scoreboard name before the first "-", or nil for anything but a
-- non-empty string. "Name-Realm" gives "Name"; a name without a realm is returned as is.
function Scoreboard.BaseName(name)
	name = nonEmpty(name)
	if name == nil then
		return nil
	end
	return nonEmpty(string.match(name, "^([^-]*)"))
end

-- Whether a GUID has the shape UnitGUID("player") reports on modern clients:
-- "Player-<server id>-<hex id>". Only two GUIDs of this shape are compared as conclusive.
function Scoreboard.IsPlayerGuid(guid)
	return type(guid) == "string" and string.find(guid, "^Player%-%d+%-%x+$") ~= nil
end

-- How a row matches the player: "guid", "name", "baseName", or nil when it does not.
-- Two equal GUIDs match. Two different GUIDs that both have the player GUID shape make the
-- row someone else's, whatever its name says; any other GUID difference (a hex "0x..."
-- value, an unknown format) proves nothing, and the names decide. A row whose name is not
-- a string matches only by GUID. Names compare case-sensitively.
function Scoreboard.Match(row, me)
	if type(row) ~= "table" or type(me) ~= "table" then
		return nil
	end
	local rowGuid, myGuid = nonEmpty(row.guid), nonEmpty(me.guid)
	if rowGuid ~= nil and myGuid ~= nil then
		if rowGuid == myGuid then
			return "guid"
		end
		if Scoreboard.IsPlayerGuid(rowGuid) and Scoreboard.IsPlayerGuid(myGuid) then
			return nil
		end
	end
	local name, myName = nonEmpty(row.name), nonEmpty(me.name)
	if name == nil or myName == nil then
		return nil
	end
	local realm = nonEmpty(me.realm)
	if name == myName or (realm ~= nil and name == myName .. "-" .. realm) then
		return "name"
	end
	if Scoreboard.BaseName(name) == Scoreboard.BaseName(myName) then
		return "baseName"
	end
	return nil
end

-- The index of the player's own row in a dense list of rows and the method that found it,
-- or nil. A row found by a stronger method wins over an earlier row found by a weaker one;
-- between rows found by GUID or exact name, the first wins. A base name is a guess: when
-- it is the best method and more than one row matches by it (two characters called the
-- same on different realms), the result is nil rather than someone else's score.
function Scoreboard.FindOwn(rows, me)
	if type(rows) ~= "table" then
		return nil
	end
	local bestIndex, bestMethod, ties
	for i, row in ipairs(rows) do
		local method = Scoreboard.Match(row, me)
		if method ~= nil then
			if bestMethod == nil or RANK[method] < RANK[bestMethod] then
				bestIndex, bestMethod, ties = i, method, 1
				if method == Scoreboard.METHODS[1] then
					break
				end
			elseif method == bestMethod then
				ties = ties + 1
			end
		end
	end
	if bestMethod == "baseName" and ties > 1 then
		return nil
	end
	return bestIndex, bestMethod
end

local function number(value)
	if type(value) == "number" and value == value then
		return value
	end
	return nil
end

-- The score line of a row as { killingBlows, honorableKills, deaths, honorGained }, or nil
-- unless the first three are numbers: a match is recorded without a scoreboard line, never
-- a half-read one. honorGained is the scoreboard's own Honor column for the row (D11); it
-- is carried only when it is a number and stays nil otherwise, never 0, and it does not
-- decide whether the row has a score line.
function Scoreboard.Score(row)
	if type(row) ~= "table" then
		return nil
	end
	local killingBlows, honorableKills, deaths =
		number(row.killingBlows), number(row.honorableKills), number(row.deaths)
	if killingBlows == nil or honorableKills == nil or deaths == nil then
		return nil
	end
	return {
		killingBlows = killingBlows,
		honorableKills = honorableKills,
		deaths = deaths,
		honorGained = number(row.honorGained),
	}
end

-- The scoreboard honor of row when it is a number and the row's base name is the player's,
-- or nil. It reads a second reader's row at the index the first reader found by GUID (the
-- legacy GetBattlefieldScore carries no GUID): the base-name check keeps a reader that
-- orders its rows differently from lending someone else's honor. Never 0 for "unknown".
function Scoreboard.HonorFromRow(row, me)
	if type(row) ~= "table" or type(me) ~= "table" then
		return nil
	end
	local base = Scoreboard.BaseName(row.name)
	if base == nil or base ~= Scoreboard.BaseName(me.name) then
		return nil
	end
	return number(row.honorGained)
end
