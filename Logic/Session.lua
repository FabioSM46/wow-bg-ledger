-- Logic/Session.lua — the life of one match: opened, continued after a rejoin, closed.
--
-- Pure layer: no WoW API, no frame, no global. The game integration (Game/Tracker.lua)
-- turns events into plain snapshots and calls these functions on a character store
-- { matches = {}, open = <match|nil> } (Logic/Schema.lua, EnsureChar).
--
-- The open match lives in SavedVariables, so a /reload or a reconnect keeps it: entering
-- the same battleground again continues the same record (D4). Re-entering the world
-- outside a battleground calls nothing here and never closes the open match; it is closed
-- only by the end of the match, by entering a different battleground, or when no queue
-- slot shows it as active any more.
--
-- A battleground that already ended (a /reload inside it before the game ports the player
-- out) never opens a match: the caller says so with snap.ended, read from the game's
-- winner (Game/Tracker.lua also routes such a battleground to the end of the match before
-- it ever asks to enter it). Neither the map nor the time can tell it apart from a new
-- match on the same map entered right after the previous one (issue #43): without an
-- instance ID (WoW Forever) the two look the same, and the next queue can pop within
-- seconds.
--
-- Every function returns what it did ("opened", "continued", "closed", "updated") or nil
-- when it changed nothing, so the caller can log it in debug mode. Snapshots are
-- untrusted input: a field of the wrong type is read as missing, and a missing value is
-- stored as nil, never as 0.
--
-- The match record (schema v8; v1 and v2 had no score.honorGained, v1 to v4 no
-- reputationBefore and no reputation, v1 to v7 no rankBefore and no rankAfter):
--   {
--     map, instanceId, faction,
--     startedAt, endedAt, duration,            -- seconds
--     result, winnerRaw,                       -- Logic/Result.lua
--     honorBefore, honorAfter,                 -- the honor currency, read first (D11)
--     score = { killingBlows, honorableKills, deaths, honorGained },
--     reputationBefore = { [factionId] = <value on entering> },
--     reputation = { [factionId] = <value after the end - value on entering> },
--     rankBefore = { level, earned, total },                          -- Logic/Rank.lua
--     rankAfter = { level, earned, total, weekMaxLevel, weekCapTotal },
--   }
-- reputationBefore holds the battleground's faction (Logic/Reputation.lua) when the game
-- reported its value on entering; reputation holds the gain once a value after the end was
-- read. Either is absent, never 0, when its readings are missing. rankBefore and rankAfter
-- are the Season PvP rank on entering and after the end (issue #113), each absent when the
-- game reported no rank.
local _, ns = ...

local Session = {}
ns.Session = Session

local Result = assert(ns.Result, "Logic/Result.lua must be loaded before Logic/Session.lua")
local Reputation = assert(ns.Reputation, "Logic/Reputation.lua must be loaded before Logic/Session.lua")
local Rank = assert(ns.Rank, "Logic/Rank.lua must be loaded before Logic/Session.lua")

local function number(value)
	-- value == value rejects NaN.
	if type(value) == "number" and value == value then
		return value
	end
	return nil
end

local function validStore(store)
	return type(store) == "table" and type(store.matches) == "table"
end

local function openMatch(store)
	local open = store.open
	if type(open) == "table" then
		return open
	end
	return nil
end

-- The time elapsed from the start of the match to now, or nil when either is unknown or
-- the clock went backwards.
local function elapsed(match, now)
	local startedAt = number(match.startedAt)
	if startedAt == nil or now == nil or now < startedAt then
		return nil
	end
	return now - startedAt
end

-- The same battleground: same map, and the same instance ID when both sides have one.
-- The map is required and the instance ID optional (issue #3: it may not be usable on
-- WoW Forever): when either side lacks it, the map alone decides.
local function sameBattleground(match, map, instanceId)
	if match.map ~= map then
		return false
	end
	return match.instanceId == nil or instanceId == nil or match.instanceId == instanceId
end

local function copyScore(score)
	if type(score) ~= "table" then
		return nil
	end
	return {
		killingBlows = number(score.killingBlows),
		honorableKills = number(score.honorableKills),
		deaths = number(score.deaths),
		honorGained = number(score.honorGained),
	}
end

-- A copy of readings { [factionId] = value } keeping only positive whole faction IDs with
-- a finite number, or nil when none is left.
local function copyReadings(readings)
	if type(readings) ~= "table" then
		return nil
	end
	local copy, any = {}, false
	for id, value in pairs(readings) do
		if type(id) == "number" and id > 0 and id == math.floor(id) and Reputation.Delta(value, value) ~= nil then
			copy[id] = value
			any = true
		end
	end
	return any and copy or nil
end

-- Sets match.reputation from readings after the end, for every faction the match has a
-- reading on entering for. Returns true when a gain changed.
local function applyReputation(match, readings)
	local before = match.reputationBefore
	if type(before) ~= "table" or type(readings) ~= "table" then
		return false
	end
	local changed = false
	for id, value in pairs(before) do
		local delta = Reputation.Delta(value, readings[id])
		if delta ~= nil then
			if type(match.reputation) ~= "table" then
				match.reputation = {}
			end
			if match.reputation[id] ~= delta then
				match.reputation[id] = delta
				changed = true
			end
		end
	end
	return changed
end

-- Moves the open match into the history.
local function close(store, match)
	store.matches[#store.matches + 1] = match
	store.open = nil
end

-- Closes the open match as left early at now.
local function closeAsLeft(store, match, now)
	match.endedAt = now
	match.duration = elapsed(match, now)
	match.result = Result.Classify(nil, match.faction, true)
	close(store, match)
end

-- Entering a battleground instance.
--   snap = { map, instanceId, faction, now, honor, ended, reputation, rank }
-- reputation is { [factionId] = value }, the battleground's reputation on entering; it is
-- stored as reputationBefore of a new match only (a rejoin keeps the first reading).
-- rank is a Rank.Reading, stored as rankBefore of a new match only, like reputation.
-- ended is true when the game already reports a winner for this battleground; any other
-- value is read as a battleground still in play.
-- Returns:
--   "opened", match            no match was open: a new one was opened
--   "continued", match         the open match is this battleground (a rejoin or a /reload)
--   "opened", match, previous  a different battleground was open: it was closed as left
--   nil                        nothing changed: no map, no time, a bad store, or no match
--                              open and the battleground already ended (snap.ended)
-- The map is required, the instance ID optional (see sameBattleground).
function Session.OnEnterBattleground(store, snap)
	if not validStore(store) or type(snap) ~= "table" then
		return nil
	end
	local map = snap.map
	if type(map) ~= "string" or map == "" then
		return nil
	end
	local instanceId = number(snap.instanceId)
	local now = number(snap.now)

	local open = openMatch(store)
	if open ~= nil and sameBattleground(open, map, instanceId) then
		-- startedAt and honorBefore are kept; only a faction or an instance ID unknown so
		-- far is filled in.
		if open.faction == nil and type(snap.faction) == "string" then
			open.faction = snap.faction
		end
		if open.instanceId == nil then
			open.instanceId = instanceId
		end
		return "continued", open
	end

	if now == nil then
		return nil
	end

	-- A /reload inside a battleground that already ended must not open a second match.
	if open == nil and snap.ended == true then
		return nil
	end

	local previous
	if open ~= nil then
		closeAsLeft(store, open, now)
		previous = open
	end

	local match = {
		map = map,
		instanceId = instanceId,
		faction = type(snap.faction) == "string" and snap.faction or nil,
		startedAt = now,
		honorBefore = number(snap.honor),
		reputationBefore = copyReadings(snap.reputation),
		rankBefore = Rank.Before(snap.rank),
	}
	store.open = match
	return "opened", match, previous
end

-- The game reported a winner.
--   snap = { winnerRaw, now, runTime, honor, score, reputation, rank }
-- rank is a Rank.Reading after the end, stored as rankAfter.
-- reputation is { [factionId] = value } read after the end: the gain is recorded for each
-- faction the match has a reading on entering for.
-- winnerRaw is the number the game reports; any other value is read as no winner.
-- runTime is the match length in seconds as the game reports it (the caller converts it);
-- without it the duration is now - startedAt.
-- Returns "closed", match, or nil when no match is open or the result cannot be
-- classified (Result.Classify): then nothing changes.
function Session.OnMatchEnd(store, snap)
	if not validStore(store) or type(snap) ~= "table" then
		return nil
	end
	local open = openMatch(store)
	local now = number(snap.now)
	if open == nil or now == nil then
		return nil
	end
	local winnerRaw = number(snap.winnerRaw)
	local result = Result.Classify(winnerRaw, open.faction, false)
	if result == nil then
		return nil
	end

	local runTime = number(snap.runTime)
	if runTime ~= nil and runTime < 0 then
		runTime = nil
	end

	open.endedAt = now
	open.duration = runTime or elapsed(open, now)
	open.winnerRaw = winnerRaw
	open.result = result
	open.honorAfter = number(snap.honor)
	open.score = copyScore(snap.score)
	applyReputation(open, snap.reputation)
	open.rankAfter = Rank.After(snap.rank)
	close(store, open)
	return "closed", open
end

-- No queue slot shows the open match as active any more: the player left it.
--   snap = { now }
-- A match that ended was already closed by OnMatchEnd, so this closes nothing twice.
-- Returns "closed", match, or nil when no match is open or the time is unknown.
function Session.OnQueueSlotGone(store, snap)
	if not validStore(store) or type(snap) ~= "table" then
		return nil
	end
	local open = openMatch(store)
	local now = number(snap.now)
	if open == nil or now == nil then
		return nil
	end
	closeAsLeft(store, open, now)
	return "closed", open
end

-- The honor total can arrive after the end of the match. It replaces honorAfter of the
-- last recorded match when now is within window seconds of its endedAt.
-- Returns "updated", match, or nil when it changed nothing.
function Session.UpdateLastHonor(store, honor, now, window)
	if not validStore(store) then
		return nil
	end
	honor, now, window = number(honor), number(now), number(window)
	if honor == nil or now == nil or window == nil then
		return nil
	end
	local last = store.matches[#store.matches]
	if type(last) ~= "table" then
		return nil
	end
	local endedAt = number(last.endedAt)
	if endedAt == nil or now < endedAt or now - endedAt > window then
		return nil
	end
	last.honorAfter = honor
	return "updated", last
end

-- The reputation, like the honor, can arrive after the end of the match. readings
-- { [factionId] = value } replace the gains of the last recorded match when now is within
-- window seconds of its endedAt; a faction without a reading keeps its gain.
-- Returns "updated", match, or nil when it changed nothing.
function Session.UpdateLastReputation(store, readings, now, window)
	if not validStore(store) or type(readings) ~= "table" then
		return nil
	end
	now, window = number(now), number(window)
	if now == nil or window == nil then
		return nil
	end
	local last = store.matches[#store.matches]
	if type(last) ~= "table" then
		return nil
	end
	local endedAt = number(last.endedAt)
	if endedAt == nil or now < endedAt or now - endedAt > window then
		return nil
	end
	if not applyReputation(last, readings) then
		return nil
	end
	return "updated", last
end

-- The rank, like the honor, can arrive after the end of the match. reading (a Rank.Reading)
-- replaces rankAfter of the last recorded match when now is within window seconds of its
-- endedAt. A match closed as left has no rankAfter and gets one here too: the points of a
-- match left early are still the match's.
-- Returns "updated", match, or nil when it changed nothing.
function Session.UpdateLastRank(store, reading, now, window)
	if not validStore(store) then
		return nil
	end
	local after = Rank.After(reading)
	now, window = number(now), number(window)
	if after == nil or now == nil or window == nil then
		return nil
	end
	local last = store.matches[#store.matches]
	if type(last) ~= "table" then
		return nil
	end
	local endedAt = number(last.endedAt)
	if endedAt == nil or now < endedAt or now - endedAt > window then
		return nil
	end
	if Rank.Same(last.rankAfter, after) then
		return nil
	end
	last.rankAfter = after
	return "updated", last
end
