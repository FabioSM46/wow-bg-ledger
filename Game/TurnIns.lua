-- Game/TurnIns.lua — records every battleground mark turn-in: marks, honor, reputation.
--
-- Game integration layer: it reads the game before and after a quest turn-in (the marks in
-- the bags, the honor, the battleground reputations), hands both readings to
-- Logic/TurnIns.lua, which decides whether marks were spent and builds the record, and
-- appends the record to the character's turnins (issue #69).
--
-- The order of the events, verified on WoW Forever with one turn-in of "Remember Alterac
-- Valley!" (issue #76):
--   1. QUEST_COMPLETE            the turn-in window is open; nothing has changed yet
--   2. CURRENCY_DISPLAY_UPDATE   the honor reward, before the turn-in event
--   3. QUEST_TURNED_IN (questId) the marks are already gone from the bags
--   4. CHAT_MSG_COMBAT_FACTION_CHANGE, UPDATE_FACTION   the reputation reward, after it
-- So the reading before is taken on QUEST_COMPLETE, and the reading after TURN_IN_SETTLE
-- seconds after QUEST_TURNED_IN (a C_Timer, no OnUpdate), or at once when the next turn-in
-- starts first. Game/Tracker.lua stops settling the last match on the same QUEST_COMPLETE,
-- so the reward never reaches a match record.
local _, ns = ...

local GameTurnIns = {}
ns.GameTurnIns = GameTurnIns

local TurnIns = assert(ns.TurnIns, "Logic/TurnIns.lua must be loaded before Game/TurnIns.lua")
local Schema = assert(ns.Schema, "Logic/Schema.lua must be loaded before Game/TurnIns.lua")
local Debug = assert(ns.Debug, "Game/Debug.lua must be loaded before Game/TurnIns.lua")
local Tracker = assert(ns.Tracker, "Game/Tracker.lua must be loaded before Game/TurnIns.lua")

-- Seconds after QUEST_TURNED_IN when the reading after is taken: the reputation reward
-- arrives just after the event.
GameTurnIns.TURN_IN_SETTLE = 2

-- Seconds a reading before stays usable: a turn-in window left open longer than this (or
-- closed without turning in) records nothing, rather than a reward read against stale
-- values.
GameTurnIns.BEFORE_MAX_AGE = 300

local function safe(fn, ...)
	if type(fn) ~= "function" then
		return nil
	end
	local function results(ok, ...)
		if not ok then
			return nil
		end
		return ...
	end
	return results(pcall(fn, ...))
end

local function number(value)
	if type(value) == "number" and value == value then
		return value
	end
	return nil
end

local function log(text)
	Debug.Log("turn-in: " .. text)
end

local function now()
	return number(safe(time))
end

-- Schedules fn after seconds. Returns false when the client has no C_Timer.After.
local function after(seconds, fn)
	local timer = C_Timer
	if type(timer) == "table" and type(timer.After) == "function" then
		return (pcall(timer.After, seconds, fn))
	end
	return false
end

-- The store of the current character (its turnins list ensured), or nil while the saved
-- data is unusable or the game cannot name the character yet.
local function charStore()
	if ns.db == nil then
		return nil
	end
	local key = ns.CurrentCharKey()
	if key == nil then
		return nil
	end
	local store = Schema.EnsureChar(ns.db, key)
	if type(store) ~= "table" or type(store.turnins) ~= "table" then
		return nil
	end
	return store
end

-- The count of a mark item in the bags, or nil when no API answers with a number.
local function markCount(id)
	local count = number(safe(GetItemCount, id))
	if count == nil and type(C_Item) == "table" then
		count = number(safe(C_Item.GetItemCount, id))
	end
	return count
end

-- A reading of the game, the snapshot Logic/TurnIns.lua compares:
--   { marks = { [itemId] = count }, honor = <number or nil>, reputation = { [factionId] = value } }
-- An item or faction the game does not report is absent, never 0.
function GameTurnIns.Snapshot()
	local snapshot = { marks = {}, honor = Tracker.ReadHonor(), reputation = {} }
	for _, id in ipairs(TurnIns.MARK_ITEM_IDS) do
		snapshot.marks[id] = markCount(id)
	end
	for _, id in ipairs(TurnIns.FactionIds()) do
		local reading = Tracker.ReadReputation(id)
		if reading ~= nil then
			snapshot.reputation[id] = reading.value
		end
	end
	return snapshot
end

-- A non-empty string, or nil.
local function text(value)
	if type(value) == "string" and value ~= "" then
		return value
	end
	return nil
end

-- The name of an item, or nil when the game does not answer (an item not in the client's
-- cache yet): C_Item.GetItemNameByID, then GetItemInfo, both guarded.
local function itemName(id)
	local name
	if type(C_Item) == "table" then
		name = text(safe(C_Item.GetItemNameByID, id))
	end
	return name or text(safe(GetItemInfo, id))
end

-- The names the views show next to turn-in numbers (issue #71):
--   { marks = { [itemId] = name }, factions = { [factionId] = name } }
-- for the mark items and the battleground factions. A name the game does not report is
-- absent: Logic/TurnInStats.lua then shows the ID. A faction the character cannot see
-- (the other side's) reads no name.
function GameTurnIns.Names()
	local names = { marks = {}, factions = {} }
	for _, id in ipairs(TurnIns.MARK_ITEM_IDS) do
		names.marks[id] = itemName(id)
	end
	for _, id in ipairs(TurnIns.FactionIds()) do
		local reading = Tracker.ReadReputation(id)
		if type(reading) == "table" then
			names.factions[id] = text(reading.name)
		end
	end
	return names
end

local function sortedPairs(map)
	local keys = {}
	for key in pairs(map) do
		keys[#keys + 1] = key
	end
	table.sort(keys)
	local parts = {}
	for _, key in ipairs(keys) do
		parts[#parts + 1] = tostring(key) .. "=" .. tostring(map[key])
	end
	return table.concat(parts, ", ")
end

local function describe(record)
	return string.format(
		"quest %s, marks %s, honor %s, reputation %s",
		tostring(record.questId),
		sortedPairs(record.marks),
		tostring(record.honor),
		sortedPairs(record.reputation)
	)
end

-- The reading taken when the turn-in window opened: { snapshot, at }.
local before
-- The turn-in waiting for its reading after: { before, questId, at }.
local waiting

-- Takes the reading after for the waiting turn-in and records it when it spent marks.
local function finish(turnin)
	if waiting ~= turnin then
		return
	end
	waiting = nil
	local record = TurnIns.Build(turnin.before, GameTurnIns.Snapshot(), turnin.questId, turnin.at)
	if record == nil then
		log("quest " .. tostring(turnin.questId) .. " spent no mark, nothing recorded")
		return
	end
	local store = charStore()
	if store == nil then
		return
	end
	store.turnins[#store.turnins + 1] = record
	log("recorded " .. describe(record))
	ns.Notify("turninsChanged")
end

ns.On("QUEST_COMPLETE", function()
	if waiting ~= nil then
		finish(waiting)
	end
	before = { snapshot = GameTurnIns.Snapshot(), at = now() }
end)

ns.On("QUEST_TURNED_IN", function(_, questId)
	if waiting ~= nil then
		finish(waiting)
	end
	local reading = before
	before = nil
	if reading == nil then
		log("quest " .. tostring(questId) .. " turned in without a reading before, nothing recorded")
		return
	end
	local at = now()
	if reading.at ~= nil and at ~= nil and at - reading.at > GameTurnIns.BEFORE_MAX_AGE then
		log("quest " .. tostring(questId) .. " turned in on a stale reading, nothing recorded")
		return
	end
	local turnin = { before = reading.snapshot, questId = questId, at = at }
	waiting = turnin
	if not after(GameTurnIns.TURN_IN_SETTLE, function()
		finish(turnin)
	end) then
		finish(turnin)
	end
end)
