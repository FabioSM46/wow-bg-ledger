-- Logic/Schema.lua — the shape of BGLedgerDB, its defaults and its migration chain.
--
-- Pure layer: no WoW API, no frame, no global. Core.lua hands it the saved table on
-- ADDON_LOADED and stores what comes back.
--
-- SavedVariables are a contract (AGENTS.md): every change to the stored shape bumps
-- VERSION and appends a step to Schema.migrations. A step only adds or derives fields;
-- it never deletes or rewrites a recorded match.
local _, ns = ...

local Schema = {}
ns.Schema = Schema

-- Logic/Result.lua owns the marks defaults (D3); BGLedger.toc loads it before this file.
local Result = assert(ns.Result, "Logic/Result.lua must be loaded before Logic/Schema.lua")

Schema.VERSION = 8

-- The tabs of the window (issue #20), in display order. The first one is the default.
-- Adding or reordering tabs needs no migration: a saved tab keeps its key, and one that is
-- not in this list reads as the first.
Schema.VALID_TABS = { "summary", "history", "charts", "trends", "goals", "rank" }

-- Where the window sits and which tab it shows. Returns a new table on every call.
local function windowDefaults()
	return { point = "CENTER", relativePoint = "CENTER", x = 0, y = 0, tab = Schema.VALID_TABS[1] }
end

-- Where the minimap button sits on the minimap edge, in degrees counter-clockwise from the
-- right (bottom left by default), and whether /bgl minimap hid it. The same default as
-- MinimapPosition.DEFAULT_ANGLE (Logic/MinimapPosition.lua); a spec keeps the two equal.
Schema.MINIMAP_DEFAULT_ANGLE = 225

-- Returns a new table on every call.
local function minimapDefaults()
	return { angle = Schema.MINIMAP_DEFAULT_ANGLE, hidden = false }
end

-- The reputation standings, indexed by the game's standing ID (1 Hated .. 8 Exalted, the
-- reaction Tracker.ReadReputation reports). settings.goals.standing holds one of these names.
Schema.STANDINGS = { "hated", "hostile", "unfriendly", "neutral", "friendly", "honored", "revered", "exalted" }

-- The goals of the Goals tab (issue #80): the honor target is the honor cap of WoW Forever
-- (the maxQuantity of currency 1792), the standing the top one.
Schema.DEFAULT_HONOR_TARGET = 25000
Schema.DEFAULT_STANDING = "exalted"

-- The highest Season PvP rank (maxLevel of the rank's renown on WoW Forever, issue #113):
-- the bound of settings.goals.rankTarget.
Schema.MAX_RANK = 14

-- Returns a new table on every call. faction is absent: nil means "the battleground faction
-- of the player's side with the most recorded reputation, else Alterac Valley's"
-- (Reputation.DefaultFaction).
local function goalsDefaults()
	return { honorTarget = Schema.DEFAULT_HONOR_TARGET, standing = Schema.DEFAULT_STANDING }
end

-- One account-wide store, matches kept per character (D9).
--
-- v8:
--   {
--     schemaVersion = 8,
--     settings = {
--       marks = { win = 3, draw = 1, loss = 1, left = 0 },   -- D3, Result.DEFAULT_MARKS
--       winrateCountsDrawsAndLeaves = true,                  -- D5
--       debug = false,
--       window = { point = "CENTER", relativePoint = "CENTER", x = 0, y = 0, tab = "history" },
--       minimap = { angle = 225, hidden = false },           -- D12
--       goals = { honorTarget = 25000, faction = nil, standing = "exalted",  -- issue #80
--                 rankTarget = nil },                                       -- issue #114
--     },
--     chars = { ["Name-Realm"] = { matches = {}, open = nil, turnins = {} } },
--   }
--
-- A match record (Logic/Session.lua) may carry score.honorGained, the scoreboard's own
-- Honor value for the player's row (D11), and since v5 reputationBefore and reputation,
-- { [factionId] = number }: the battleground's reputation on entering and the gain after
-- the end (Logic/Reputation.lua, issue #78).
--
-- turnins (since v7, issue #69) is a dense array of the character's battleground mark
-- turn-ins, oldest first, each the record Logic/TurnIns.lua builds:
--   { at, questId, marks = { [itemId] = n }, honor, reputation = { [factionId] = n } }
--
-- settings.goals.rankTarget (issue #114) is optional and nil by default (the next rank), so
-- it came with v8 and needs no step of its own.
--
-- A match record since v8 may also carry rankBefore and rankAfter, the Season PvP rank on
-- entering and after the end (Logic/Rank.lua, issue #113).
--
-- v7: the same as v8; its match records have no rankBefore and no rankAfter.
-- v6: the same as v7 without turnins.
-- v5: the same as v6 without settings.goals.
-- v4: the same as v5; its match records have no reputationBefore and no reputation.
-- v3: the same as v4 without settings.minimap.
-- v2: the same as v3; its match records have no score.honorGained.
-- v1: the same as v2 without settings.window.
--
-- Returns a new table on every call: the marks are copied, never Result.DEFAULT_MARKS itself.
function Schema.Defaults()
	local marks = {}
	for result, value in pairs(Result.DEFAULT_MARKS) do
		marks[result] = value
	end
	return {
		schemaVersion = Schema.VERSION,
		settings = {
			marks = marks,
			winrateCountsDrawsAndLeaves = true,
			debug = false,
			window = windowDefaults(),
			minimap = minimapDefaults(),
			goals = goalsDefaults(),
		},
		chars = {},
	}
end

-- Copies every default the target lacks, recursing into tables both sides hold.
-- An existing value is kept, with one exception: where the defaults hold a table (the
-- containers settings, settings.marks, chars) and the store holds something else, the
-- container is rebuilt. A scalar there holds no recorded match, and leaving it would make
-- every reader of ns.db fail; a real matches list is always a table and is never touched.
local function fillMissing(target, defaults)
	for key, value in pairs(defaults) do
		local current = target[key]
		if current == nil or (type(value) == "table" and type(current) ~= "table") then
			if type(value) == "table" then
				local copy = {}
				fillMissing(copy, value)
				target[key] = copy
			else
				target[key] = value
			end
		elseif type(current) == "table" and type(value) == "table" then
			fillMissing(current, value)
		end
	end
end

-- Schema.migrations[n] upgrades a store at version n - 1 to version n, in place.
-- Core.lua never calls a step directly: Schema.Migrate runs the chain.
Schema.migrations = {
	-- 0 -> 1: bootstrap. A first install (nil or an empty table) becomes a v1 store.
	[1] = function(db)
		fillMissing(db, Schema.Defaults())
	end,
	-- 1 -> 2: settings.window, where the window sits and which tab it shows. Only that
	-- field is added; every other field, the matches and the open match included, stays
	-- as it was.
	[2] = function(db)
		fillMissing(db, { settings = { window = windowDefaults() } })
	end,
	-- 2 -> 3: a match record may carry score.honorGained (D11). Nothing is added to the
	-- store: the scoreboard of an old match is gone, so no value is invented for it, and
	-- Stats.MatchHonor reads its honorBefore/honorAfter. Every match, open match
	-- and setting stays exactly as it was; only the version moves, so a build older than
	-- this one reports the store as newer and leaves it untouched.
	[3] = function() end,
	-- 3 -> 4: settings.minimap, where the minimap button sits and whether it is hidden
	-- (D12). Only that field is added; every match, open match and other setting stays as
	-- it was.
	[4] = function(db)
		fillMissing(db, { settings = { minimap = minimapDefaults() } })
	end,
	-- 4 -> 5: a match record may carry reputationBefore and reputation (issue #78). Nothing
	-- is added to the store: the reputation before an old match was never read, so no gain
	-- is invented for it. Every match, open match and setting stays exactly as it was; only
	-- the version moves, so a build older than this one reports the store as newer and
	-- leaves it untouched.
	[5] = function() end,
	-- 5 -> 6: settings.goals, the honor target and the reputation goal of the Goals tab
	-- (issue #80). Only that field is added; every match, open match and other setting
	-- stays as it was.
	[6] = function(db)
		fillMissing(db, { settings = { goals = goalsDefaults() } })
	end,
	-- 6 -> 7: an empty turnins array on every character entry, for the mark turn-ins
	-- recorded from now on (issue #69). No turn-in is invented for the past. Every match,
	-- open match and setting stays exactly as it was; an entry that is not a table holds
	-- no match and is left as it is (EnsureChar skips it too).
	[7] = function(db)
		if type(db.chars) ~= "table" then
			return
		end
		for _, char in pairs(db.chars) do
			if type(char) == "table" and type(char.turnins) ~= "table" then
				char.turnins = {}
			end
		end
	end,
	-- 7 -> 8: match records may carry rankBefore and rankAfter from now on (issue #113).
	-- No rank is invented for the past: every match, open match, turn-in and setting stays
	-- exactly as it was; only the version moves, so a build older than this one reports the
	-- store as newer and leaves it untouched.
	[8] = function() end,
}

-- Brings a saved store up to Schema.VERSION.
--
-- Returns the store and, when it could not be used, a one-line reason. A store it
-- cannot read (not a table, an unreadable version, a version newer than this addon)
-- is returned untouched with the reason: it is never wiped, so a downgrade or a
-- corrupt file loses nothing.
function Schema.Migrate(db)
	if db == nil then
		db = {}
	end
	if type(db) ~= "table" then
		return db, "the saved data is not a table; it was left untouched"
	end

	local version = db.schemaVersion
	if version == nil then
		version = 0
	end
	if type(version) ~= "number" or version < 0 or version ~= math.floor(version) then
		return db, "the saved data has an unreadable schema version; it was left untouched"
	end
	if version > Schema.VERSION then
		return db,
			string.format(
				"the saved data has schema version %d, newer than this addon (%d); it was left untouched",
				version,
				Schema.VERSION
			)
	end

	for step = version + 1, Schema.VERSION do
		Schema.migrations[step](db)
		db.schemaVersion = step
	end
	-- A setting added to the defaults without a shape change reaches old stores here.
	fillMissing(db, Schema.Defaults())
	return db, nil
end

-- The nine frame anchor points, the only values SetPoint accepts for point and
-- relativePoint: anything else makes the window fail when it is created.
local VALID_POINTS = {
	TOPLEFT = true,
	TOP = true,
	TOPRIGHT = true,
	LEFT = true,
	CENTER = true,
	RIGHT = true,
	BOTTOMLEFT = true,
	BOTTOM = true,
	BOTTOMRIGHT = true,
}

-- Returns db.settings.window, creating it (and settings) from the defaults when missing
-- or not a table. A field of the wrong type, an anchor that is not one of the nine frame
-- points, or a tab outside Schema.VALID_TABS, is reset
-- to its default in place, so the window can read every field without checking it.
-- Returns nil when db is not a table.
function Schema.WindowSettings(db)
	if type(db) ~= "table" then
		return nil
	end
	if type(db.settings) ~= "table" then
		db.settings = {}
	end
	local window = db.settings.window
	if type(window) ~= "table" then
		window = windowDefaults()
		db.settings.window = window
	end

	local defaults = windowDefaults()
	for _, key in ipairs({ "point", "relativePoint" }) do
		if not VALID_POINTS[window[key]] then
			window[key] = defaults[key]
		end
	end
	for _, key in ipairs({ "x", "y" }) do
		local value = window[key]
		-- value ~= value is NaN, which no frame can be anchored at.
		if type(value) ~= "number" or value ~= value or value == math.huge or value == -math.huge then
			window[key] = defaults[key]
		end
	end
	local known = false
	for _, tab in ipairs(Schema.VALID_TABS) do
		if window.tab == tab then
			known = true
			break
		end
	end
	if not known then
		window.tab = defaults.tab
	end
	return window
end

local function finiteNumber(value)
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

-- Returns db.settings.minimap, creating it (and settings) from the defaults when missing
-- or not a table. An angle that is not a finite number, or a hidden flag that is not a
-- boolean, is reset to its default in place, so the button can read both without checking
-- them. Returns nil when db is not a table.
function Schema.MinimapSettings(db)
	if type(db) ~= "table" then
		return nil
	end
	if type(db.settings) ~= "table" then
		db.settings = {}
	end
	local minimap = db.settings.minimap
	if type(minimap) ~= "table" then
		minimap = minimapDefaults()
		db.settings.minimap = minimap
	end
	if not finiteNumber(minimap.angle) then
		minimap.angle = Schema.MINIMAP_DEFAULT_ANGLE
	end
	if type(minimap.hidden) ~= "boolean" then
		minimap.hidden = false
	end
	return minimap
end

-- The standing ID (1 Hated .. 8 Exalted) of a standing name of Schema.STANDINGS, in any
-- letter case, or nil for anything else.
function Schema.StandingId(name)
	if type(name) ~= "string" then
		return nil
	end
	name = string.lower(name)
	for id, standing in ipairs(Schema.STANDINGS) do
		if standing == name then
			return id
		end
	end
	return nil
end

-- Returns db.settings.goals, creating it from the defaults when missing or not a table, and
-- resetting invalid values in place, so the Goals tab can read every field without checking
-- it. A settings that is not a table becomes a table holding only goals, as in
-- WindowSettings and MinimapSettings: Schema.Migrate fills every other missing setting on
-- every load (its final fillMissing), whatever the stored version.
--   honorTarget  a whole number of at least 1 (a fraction is rounded down); anything else,
--                a non-positive value included, becomes Schema.DEFAULT_HONOR_TARGET. When
--                maxHonor, the game's honor cap, is a positive number, a target above it
--                is capped to it (the game reports the cap: Tracker.ReadHonorMax).
--   faction      a positive whole faction ID, or nil (automatic, Reputation.DefaultFaction)
--   standing     a name of Schema.STANDINGS, stored in lower case; anything else becomes
--                Schema.DEFAULT_STANDING
--   rankTarget   the Season PvP rank to reach (issue #114): a whole number from 1 to
--                Schema.MAX_RANK, or nil (the next rank); anything else becomes nil
-- Returns nil when db is not a table.
function Schema.GoalSettings(db, maxHonor)
	if type(db) ~= "table" then
		return nil
	end
	if type(db.settings) ~= "table" then
		db.settings = {}
	end
	local goals = db.settings.goals
	if type(goals) ~= "table" then
		goals = goalsDefaults()
		db.settings.goals = goals
	end

	local target = goals.honorTarget
	if finiteNumber(target) then
		target = math.floor(target)
	end
	if not finiteNumber(target) or target < 1 then
		target = Schema.DEFAULT_HONOR_TARGET
	end
	if finiteNumber(maxHonor) and maxHonor >= 1 and target > maxHonor then
		target = math.floor(maxHonor)
	end
	goals.honorTarget = target

	local faction = goals.faction
	if not finiteNumber(faction) or faction < 1 or faction ~= math.floor(faction) then
		goals.faction = nil
	end

	local standing = Schema.StandingId(goals.standing)
	goals.standing = standing and Schema.STANDINGS[standing] or Schema.DEFAULT_STANDING

	local rank = goals.rankTarget
	if not finiteNumber(rank) or rank < 1 or rank > Schema.MAX_RANK or rank ~= math.floor(rank) then
		goals.rankTarget = nil
	end
	return goals
end

-- "Name-Realm", the key of a character in db.chars (D9). A missing or empty realm gives
-- the name alone: WoW Forever reports no realm name (issue #37). Returns nil when the name
-- is missing or empty: during a loading screen the game can report none.
function Schema.CharKey(name, realm)
	if type(name) ~= "string" or name == "" then
		return nil
	end
	if type(realm) ~= "string" or realm == "" then
		return name
	end
	return name .. "-" .. realm
end

-- Returns the entry of a character, creating it on first use. An existing entry is
-- reused as it is; only a missing matches list or turnins list is added.
function Schema.EnsureChar(db, key)
	if type(db) ~= "table" or type(key) ~= "string" or key == "" then
		return nil
	end
	if type(db.chars) ~= "table" then
		db.chars = {}
	end
	local char = db.chars[key]
	if char == nil then
		char = { matches = {}, turnins = {} }
		db.chars[key] = char
	elseif type(char) ~= "table" then
		return nil
	else
		if char.matches == nil then
			char.matches = {}
		end
		if char.turnins == nil then
			char.turnins = {}
		end
	end
	return char
end
