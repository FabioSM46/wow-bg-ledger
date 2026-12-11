-- Game/Goals.lua — /bgl goal: the honor target and the reputation goal of the Goals tab.
--
-- Game integration layer. The goals live in settings.goals (Logic/Schema.lua,
-- Schema.GoalSettings, issue #80); Goals.Command takes the store, the arguments and what
-- the game reported (the honor cap, the player's side, the faction names) as plain data and
-- returns the chat lines, so it is tested with busted. Only the slash handler at the bottom
-- reads the game.
--
--   /bgl goal                       the current goals
--   /bgl goal honor <n>             the honor target (capped to the game's maximum)
--   /bgl goal faction <id> | auto   the reputation faction; auto picks it from the matches
--   /bgl goal standing <name>       the reputation standing to reach (hated .. exalted)
--   /bgl goal rank <n> | next       the Season PvP rank to reach (issue #114)
local _, ns = ...

local Goals = {}
ns.Goals = Goals

local Schema = assert(ns.Schema, "Logic/Schema.lua must be loaded before Game/Goals.lua")
local Reputation = assert(ns.Reputation, "Logic/Reputation.lua must be loaded before Game/Goals.lua")

Goals.USAGE = "usage: /bgl goal honor <amount>, /bgl goal faction <id> or auto, /bgl goal standing <name>, "
	.. "/bgl goal rank <1-"
	.. Schema.MAX_RANK
	.. "> or next."

-- A standing name with a capital first letter: "exalted" -> "Exalted".
local function capitalised(name)
	return (string.gsub(name, "^%l", string.upper))
end

-- "Alliance 730 (Alterac Valley), 890 (Warsong Gulch), 509 (Arathi Basin); Horde 729 ...":
-- every battleground faction ID, from Reputation.FACTION_BY_MAP.
local function factionList()
	local sides = {}
	for _, side in ipairs({ "Alliance", "Horde" }) do
		local ids = {}
		for _, map in ipairs(Reputation.MAPS) do
			local id = Reputation.FactionFor(map, side)
			if id ~= nil then
				ids[#ids + 1] = string.format("%d (%s)", id, map)
			end
		end
		sides[#sides + 1] = side .. " " .. table.concat(ids, ", ")
	end
	return table.concat(sides, "; ")
end

-- The name the game gives a faction with its ID, "Stormpike Guard (730)", or "faction 730"
-- when it reports none (a faction the character cannot see). note, when given, joins the ID:
-- "Stormpike Guard (730, automatic)". A pipe would start a chat escape sequence.
local function factionLabel(id, context, note)
	local name = type(context.factionName) == "function" and context.factionName(id) or nil
	local suffix = note and (", " .. note) or ""
	if type(name) ~= "string" or name == "" then
		return "faction " .. id .. (note and (" (" .. note .. ")") or "")
	end
	return (string.gsub(name, "|", "||")) .. " (" .. id .. suffix .. ")"
end

-- One line with every goal:
-- "Goals: honor 25000, Stormpike Guard (730, automatic) to Exalted, PvP rank next."
-- context is the one of Goals.Command.
function Goals.Describe(goals, context)
	context = type(context) == "table" and context or {}
	local reputation
	if goals.faction ~= nil then
		reputation = factionLabel(goals.faction, context)
	else
		local id = Reputation.DefaultFaction(context.matches, context.side)
		if id ~= nil then
			reputation = factionLabel(id, context, "automatic")
		else
			reputation = "the automatic faction"
		end
	end
	local rank = goals.rankTarget ~= nil and tostring(goals.rankTarget) or "next"
	return string.format(
		"Goals: honor %d, %s to %s, PvP rank %s.",
		goals.honorTarget,
		reputation,
		capitalised(goals.standing),
		rank
	)
end

-- Runs "/bgl goal <args>" on db and returns the chat lines: what changed (or why nothing
-- did), then the goals. db.settings.goals is created and repaired by Schema.GoalSettings.
-- context = { maxHonor, side, matches, factionName = function(id) -> name or nil }, every
-- field optional: maxHonor the game's honor cap, side "Alliance" or "Horde", matches the
-- character's matches (for the automatic faction).
function Goals.Command(db, args, context)
	context = type(context) == "table" and context or {}
	local goals = Schema.GoalSettings(db, context.maxHonor)
	if goals == nil then
		return { "the saved data is not loaded yet." }
	end
	local what, value = string.match(args or "", "^%s*(%S*)%s*(.-)%s*$")
	what = string.lower(what)

	local message
	if what == "" then
		return { Goals.Describe(goals, context) }
	elseif what == "honor" then
		local amount = tonumber(value)
		if amount == nil or amount ~= amount or amount < 1 or amount == math.huge then
			return { "the honor target must be a number of at least 1, such as /bgl goal honor 15000." }
		end
		goals.honorTarget = math.floor(amount)
		Schema.GoalSettings(db, context.maxHonor)
		if goals.honorTarget < math.floor(amount) then
			message = string.format("honor target capped to the game's maximum, %d.", goals.honorTarget)
		else
			message = string.format("honor target set to %d.", goals.honorTarget)
		end
	elseif what == "faction" then
		if string.lower(value) == "auto" then
			goals.faction = nil
			message = "reputation faction set to automatic: the battleground faction with the most "
				.. "recorded reputation, else Alterac Valley's."
		else
			local id = tonumber(value)
			if id == nil or not Reputation.IsBattlegroundFaction(id) then
				return { "unknown battleground faction ID. Factions: " .. factionList() .. "; or auto." }
			end
			goals.faction = id
			message = "reputation faction set to " .. factionLabel(id, context) .. "."
		end
	elseif what == "standing" then
		local id = Schema.StandingId(value)
		if id == nil then
			return { "unknown standing. Standings: " .. table.concat(Schema.STANDINGS, ", ") .. "." }
		end
		goals.standing = Schema.STANDINGS[id]
		message = "reputation standing set to " .. capitalised(goals.standing) .. "."
	elseif what == "rank" then
		if string.lower(value) == "next" then
			goals.rankTarget = nil
			message = "PvP rank goal set to the next rank."
		else
			local level = tonumber(value)
			if level == nil or level ~= level or level < 1 or level > Schema.MAX_RANK or level ~= math.floor(level) then
				return { string.format("the PvP rank goal must be a rank from 1 to %d, or next.", Schema.MAX_RANK) }
			end
			goals.rankTarget = level
			message = string.format("PvP rank goal set to rank %d.", level)
		end
	else
		return { Goals.USAGE }
	end
	return { message, Goals.Describe(goals, context) }
end

-- Game glue ---------------------------------------------------------------------------

local function guarded(fn, ...)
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

-- What the game reports for Goals.Command: the honor cap, the side, the current
-- character's matches and the faction names.
local function gameContext(db)
	local tracker = ns.Tracker
	local key = ns.CurrentCharKey()
	local char = key and type(db.chars) == "table" and db.chars[key] or nil
	local matches = type(char) == "table" and type(char.matches) == "table" and char.matches or {}
	local side = guarded(UnitFactionGroup, "player")
	return {
		maxHonor = tracker and tracker.ReadHonorMax() or nil,
		side = (side == "Alliance" or side == "Horde") and side or nil,
		matches = matches,
		factionName = function(id)
			local reading = tracker and tracker.ReadReputation(id) or nil
			return reading and reading.name or nil
		end,
	}
end

ns.Slash.Register("goal", function(args)
	local db = ns.db
	if type(db) ~= "table" then
		ns.Print("the saved data is not loaded yet.")
		return
	end
	for i, line in ipairs(Goals.Command(db, args, gameContext(db))) do
		if i == 1 then
			ns.Print(line)
		else
			DEFAULT_CHAT_FRAME:AddMessage(line)
		end
	end
end)
