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
-- Every function returns what it did ("opened", "continued", "closed", "updated") or nil
-- when it changed nothing, so the caller can log it in debug mode. Snapshots are
-- untrusted input: a field of the wrong type is read as missing, and a missing value is
-- stored as nil, never as 0.
--
-- The match record (schema v1):
--   {
--     map, instanceId, faction,
--     startedAt, endedAt, duration,            -- seconds
--     result, winnerRaw,                       -- Logic/Result.lua
--     honorBefore, honorAfter,
--     score = { killingBlows, honorableKills, deaths },
--   }
local _, ns = ...

local Session = {}
ns.Session = Session

local Result = assert(ns.Result, "Logic/Result.lua must be loaded before Logic/Session.lua")

-- Seconds after the end of a match during which entering the same battleground again is
-- the player still inside the finished instance (a /reload before the game ports them
-- out, about two minutes), not a new match.
Session.REENTER_WINDOW = 150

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
	}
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
--   snap = { map, instanceId, faction, now, honor }
-- Returns:
--   "opened", match            no match was open: a new one was opened
--   "continued", match         the open match is this battleground (a rejoin or a /reload)
--   "opened", match, previous  a different battleground was open: it was closed as left
--   nil                        nothing changed: no map, no time, a bad store, or the
--                              battleground of the match that just ended (REENTER_WINDOW)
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
	-- Only a match closed by its end counts: after an early leave the player is outside.
	if open == nil then
		local last = store.matches[#store.matches]
		if type(last) == "table" and last.result ~= "left" and sameBattleground(last, map, instanceId) then
			local endedAt = number(last.endedAt)
			if endedAt ~= nil and now >= endedAt and now - endedAt <= Session.REENTER_WINDOW then
				return nil
			end
		end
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
	}
	store.open = match
	return "opened", match, previous
end

-- The game reported a winner.
--   snap = { winnerRaw, now, runTime, honor, score }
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
