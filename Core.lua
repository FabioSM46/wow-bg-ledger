-- Core.lua — the event dispatcher and the loading of BGLedgerDB.
--
-- Game integration layer. One frame receives every event the addon listens to and
-- hands it to the handlers registered with ns.On.
local addonName, ns = ...

local frame = CreateFrame("Frame")
local handlers = {}

-- Events the client refused to register, in the order they were refused: shown by
-- /bgl debug. Their handlers are kept but never run.
ns.skippedEvents = {}

-- Registers handler(event, ...) for a game event. Several handlers can share an event;
-- they run in registration order, with the event's arguments as the game reports them.
-- A handler that raises is reported through the game's error handler and does not stop
-- the handlers after it: an error in one path (debug output, say) must never keep the
-- tracker from seeing the event.
-- The client raises on an event it does not know; that must not stop the file loading,
-- so the event is skipped and listed in ns.skippedEvents. Returns false when skipped.
function ns.On(event, handler)
	local list = handlers[event]
	if list == nil then
		list = { registered = pcall(frame.RegisterEvent, frame, event) }
		handlers[event] = list
		if not list.registered then
			ns.skippedEvents[#ns.skippedEvents + 1] = event
		end
	end
	list[#list + 1] = handler
	return list.registered
end

frame:SetScript("OnEvent", function(_, event, ...)
	local list = handlers[event]
	if list == nil then
		return
	end
	-- The count is read once: a handler registered during dispatch runs from the next event.
	for i = 1, #list do
		local ok, err = pcall(list[i], event, ...)
		if not ok and type(geterrorhandler) == "function" then
			pcall(geterrorhandler(), err)
		end
	end
end)

-- Addon-internal messages: the game integration announces that something changed and the
-- views listen, so the game layer never calls a view directly.
--
--   ns.Listen(message, fn)   fn(message, ...) runs on every ns.Notify(message, ...)
--   ns.Notify(message, ...)  runs the listeners in registration order
--
-- Messages: "matchesChanged" (Game/Tracker.lua, after a match is opened, continued,
-- closed or its honor updated), "turninsChanged" (Game/TurnIns.lua, after a mark turn-in is
-- recorded). A listener that raises is reported through the game's
-- error handler and does not stop the others, nor the caller: a view bug must never stop
-- a match from being recorded.
local listeners = {}

function ns.Listen(message, fn)
	local list = listeners[message]
	if list == nil then
		list = {}
		listeners[message] = list
	end
	list[#list + 1] = fn
end

function ns.Notify(message, ...)
	local list = listeners[message]
	if list == nil then
		return
	end
	for i = 1, #list do
		local ok, err = pcall(list[i], message, ...)
		if not ok and type(geterrorhandler) == "function" then
			pcall(geterrorhandler(), err)
		end
	end
end

-- One line in the default chat frame, prefixed with the addon name.
function ns.Print(message)
	DEFAULT_CHAT_FRAME:AddMessage("|cff33ff99BG Ledger|r: " .. tostring(message))
end

-- ns.db is the migrated store, set while this addon's ADDON_LOADED is dispatched, so
-- handlers of later events (PLAYER_LOGIN onwards) can read it. When the saved data
-- cannot be used, ns.db stays nil and ns.dbError holds the reason: the data is kept
-- as it is and nothing is recorded in this session.
ns.On("ADDON_LOADED", function(_, loaded)
	if loaded ~= addonName or ns.db ~= nil or ns.dbError ~= nil then
		return
	end
	local db, problem = ns.Schema.Migrate(BGLedgerDB)
	if problem ~= nil then
		ns.dbError = problem
		ns.Print("cannot use the saved data: " .. problem .. ". Nothing will be recorded until it is fixed.")
		return
	end
	BGLedgerDB = db
	ns.db = db
end)

-- The current character, read in one place for the tracker, the debug dump and the views.
-- Every source is guarded: any of them may be missing, raise or report "" on WoW Forever,
-- where GetRealmName() answers "" (issue #37). The realm is the first non-empty answer of
-- the sources below, in order; without one the key is the name alone (Logic/Schema.lua,
-- Schema.CharKey).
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

local function nonEmpty(value)
	if type(value) == "string" and value ~= "" then
		return value
	end
	return nil
end

local REALM_SOURCES = {
	{
		"GetRealmName",
		function()
			return guarded(GetRealmName)
		end,
	},
	{
		"GetNormalizedRealmName",
		function()
			return guarded(GetNormalizedRealmName)
		end,
	},
	{
		"UnitFullName",
		function()
			local _, realm = guarded(UnitFullName, "player")
			return realm
		end,
	},
}

-- Returns name, realm, source: the player's name (nil during a loading screen), the realm
-- (nil when no source names one) and the name of the source that answered, or "none".
function ns.CurrentCharacter()
	local name = nonEmpty(guarded(UnitName, "player"))
	for _, source in ipairs(REALM_SOURCES) do
		local realm = nonEmpty(source[2]())
		if realm ~= nil then
			return name, realm, source[1]
		end
	end
	return name, nil, "none"
end

-- Returns key, source: the key of the current character in db.chars ("Name-Realm", or
-- "Name" when no realm source answers; nil without a name) and the realm source.
function ns.CurrentCharKey()
	local name, realm, source = ns.CurrentCharacter()
	local schema = ns.Schema
	local key = schema ~= nil and schema.CharKey(name, realm) or nil
	return key, source
end
