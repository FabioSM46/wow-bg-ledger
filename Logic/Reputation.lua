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

-- The battleground maps in the order DefaultFaction prefers them on a tie: Alterac Valley,
-- the default reputation goal, first.
Reputation.MAPS = { "Alterac Valley", "Warsong Gulch", "Arathi Basin" }

-- True when id is the faction of a battleground of Reputation.FACTION_BY_MAP, either side.
function Reputation.IsBattlegroundFaction(id)
	for _, byFaction in pairs(Reputation.FACTION_BY_MAP) do
		for _, factionId in pairs(byFaction) do
			if factionId == id then
				return true
			end
		end
	end
	return false
end

-- The reputation goal when settings.goals.faction is nil (issue #80): of the battleground
-- factions of side ("Alliance" or "Horde"), the one with the most reputation recorded over
-- matches (the sum of match.reputation), else Alterac Valley's. A tie keeps the earlier map
-- of Reputation.MAPS. nil when side is not a faction of Reputation.FACTION_BY_MAP. matches
-- are read, never modified; a match or a gain that is not usable is skipped.
function Reputation.DefaultFaction(matches, side)
	local fallback = Reputation.FactionFor(Reputation.MAPS[1], side)
	if fallback == nil then
		return nil
	end
	local totals = {}
	if type(matches) == "table" then
		for _, match in ipairs(matches) do
			local gains = type(match) == "table" and match.reputation or nil
			if type(gains) == "table" then
				for id, gain in pairs(gains) do
					gain = number(gain)
					if gain ~= nil then
						totals[id] = (totals[id] or 0) + gain
					end
				end
			end
		end
	end
	local best, bestTotal = fallback, 0
	for _, map in ipairs(Reputation.MAPS) do
		local id = Reputation.FactionFor(map, side)
		local total = id and totals[id] or nil
		if total ~= nil and total > bestTotal then
			best, bestTotal = id, total
		end
	end
	return best
end
