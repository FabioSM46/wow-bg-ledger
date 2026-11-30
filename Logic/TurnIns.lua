-- Logic/TurnIns.lua — turns two readings of the game around a quest turn-in into a record.
--
-- Pure layer: no WoW API, no frame, no global. Game/TurnIns.lua reads the game (the marks
-- in the bags, the honor, the battleground reputations) before and after a quest turn-in
-- and hands both readings here; this file decides whether the turn-in spent battleground
-- marks and what it gave. Logic/TurnInStats.lua sums the records it builds.
--
-- A reading (snapshot) is:
--   { marks = { [itemId] = count }, honor = <number>, reputation = { [factionId] = value } }
-- Any field can be missing, and any value nil: the game could not report it.
--
-- A record is (issue #69):
--   { at, questId, marks = { [itemId] = spent }, honor = <delta or nil>,
--     reputation = { [factionId] = delta } }
-- Every value is a difference between the two readings, never an assumed reward: an
-- unreadable value stays nil (or absent from its table), never 0.
local _, ns = ...

local TurnIns = {}
ns.TurnIns = TurnIns

-- Logic/Reputation.lua owns the battleground factions; BGLedger.toc loads it first.
local Reputation = assert(ns.Reputation, "Logic/Reputation.lua must be loaded before Logic/TurnIns.lua")

-- The battleground mark items, verified in the WoW Forever client (issues #68 and #76):
-- Alterac Valley, Warsong Gulch and Arathi Basin Mark of Honor. They are bag items; no
-- Darkspear Islands mark exists on this client.
TurnIns.MARK_ITEM_IDS = { 20560, 20558, 20559 }

-- A real, finite number: not nil, not a string, not NaN, not infinite.
local function number(value)
	if type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge then
		return value
	end
	return nil
end

local function field(snapshot, key)
	if type(snapshot) ~= "table" or type(snapshot[key]) ~= "table" then
		return {}
	end
	return snapshot[key]
end

-- The battleground faction IDs whose reputation a turn-in can raise: both sides of every
-- map of Reputation.FACTION_BY_MAP, sorted. A faction the character cannot see reads as
-- nil in the game and records nothing.
function TurnIns.FactionIds()
	local ids, seen = {}, {}
	for _, byFaction in pairs(Reputation.FACTION_BY_MAP) do
		for _, id in pairs(byFaction) do
			if not seen[id] then
				seen[id] = true
				ids[#ids + 1] = id
			end
		end
	end
	table.sort(ids)
	return ids
end

-- The record of a turn-in, or nil when it spent no battleground mark (an ordinary quest,
-- or mark counts the game could not read on either side).
--
--   marks       { [itemId] = before - after } for every mark item whose count is a number
--               in both readings and dropped
--   honor       after.honor - before.honor when both are numbers and it is not negative
--               (0 is a real reading at the honor cap), else nil
--   reputation  { [factionId] = after - before } for every faction read in both readings
--               whose value rose; a faction read only once, unchanged or lower is left out.
--               The values are reputation totals (Tracker.ReadReputation: 40653 in
--               21000-42000 at Honored), so crossing a standing is still a plain difference
--   questId     the quest the game reported, or nil when it is not a positive number
--   at          the time the caller hands in, or nil when it is not a number
-- The readings are read, never modified.
function TurnIns.Build(before, after, questId, at)
	local marks, spent = {}, false
	local marksBefore, marksAfter = field(before, "marks"), field(after, "marks")
	for id, count in pairs(marksBefore) do
		count = number(count)
		local left = number(marksAfter[id])
		if count ~= nil and left ~= nil and left < count then
			marks[id] = count - left
			spent = true
		end
	end
	if not spent then
		return nil
	end

	local honor
	local honorBefore = type(before) == "table" and number(before.honor) or nil
	local honorAfter = type(after) == "table" and number(after.honor) or nil
	-- A turn-in never takes honor: a drop means honor was spent between the readings, and
	-- the reward is then unknown (nil), never a negative gain.
	if honorBefore ~= nil and honorAfter ~= nil and honorAfter >= honorBefore then
		honor = honorAfter - honorBefore
	end

	local reputation = {}
	local repAfter = field(after, "reputation")
	for id, value in pairs(field(before, "reputation")) do
		local delta = Reputation.Delta(value, repAfter[id])
		-- Only a gain: a turn-in never lowers a reputation, so a drop is something else.
		if delta ~= nil and delta > 0 then
			reputation[id] = delta
		end
	end

	questId = number(questId)
	if questId ~= nil and questId <= 0 then
		questId = nil
	end
	return {
		at = number(at),
		questId = questId,
		marks = marks,
		honor = honor,
		reputation = reputation,
	}
end
