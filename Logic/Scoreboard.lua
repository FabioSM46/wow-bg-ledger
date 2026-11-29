-- Logic/Scoreboard.lua — which scoreboard row is the player's own, and its score line.
--
-- Pure layer: no WoW API, no frame, no global. The game integration (Game/Tracker.lua)
-- reads every row through whichever scoreboard API the client has and hands them here as
-- plain tables:
--
--   row = { name = <string?>, guid = <string?>, killingBlows, honorableKills, deaths }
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

-- How a row matches the player: "guid", "name", "baseName", or nil when it does not.
-- When both GUIDs are known and differ the row is someone else's, whatever its name says.
-- A row whose name is not a string matches only by GUID. Names compare case-sensitively.
function Scoreboard.Match(row, me)
	if type(row) ~= "table" or type(me) ~= "table" then
		return nil
	end
	local rowGuid, myGuid = nonEmpty(row.guid), nonEmpty(me.guid)
	if rowGuid ~= nil and myGuid ~= nil then
		if rowGuid == myGuid then
			return "guid"
		end
		return nil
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
-- between rows found the same way, the first wins.
function Scoreboard.FindOwn(rows, me)
	if type(rows) ~= "table" then
		return nil
	end
	local bestIndex, bestMethod
	for i, row in ipairs(rows) do
		local method = Scoreboard.Match(row, me)
		if method ~= nil and (bestMethod == nil or RANK[method] < RANK[bestMethod]) then
			bestIndex, bestMethod = i, method
			if method == Scoreboard.METHODS[1] then
				break
			end
		end
	end
	return bestIndex, bestMethod
end

local function number(value)
	if type(value) == "number" and value == value then
		return value
	end
	return nil
end

-- The score line of a row as { killingBlows, honorableKills, deaths }, or nil unless all
-- three are numbers: a match is recorded without a scoreboard line, never a half-read one.
function Scoreboard.Score(row)
	if type(row) ~= "table" then
		return nil
	end
	local killingBlows, honorableKills, deaths =
		number(row.killingBlows), number(row.honorableKills), number(row.deaths)
	if killingBlows == nil or honorableKills == nil or deaths == nil then
		return nil
	end
	return { killingBlows = killingBlows, honorableKills = honorableKills, deaths = deaths }
end
