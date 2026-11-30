-- Logic/Reputation.lua — which reputation a battleground gives, and how much a match gave.
--
-- Pure layer: no WoW API, no frame, no global. The game integration (Game/Tracker.lua)
-- reads the reputation values (Tracker.ReadReputation) and hands plain numbers to these
-- functions and to Logic/Session.lua, which stores them with the match.
local _, ns = ...

local Reputation = {}
ns.Reputation = Reputation

-- The faction each battleground gives reputation with, per player faction (verified in
-- game with /bgl debug dump, issue #76). Keyed by the map name the game reports for the
-- battleground (match.map). A map outside this table records no reputation.
Reputation.FACTION_BY_MAP = {
	["Alterac Valley"] = { Alliance = 730, Horde = 729 }, -- Stormpike Guard / Frostwolf Clan
	["Warsong Gulch"] = { Alliance = 890, Horde = 889 }, -- Silverwing Sentinels / Warsong Outriders
	["Arathi Basin"] = { Alliance = 509, Horde = 510 }, -- The League of Arathor / The Defilers
}

local function number(value)
	-- value == value rejects NaN.
	if type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge then
		return value
	end
	return nil
end

-- The faction ID a match on map gives reputation with for a player of faction
-- ("Alliance" or "Horde"), or nil for an unknown map or faction.
function Reputation.FactionFor(map, faction)
	if type(map) ~= "string" or type(faction) ~= "string" then
		return nil
	end
	local byFaction = Reputation.FACTION_BY_MAP[map]
	if byFaction == nil then
		return nil
	end
	return byFaction[faction]
end

-- The value of a reading: a number, or a Tracker.ReadReputation table's value.
local function value(reading)
	if type(reading) == "table" then
		return number(reading.value)
	end
	return number(reading)
end

-- The reputation gained between two readings of the same faction: after - before.
-- Each reading is a number or a Tracker.ReadReputation table. nil when either is missing
-- or not a finite number: an unknown reading is never a gain of 0.
function Reputation.Delta(before, after)
	before, after = value(before), value(after)
	if before == nil or after == nil then
		return nil
	end
	return after - before
end
