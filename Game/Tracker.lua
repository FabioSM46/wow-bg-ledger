-- Game/Tracker.lua — records every battleground: entering, the end, leaving, honor.
--
-- Game integration layer: it reads the game (battleground status, winner, scoreboard,
-- honor), turns what it reads into plain snapshots and hands them to ns.Session, which
-- decides what happens to the match record. It decides nothing itself beyond "is this
-- the moment to ask Session": every rule about a match lives in Logic/Session.lua.
--
-- Events (registered through ns.On; any of them may be unknown to this client):
--   PLAYER_ENTERING_WORLD       after every loading screen: entering, rejoining, leaving
--   UPDATE_BATTLEFIELD_STATUS   the queue slots changed: entering, the end, leaving
--   UPDATE_BATTLEFIELD_SCORE    the scoreboard arrived: the end and the own row
--   CURRENCY_DISPLAY_UPDATE     honor changed: the honor after a match that just ended
--   UPDATE_FACTION              reputation changed: the gain of a match that just ended, and
--                               the rank after it (the rank is a renown)
--   QUEST_COMPLETE              a quest turn-in window opened: stops settling the last match
-- Without CURRENCY_DISPLAY_UPDATE or UPDATE_FACTION the honor and the reputation are still
-- read at the end, on leaving and by a one-shot timer after each recorded match.
--
-- The reputation of the battleground's faction (Logic/Reputation.lua) is read on entering
-- and after the end, and the match records the gain (issue #78). The Season PvP rank
-- (Logic/Rank.lua) is read at the same moments and recorded as rankBefore and rankAfter
-- (issue #113).
--
-- Values not yet verified in the WoW Forever client (issue #3, /bgl debug) follow the
-- provisional rules: a draw is any winner other than 0/1 (Logic/Result.lua), the instance
-- ID is optional, and the own scoreboard row is looked up through every reader the client
-- has (FindOwnScore). The honor currency ID is 1792, verified in game; the other IDs of
-- Debug.HONOR_CURRENCY_IDS stay as fallbacks.
local _, ns = ...

local Tracker = {}
ns.Tracker = Tracker

local Session = assert(ns.Session, "Logic/Session.lua must be loaded before Game/Tracker.lua")
local Schema = assert(ns.Schema, "Logic/Schema.lua must be loaded before Game/Tracker.lua")
local Debug = assert(ns.Debug, "Game/Debug.lua must be loaded before Game/Tracker.lua")
local Scoreboard = assert(ns.Scoreboard, "Logic/Scoreboard.lua must be loaded before Game/Tracker.lua")
local Reputation = assert(ns.Reputation, "Logic/Reputation.lua must be loaded before Game/Tracker.lua")
local Rank = assert(ns.Rank, "Logic/Rank.lua must be loaded before Game/Tracker.lua")

-- Seconds after the end of a match during which a new honor total is that match's
-- honorAfter (the end-of-match bonus can arrive a little after the winner). Kept short:
-- honor gained after the match (world PvP, a quest) must not be counted in it.
Tracker.HONOR_WINDOW = 60

-- Seconds to wait for the own scoreboard row after the winner is known; then the match
-- is recorded without a scoreboard line rather than not at all.
Tracker.SCORE_WAIT = 5

-- Seconds after the end of a match during which a new reading of its battleground's
-- reputation replaces the match's gain. Shorter than HONOR_WINDOW: the end-of-match bonus
-- arrives with the end, while the same faction also moves outside matches (mark turn-ins,
-- quests), which must not be counted in the match. It covers the HONOR_SETTLE timer.
Tracker.REPUTATION_WINDOW = 15

-- Seconds after the end of a match during which a new reading of the PvP rank replaces the
-- match's rankAfter: the same as HONOR_WINDOW, since rank points come with the match's
-- honor. A quest turn-in inside it (rank points from Gadgetzan tasks) stops it through
-- Tracker.StopSettling, like the honor.
Tracker.RANK_WINDOW = Tracker.HONOR_WINDOW

-- Seconds after a recorded match when the honor is read once more: the fallback for a
-- client without CURRENCY_DISPLAY_UPDATE.
Tracker.HONOR_SETTLE = 10

-- Queue slots read when GetMaxBattlefieldID is missing (the same default as Debug.lua).
local DEFAULT_QUEUE_SLOTS = 3

local FACTIONS = { Horde = true, Alliance = true }

-- Calls fn guarded: its results, or nothing when fn is missing or raises.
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

local function nonEmpty(value)
	if type(value) == "string" and value ~= "" then
		return value
	end
	return nil
end

local function log(text)
	Debug.Log("tracker: " .. text)
end

local function after(seconds, fn)
	local timer = C_Timer
	if type(timer) == "table" and type(timer.After) == "function" then
		pcall(timer.After, seconds, fn)
	end
end

local function now()
	return number(safe(time))
end

-- The store of the current character, or nil while the saved data is unusable or the
-- game cannot name the character yet (a loading screen).
local function charStore()
	if ns.db == nil then
		return nil
	end
	local key = ns.CurrentCharKey()
	if key == nil then
		return nil
	end
	local store = Schema.EnsureChar(ns.db, key)
	if type(store) ~= "table" or type(store.matches) ~= "table" then
		return nil
	end
	return store
end

local function inBattleground()
	local _, kind = safe(IsInInstance)
	return kind == "pvp"
end

-- Whether a queue slot shows a battleground as active, then its map and instance ID
-- (either may be nil even when a slot is active).
-- The instance ID is the third return of GetBattlefieldStatus on the classic clients;
-- anything but a positive number is read as missing (unverified on WoW Forever).
local function activeSlot()
	local slots = number(safe(GetMaxBattlefieldID))
	if slots == nil or slots < 0 then
		slots = DEFAULT_QUEUE_SLOTS
	end
	for i = 1, slots do
		local status, mapName, instanceId = safe(GetBattlefieldStatus, i)
		if status == "active" then
			instanceId = number(instanceId)
			if instanceId ~= nil and instanceId <= 0 then
				instanceId = nil
			end
			return true, nonEmpty(mapName), instanceId
		end
	end
	return false
end

-- The name of the current instance, from GetInstanceInfo: the map when no queue slot
-- names it (unverified on WoW Forever which, if any, the client reports).
local function instanceName()
	return nonEmpty(safe(GetInstanceInfo))
end

local function winner()
	return number(safe(GetBattlefieldWinner))
end

-- The honor source that answered first this session: { id = <currency ID> } or
-- { legacy = true }. Kept so that honorBefore and honorAfter come from the same source.
local honorSource

local function currencyHonor(id)
	local currency = C_CurrencyInfo
	if type(currency) ~= "table" then
		return nil
	end
	local info = safe(currency.GetCurrencyInfo, id)
	if type(info) ~= "table" or nonEmpty(info.name) == nil then
		return nil
	end
	return number(info.quantity)
end

local function legacyHonor()
	return number(safe(GetHonorCurrency))
end

-- The player's honor total as the game reports it, or nil when no source answers: never 0
-- for "unknown" (D11). /bgl and the Summary tab show it as "Honor now".
-- Tries C_CurrencyInfo with each ID of Debug.HONOR_CURRENCY_IDS (1792 first), then the
-- legacy GetHonorCurrency. Once a source answers, only that source is read.
function Tracker.ReadHonor()
	if honorSource ~= nil then
		if honorSource.legacy then
			return legacyHonor()
		end
		return currencyHonor(honorSource.id)
	end
	for _, id in ipairs(Debug.HONOR_CURRENCY_IDS) do
		local honor = currencyHonor(id)
		if honor ~= nil then
			honorSource = { id = id }
			return honor
		end
	end
	local honor = legacyHonor()
	if honor ~= nil then
		honorSource = { legacy = true }
	end
	return honor
end

-- The game's honor cap: the maxQuantity of the honor currency (25000 on WoW Forever,
-- currency 1792), or nil when no currency answers with a positive one (the legacy
-- GetHonorCurrency reports no cap). The goal settings cap the honor target to it.
function Tracker.ReadHonorMax()
	local currency = C_CurrencyInfo
	if type(currency) ~= "table" then
		return nil
	end
	local ids = Debug.HONOR_CURRENCY_IDS
	if honorSource ~= nil and honorSource.id ~= nil then
		ids = { honorSource.id }
	end
	for _, id in ipairs(ids) do
		local info = safe(currency.GetCurrencyInfo, id)
		if type(info) == "table" and nonEmpty(info.name) ~= nil then
			local max = number(info.maxQuantity)
			if max ~= nil and max > 0 then
				return max
			end
			return nil
		end
	end
	return nil
end

-- A reading of one faction, or nil unless the name is set and the value is a number.
-- reaction, min and max are kept only when they are numbers: at the top standing the game
-- can report no next threshold, and the value alone still records the match's gain.
local function reputationReading(id, name, reaction, value, min, max)
	name, value = nonEmpty(name), number(value)
	if name == nil or value == nil then
		return nil
	end
	return { id = id, name = name, reaction = number(reaction), value = value, min = number(min), max = number(max) }
end

-- The player's reputation with a faction as the game reports it:
--   { id, name, reaction, value, min, max }
-- reaction is the standing (1 Hated .. 8 Exalted), value the reputation total, and
-- min/max the range of the current standing (value 40653 in 21000-42000 at Honored).
-- Reads C_Reputation.GetFactionDataByID (verified on WoW Forever, issue #76: name, reaction,
-- currentStanding and the current and next reaction thresholds), then the legacy
-- GetFactionInfoByID (name, description, standingID, barMin, barMax, barValue). nil, never
-- zeros, when neither answers with a name and a value (a faction the character cannot see,
-- such as the other side's battleground faction). reaction, min and max are nil, never 0,
-- when the game does not report them (no next threshold at Exalted).
function Tracker.ReadReputation(factionId)
	factionId = number(factionId)
	if factionId == nil or factionId <= 0 then
		return nil
	end
	local api = C_Reputation
	if type(api) == "table" then
		local data = safe(api.GetFactionDataByID, factionId)
		if type(data) == "table" then
			local reading = reputationReading(
				factionId,
				data.name,
				data.reaction,
				data.currentStanding,
				data.currentReactionThreshold,
				data.nextReactionThreshold
			)
			if reading ~= nil then
				return reading
			end
		end
	end
	local name, _, standing, barMin, barMax, barValue = safe(GetFactionInfoByID, factionId)
	return reputationReading(factionId, name, standing, barValue, barMin, barMax)
end

-- { [factionId] = value } for the faction a battleground on map gives reputation with, or
-- nil when the map or the faction is unknown or the game reports no value.
local function reputationValues(map, faction)
	local id = Reputation.FactionFor(map, faction)
	if id == nil then
		return nil
	end
	local reading = Tracker.ReadReputation(id)
	if reading == nil then
		return nil
	end
	return { [id] = reading.value }
end

-- The player's Season PvP rank as the game reports it, a Rank.Reading:
--   { level, earned, threshold, total, weekMaxLevel, maxLevel, weekCapTotal }
-- or nil when the client has no C_MajorFactions or no progress for the rank's faction.
-- Reads C_MajorFactions.GetMajorFactionProgressionInfo(Rank.FACTION_ID) and the totals of
-- the current level and of the week's maximum level through
-- GetTotalReputationForRenownLevel (verified on WoW Forever, issue #113); a total the game
-- does not report stays nil.
function Tracker.ReadRank()
	local api = C_MajorFactions
	if type(api) ~= "table" then
		return nil
	end
	local progress = safe(api.GetMajorFactionProgressionInfo, Rank.FACTION_ID)
	if type(progress) ~= "table" then
		return nil
	end
	local levelTotal, weekCapTotal
	local level, weekMax = number(progress.renownLevel), number(progress.currentWeekProgressiveMaxLevel)
	if level ~= nil then
		levelTotal = number(safe(api.GetTotalReputationForRenownLevel, Rank.FACTION_ID, level))
	end
	if weekMax ~= nil then
		weekCapTotal = number(safe(api.GetTotalReputationForRenownLevel, Rank.FACTION_ID, weekMax))
	end
	return Rank.Reading(progress, levelTotal, weekCapTotal)
end

-- The season total of rank points needed to reach level, as the game reports it
-- (C_MajorFactions.GetTotalReputationForRenownLevel), or nil. The Rank tab reads the total
-- of the rank goal with it (issue #114).
function Tracker.ReadRankTotal(level)
	level = number(level)
	local api = C_MajorFactions
	if level == nil or type(api) ~= "table" then
		return nil
	end
	local total = number(safe(api.GetTotalReputationForRenownLevel, Rank.FACTION_ID, level))
	if total == nil or total < 0 then
		return nil
	end
	return total
end

-- Reads scoreboard row i through C_PvP.GetScoreInfo (modern clients): a table with name,
-- guid and the columns, honorGained included (unverified on WoW Forever: a missing field
-- stays nil), or nil.
-- A scoreboard value as the pure logic may handle it: nil when the client marks it secret.
-- While a battleground is in progress the client hands addons the scoreboard GUIDs and score
-- columns as secret values, which raise on any comparison (verified in game: "attempt to
-- compare local 'value' (a secret string value ...)" in Logic/Scoreboard.lua). A secret
-- value is no evidence either way, so it is dropped. Mid-match the own row can still be
-- recognised by its plain name, but its score columns are all dropped, so it holds no score
-- line (Scoreboard.Score needs three numbers) and FindOwnScore returns nil; the score line
-- is read at the end of the match, when the values are readable again.
-- When issecretvalue itself raises, the value is dropped too (fail closed, unlike the debug
-- dump, which formats every value under pcall anyway): a secret value let through would
-- raise in Logic/Scoreboard.lua inside the end-of-match handler and lose the whole match,
-- while a dropped value costs at most the scoreboard line.
local function plain(value)
	if type(issecretvalue) == "function" then
		local ok, secret = pcall(issecretvalue, value)
		if not ok or secret == true then
			return nil
		end
	end
	return value
end

local function scoreInfoRow(i)
	local pvp = C_PvP
	if type(pvp) ~= "table" then
		return nil
	end
	local info = safe(pvp.GetScoreInfo, i)
	if type(info) ~= "table" then
		return nil
	end
	return {
		name = plain(info.name),
		guid = plain(info.guid),
		killingBlows = plain(info.killingBlows),
		honorableKills = plain(info.honorableKills),
		deaths = plain(info.deaths),
		honorGained = plain(info.honorGained),
	}
end

-- Reads scoreboard row i through GetBattlefieldScore: name, the three columns, then the
-- honor column (the fifth value, verified in game: (name, 11, 38, 5, 400, ...)).
local function battlefieldScoreRow(i)
	local name, killingBlows, honorableKills, deaths, honorGained = safe(GetBattlefieldScore, i)
	return {
		name = plain(name),
		killingBlows = plain(killingBlows),
		honorableKills = plain(honorableKills),
		deaths = plain(deaths),
		honorGained = plain(honorGained),
	}
end

-- The scoreboard readers, tried in this order. available says whether the client has one.
local SCORE_SOURCES = {
	{
		name = "C_PvP.GetScoreInfo",
		available = function()
			return type(C_PvP) == "table" and type(C_PvP.GetScoreInfo) == "function"
		end,
		read = scoreInfoRow,
	},
	{
		name = "GetBattlefieldScore",
		available = function()
			return type(GetBattlefieldScore) == "function"
		end,
		read = battlefieldScoreRow,
	},
}

-- The player's own scoreboard row. Returns score, source, method, index, rows, guid:
--   score   { killingBlows, honorableKills, deaths, honorGained }, or nil when no reader
--           finds a row with three numbers (the match is then recorded without a
--           scoreboard line); honorGained is nil when the reader reports no number for it
--   source  the reader that found the row ("C_PvP.GetScoreInfo", "GetBattlefieldScore")
--   method  how the row was recognised (Logic/Scoreboard.lua: "guid", "name", "baseName")
--   index   the row number; rows the scoreboard size (nil when unreadable)
--   guid    the GUID the found row carries, if any (for /bgl debug dump)
-- Each reader is tried in turn: a reader that finds no row, or a row whose columns are
-- not three numbers, gives way to the next one. When C_PvP.GetScoreInfo finds the row but
-- reports no number for honorGained (unverified on WoW Forever), the honor is read from
-- the fifth GetBattlefieldScore value of the same row, accepted only when that row's base
-- name is the player's (Scoreboard.HonorFromRow); otherwise it stays nil.
function Tracker.FindOwnScore()
	local rows = number(safe(GetNumBattlefieldScores))
	local name, realm = ns.CurrentCharacter()
	if rows == nil or name == nil then
		return nil, nil, nil, nil, rows
	end
	local me = { name = name, realm = realm, guid = nonEmpty(plain(safe(UnitGUID, "player"))) }
	for _, source in ipairs(SCORE_SOURCES) do
		if source.available() then
			local list = {}
			for i = 1, rows do
				list[i] = source.read(i) or {}
			end
			local index, method = Scoreboard.FindOwn(list, me)
			local score = index ~= nil and Scoreboard.Score(list[index]) or nil
			if score ~= nil then
				if
					score.honorGained == nil
					and source.read == scoreInfoRow
					and type(GetBattlefieldScore) == "function"
				then
					score.honorGained = Scoreboard.HonorFromRow(battlefieldScoreRow(index), me)
				end
				return score, source.name, method, index, rows, list[index].guid
			end
		end
	end
	return nil, nil, nil, nil, rows
end

local function ownScore()
	return (Tracker.FindOwnScore())
end

-- GetBattlefieldInstanceRunTime reports milliseconds; Session wants seconds. Zero or
-- less (outside an instance, or before the gates open) is no run time.
-- It is the age of the battleground instance, so the recorded duration is the length of
-- the match, not the time this player spent in it (a player who joined a match in
-- progress gets the whole match). Without it Session falls back to now - startedAt.
local function runTime()
	local ms = number(safe(GetBattlefieldInstanceRunTime))
	if ms == nil or ms <= 0 then
		return nil
	end
	return ms / 1000
end

local function describe(match)
	if type(match) ~= "table" then
		return "?"
	end
	local parts = { tostring(match.map) }
	if match.instanceId ~= nil then
		parts[#parts + 1] = "instance " .. tostring(match.instanceId)
	end
	if match.result ~= nil then
		parts[#parts + 1] = tostring(match.result)
	end
	parts[#parts + 1] = "honor " .. tostring(match.honorBefore) .. " -> " .. tostring(match.honorAfter)
	local ids = {}
	for id in pairs(type(match.reputationBefore) == "table" and match.reputationBefore or {}) do
		ids[#ids + 1] = id
	end
	table.sort(ids)
	for _, id in ipairs(ids) do
		local gain = type(match.reputation) == "table" and match.reputation[id] or nil
		parts[#parts + 1] = "reputation " .. tostring(id) .. " " .. tostring(gain)
	end
	local rankBefore = type(match.rankBefore) == "table" and match.rankBefore.total or nil
	local rankAfter = type(match.rankAfter) == "table" and match.rankAfter.total or nil
	if rankBefore ~= nil or rankAfter ~= nil then
		parts[#parts + 1] = "rank " .. tostring(rankBefore) .. " -> " .. tostring(rankAfter)
	end
	return table.concat(parts, ", ")
end

-- Logs a Session outcome and tells the views the store changed (the window refreshes).
local function changed(outcome, match)
	log(outcome .. " " .. describe(match))
	ns.Notify("matchesChanged")
end

-- The last match whose settling was stopped by a quest turn-in (Tracker.StopSettling): its
-- honor and reputation windows are closed for this session.
local stopped

local function settleReputation(store)
	local last = store.matches[#store.matches]
	if type(last) ~= "table" or last == stopped then
		return
	end
	local values = reputationValues(last.map, last.faction)
	if values == nil then
		return
	end
	local outcome, match = Session.UpdateLastReputation(store, values, now(), Tracker.REPUTATION_WINDOW)
	if outcome ~= nil then
		changed(outcome, match)
	end
end

local function settleRank(store)
	local last = store.matches[#store.matches]
	if type(last) ~= "table" or last == stopped then
		return
	end
	local outcome, match = Session.UpdateLastRank(store, Tracker.ReadRank(), now(), Tracker.RANK_WINDOW)
	if outcome ~= nil then
		changed(outcome, match)
	end
end

-- Reads the honor, the reputation and the rank after the end of the last recorded match.
local function settleHonor(store)
	if stopped ~= nil and store.matches[#store.matches] == stopped then
		return
	end
	local honor = Tracker.ReadHonor()
	local outcome, match = Session.UpdateLastHonor(store, honor, now(), Tracker.HONOR_WINDOW)
	if outcome ~= nil then
		changed(outcome, match)
	end
	settleReputation(store)
	settleRank(store)
end

-- Closes the honor and reputation windows of the last recorded match (issue #69). A mark
-- turn-in seconds after a match gives honor before QUEST_TURNED_IN and reputation after it
-- (verified in game): read inside the windows, both would be added to that match. Called on
-- QUEST_COMPLETE, when the turn-in window opens and nothing of the reward has arrived yet.
--
-- QUEST_COMPLETE fires for any quest, and for a window closed without turning anything in,
-- so the stop is kept as narrow as it can be: it acts only while the last match is still
-- inside HONOR_WINDOW (later it would change nothing), and it first settles the match once
-- more, so every honor and reputation reading up to this moment is kept. The accepted cost:
-- a late match reward arriving after this QUEST_COMPLETE is no longer read for that match.
-- A match recorded later settles normally.
function Tracker.StopSettling()
	local store = charStore()
	if store == nil then
		return
	end
	local last = store.matches[#store.matches]
	if type(last) ~= "table" or last == stopped then
		return
	end
	local endedAt, current = number(last.endedAt), now()
	if endedAt == nil or current == nil or current - endedAt > Tracker.HONOR_WINDOW then
		return
	end
	if store.open == nil then
		settleHonor(store)
	end
	stopped = last
	log("stopped settling " .. describe(last))
end

-- After a recorded match, read the honor once more in case no currency event comes.
local function scheduleHonorSettle()
	after(Tracker.HONOR_SETTLE, function()
		local store = charStore()
		if store ~= nil and store.open == nil then
			settleHonor(store)
		end
	end)
end

-- The open match whose end is being watched (its score was requested, its fallback timer
-- scheduled), and the last winner seen for it. Session state lives in the store; this is
-- only what the tracker already asked the game for.
local watched, watchedWinner

-- Entering (or being inside) a battleground: opens or continues the match. Called by
-- update() while the battleground has no winner, and by finish() to fill the faction of
-- the open match.
local function enter(store)
	if not inBattleground() then
		return
	end
	local active, map, instanceId = activeSlot()
	-- A new match opens only while a queue slot's status is "active" (any other status,
	-- or no slot, is not): without one the player is on the way out of a finished
	-- battleground (or the slots are not filled yet after a login), and the next status
	-- update opens the match if it is real.
	if not active and store.open == nil then
		return
	end
	if map == nil then
		-- No slot names the battleground: the instance name opens a new match, but never
		-- continues or replaces an open one (a different spelling would close it as left).
		if store.open ~= nil then
			return
		end
		map = instanceName()
		if map == nil then
			return
		end
	end
	-- A battleground whose winner is already set is over (a /reload after the end, or the
	-- addon loaded during the scoreboard): ended tells Session, which opens no match there
	-- and only continues an open one. update() already sends such a battleground to
	-- finish(), so the one call that passes ended = true is the faction fill in finish(),
	-- on an open match; the rule still lives in Session for every caller.
	local faction = safe(UnitFactionGroup, "player")
	faction = FACTIONS[faction] and faction or nil
	local outcome, match, previous = Session.OnEnterBattleground(store, {
		map = map,
		instanceId = instanceId,
		faction = faction,
		now = now(),
		honor = Tracker.ReadHonor(),
		ended = winner() ~= nil,
		reputation = reputationValues(map, faction),
		rank = Tracker.ReadRank(),
	})
	if previous ~= nil then
		log("closed " .. describe(previous))
	end
	if outcome ~= nil then
		changed(outcome, match)
	end
end

-- Records the end of the open match when the game reports a winner. Without the own
-- scoreboard row it asks for the scoreboard and waits for it (the next
-- UPDATE_BATTLEFIELD_SCORE), up to SCORE_WAIT seconds; force records it without.
-- elsewhere (forced only) means the player is already in another battleground: its
-- scoreboard and run time are not this match's, so neither is read.
local function finish(store, force, elsewhere)
	local open = store.open
	if type(open) ~= "table" then
		return
	end
	local winnerRaw = winner()
	if winnerRaw == nil and watched == open then
		-- Only when forced outside the instance: the game no longer reports the winner.
		winnerRaw = force and watchedWinner or nil
	end
	if winnerRaw == nil then
		return
	end

	local score
	if not elsewhere then
		score = ownScore()
	end
	if watched ~= open then
		watched, watchedWinner = open, winnerRaw
		if score == nil and not force then
			safe(RequestBattlefieldScoreData)
			after(Tracker.SCORE_WAIT, function()
				local current = charStore()
				if current ~= nil and current.open == open then
					finish(current, true)
				end
			end)
			return
		end
	end
	watchedWinner = winnerRaw
	if score == nil and not force then
		return
	end

	if open.faction == nil then
		-- Fills a faction the game could not report when the match was opened.
		enter(store)
	end
	local outcome, match = Session.OnMatchEnd(store, {
		winnerRaw = winnerRaw,
		now = now(),
		runTime = not elsewhere and runTime() or nil,
		honor = Tracker.ReadHonor(),
		score = score,
		reputation = reputationValues(open.map, open.faction),
		rank = Tracker.ReadRank(),
	})
	if outcome == nil then
		-- Unclassifiable (an unknown faction): kept open, retried on the next event.
		log("end not recorded yet (winner " .. tostring(winnerRaw) .. ", faction " .. tostring(open.faction) .. ")")
		return
	end
	changed(outcome, match)
	watched, watchedWinner = nil, nil
	scheduleHonorSettle()
end

-- Outside every battleground with no active queue slot, an open match was left. Inside a
-- battleground nothing is closed: right after a login or a /reload the queue slots can
-- still be empty while the player is back in the same match.
local function leave(store)
	if store.open == nil or inBattleground() then
		return
	end
	if activeSlot() then
		return
	end
	-- A winner seen before the player ported out still records the real result.
	if watched == store.open and watchedWinner ~= nil then
		finish(store, true)
		if store.open == nil then
			return
		end
	end
	local outcome, match = Session.OnQueueSlotGone(store, { now = now() })
	watched, watchedWinner = nil, nil
	if outcome ~= nil then
		changed(outcome, match)
		settleHonor(store)
		scheduleHonorSettle()
	end
end

-- Every event re-reads the whole state from the game: the order events arrive in
-- around loading screens is not relied on.
local function update()
	local store = charStore()
	if store == nil then
		return
	end
	if inBattleground() then
		if winner() == nil then
			-- The open match already had a winner and this battleground has none: it is a
			-- new match on the same map (no instance ID tells them apart). The finished one
			-- is recorded with its real result first, so the new one is never merged into it.
			if watched ~= nil and watched == store.open and watchedWinner ~= nil then
				finish(store, true, true)
			end
			enter(store)
		else
			finish(store, false)
		end
	else
		leave(store)
	end
end

ns.On("PLAYER_ENTERING_WORLD", function()
	update()
	local store = charStore()
	if store ~= nil and store.open == nil then
		settleHonor(store)
	end
end)

ns.On("UPDATE_BATTLEFIELD_STATUS", update)

ns.On("UPDATE_BATTLEFIELD_SCORE", function()
	local store = charStore()
	if store ~= nil and inBattleground() then
		finish(store, false)
	end
end)

ns.On("CURRENCY_DISPLAY_UPDATE", function()
	local store = charStore()
	if store ~= nil and store.open == nil then
		settleHonor(store)
	end
end)

ns.On("UPDATE_FACTION", function()
	local store = charStore()
	if store ~= nil and store.open == nil then
		settleReputation(store)
		settleRank(store)
	end
end)

ns.On("QUEST_COMPLETE", Tracker.StopSettling)
