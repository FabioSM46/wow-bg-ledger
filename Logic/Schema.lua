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

Schema.VERSION = 1

-- One account-wide store, matches kept per character (D9).
--
-- v1:
--   {
--     schemaVersion = 1,
--     settings = {
--       marks = { win = 3, draw = 1, loss = 1, left = 0 },   -- D3, Result.DEFAULT_MARKS
--       winrateCountsDrawsAndLeaves = true,                  -- D5
--       debug = false,
--     },
--     chars = { ["Name-Realm"] = { matches = {}, open = nil } },
--   }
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

-- "Name-Realm", the key of a character in db.chars. Returns nil when either part is
-- missing or empty: during a loading screen the game can report neither.
function Schema.CharKey(name, realm)
	if type(name) ~= "string" or name == "" or type(realm) ~= "string" or realm == "" then
		return nil
	end
	return name .. "-" .. realm
end

-- Returns the entry of a character, creating it on first use. An existing entry is
-- reused as it is; only a missing matches list is added.
function Schema.EnsureChar(db, key)
	if type(db) ~= "table" or type(key) ~= "string" or key == "" then
		return nil
	end
	if type(db.chars) ~= "table" then
		db.chars = {}
	end
	local char = db.chars[key]
	if char == nil then
		char = { matches = {} }
		db.chars[key] = char
	elseif type(char) ~= "table" then
		return nil
	elseif char.matches == nil then
		char.matches = {}
	end
	return char
end
