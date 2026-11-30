-- Game/Debug.lua — /bgl debug: raw battleground events and API values in chat.
--
-- Game integration layer, diagnostics only: the one place where the addon prints what
-- the game reports (AGENTS.md, Definition of Done). It answers the open questions of
-- ROADMAP.md (draw value, instance ID, honor currency, CreateLine) in the client before
-- the tracker relies on them. It records nothing and keeps no state but the setting.
--
--   /bgl debug        toggles settings.debug; while on, every event below prints a line
--   /bgl debug dump   prints a one-shot snapshot of the values, the scoreboard and honor
--
-- Every API is read through call(): a function the client lacks prints "n/a", one that
-- raises prints "error", and nothing here can raise a Lua error into the game.
local _, ns = ...

local Debug = {}
ns.Debug = Debug

local PREFIX = "|cffffcc00BGL debug|r: "

Debug.EVENTS = {
	"UPDATE_BATTLEFIELD_STATUS",
	"PLAYER_ENTERING_WORLD",
	"ZONE_CHANGED_NEW_AREA",
	"UPDATE_BATTLEFIELD_SCORE",
	"CHAT_MSG_BG_SYSTEM_NEUTRAL",
	"CHAT_MSG_BG_SYSTEM_HORDE",
	"CHAT_MSG_BG_SYSTEM_ALLIANCE",
	"CURRENCY_DISPLAY_UPDATE",
	"PLAYER_LEAVING_WORLD",
}

-- Honor currency IDs for C_CurrencyInfo.GetCurrencyInfo, in the order they are tried.
-- WoW Forever reports honor as 1792 ("Honor Points"), verified in game with this dump;
-- the old honor points (392) and the other retail honor currency (1901) stay as
-- fallbacks. The currency list scan below still names whichever one the client has.
Debug.HONOR_CURRENCY_IDS = { 1792, 392, 1901 }

-- Queue slots read when GetMaxBattlefieldID is missing.
local DEFAULT_QUEUE_SLOTS = 3

-- Strings longer than this are cut in the chat line.
local MAX_STRING = 60

local function out(text)
	DEFAULT_CHAT_FRAME:AddMessage(PREFIX .. text)
end

-- Prints one debug line, only while debug output is on: the printer the other game
-- files (Game/Tracker.lua) use for their diagnostics.
function Debug.Log(text)
	if Debug.IsOn() then
		out(tostring(text))
	end
end

-- Debug output is on only with a usable store whose setting is true.
function Debug.IsOn()
	local db = ns.db
	return db ~= nil and type(db.settings) == "table" and db.settings.debug == true
end

local function format(value)
	local kind = type(value)
	if kind == "string" then
		local cut = ""
		if #value > MAX_STRING then
			-- Cut on a UTF-8 character boundary: drop a lead byte and its continuation
			-- bytes left dangling at the end.
			value = string.gsub(string.sub(value, 1, MAX_STRING), "[\192-\255][\128-\191]*$", "")
			cut = "..."
		end
		-- Escape after the cut: chat messages carry |c colours and |H links, and an
		-- unescaped pipe would render as markup (or a half escape) instead of text.
		return '"' .. string.gsub(value, "|", "||") .. '"' .. cut
	elseif kind == "table" then
		-- One level only: enough for the info tables the C_ APIs return.
		local keys = {}
		for key in pairs(value) do
			keys[#keys + 1] = key
		end
		table.sort(keys, function(a, b)
			return tostring(a) < tostring(b)
		end)
		local parts = {}
		for _, key in ipairs(keys) do
			local item = value[key]
			parts[#parts + 1] = tostring(key) .. "=" .. (type(item) == "table" and "{...}" or format(item))
		end
		return "{" .. table.concat(parts, ", ") .. "}"
	end
	return tostring(value)
end

-- Joins the values, dropping trailing nils and empty strings (the chat events carry a
-- long tail of them). n is the value count, so a nil in the middle is kept.
local function join(n, ...)
	local values = { ... }
	while n > 0 and (values[n] == nil or values[n] == "") do
		n = n - 1
	end
	local parts = {}
	for i = 1, n do
		parts[i] = format(values[i])
	end
	return table.concat(parts, ", ")
end

-- Calls fn guarded. Returns ok (true, "n/a" or "error") and then fn's results.
local function call(fn, ...)
	if type(fn) ~= "function" then
		return "n/a"
	end
	local function collect(ok, ...)
		if not ok then
			return "error"
		end
		return true, ...
	end
	return collect(pcall(fn, ...))
end

-- fn's results as one string: "n/a", "error" or the joined values.
local function show(fn, ...)
	local function render(ok, ...)
		if ok ~= true then
			return ok
		end
		return "(" .. join(select("#", ...), ...) .. ")"
	end
	return render(call(fn, ...))
end

local function queueSlots()
	local ok, count = call(GetMaxBattlefieldID)
	if ok == true and type(count) == "number" and count >= 0 then
		return count
	end
	return DEFAULT_QUEUE_SLOTS
end

-- The values every line carries: winner, queue slots, instance, run time.
function Debug.Context()
	local parts = {
		"winner=" .. show(GetBattlefieldWinner),
		"inInstance=" .. show(IsInInstance),
		"runTime=" .. show(GetBattlefieldInstanceRunTime),
	}
	if type(GetBattlefieldStatus) ~= "function" then
		parts[#parts + 1] = "status=n/a"
	else
		for i = 1, queueSlots() do
			local ok, status, mapName, instanceID = call(GetBattlefieldStatus, i)
			if ok == true then
				parts[#parts + 1] = string.format("q%d=(%s)", i, join(3, status, mapName, instanceID))
			else
				parts[#parts + 1] = string.format("q%d=%s", i, ok)
			end
		end
	end
	return table.concat(parts, " ")
end

local function onEvent(event, ...)
	if not Debug.IsOn() then
		return
	end
	out(event .. " [" .. join(select("#", ...), ...) .. "] " .. Debug.Context())
end

for _, event in ipairs(Debug.EVENTS) do
	ns.On(event, onEvent)
end

local function present(fn)
	return type(fn) == "function" and "present" or "n/a"
end

local SCORE_FIELDS = { "name", "guid", "killingBlows", "honorableKills", "deaths", "honorGained" }

-- The scoreboard section of the dump: which readers exist, row 1 as each reader reports it
-- (the only other player's row ever printed), and how the tracker finds the own row.
local function dumpScoreboard()
	local ok, rows = call(GetNumBattlefieldScores)
	if ok ~= true then
		out("scoreboard: GetNumBattlefieldScores " .. ok)
		return
	end
	if type(rows) ~= "number" then
		out("scoreboard: GetNumBattlefieldScores returned " .. format(rows))
		return
	end
	local pvp = type(C_PvP) == "table" and C_PvP or nil
	local getScoreInfo = pvp and pvp.GetScoreInfo or nil
	out(
		string.format(
			"scoreboard: %d rows; C_PvP.GetScoreInfo %s, UnitGUID %s",
			rows,
			present(getScoreInfo),
			show(UnitGUID, "player")
		)
	)

	local legacy = present(GetBattlefieldScore)
	if rows >= 1 then
		local okRow = call(GetBattlefieldScore, 1)
		if okRow == "error" then
			legacy = "error"
		end
		out("scoreboard: GetBattlefieldScore(1) " .. show(GetBattlefieldScore, 1))
		local okInfo, info = call(getScoreInfo, 1)
		if okInfo == true and type(info) == "table" then
			local parts = {}
			for _, field in ipairs(SCORE_FIELDS) do
				parts[#parts + 1] = field .. "=" .. format(info[field])
			end
			out("scoreboard: C_PvP.GetScoreInfo(1) {" .. table.concat(parts, ", ") .. "}")
		else
			out("scoreboard: C_PvP.GetScoreInfo(1) " .. (okInfo == true and format(info) or okInfo))
		end
	end

	local tracker = ns.Tracker
	if tracker == nil or type(tracker.FindOwnScore) ~= "function" then
		out("scoreboard: own row lookup n/a (tracker not loaded)")
		return
	end
	local score, source, method, index, _, guid = tracker.FindOwnScore()
	if score ~= nil then
		out(
			string.format(
				"scoreboard: own row %d of %d found by %s (%s): %s, honor %s, row guid %s",
				index,
				rows,
				tostring(source),
				tostring(method),
				join(3, score.killingBlows, score.honorableKills, score.deaths),
				format(score.honorGained),
				format(guid)
			)
		)
		return
	end
	out(
		string.format(
			"scoreboard: own row not found among %d rows (C_PvP.GetScoreInfo %s, GetBattlefieldScore %s)",
			rows,
			present(getScoreInfo),
			legacy
		)
	)
end

local function dumpHonor()
	local currency = C_CurrencyInfo
	local getInfo = type(currency) == "table" and currency.GetCurrencyInfo or nil
	for _, id in ipairs(Debug.HONOR_CURRENCY_IDS) do
		out(string.format("honor: C_CurrencyInfo.GetCurrencyInfo(%d) %s", id, show(getInfo, id)))
	end

	-- The currency list names the honor currency whatever its ID: the link carries it.
	local listSize = type(currency) == "table" and currency.GetCurrencyListSize or nil
	local listInfo = type(currency) == "table" and currency.GetCurrencyListInfo or nil
	local listLink = type(currency) == "table" and currency.GetCurrencyListLink or nil
	local ok, size = call(listSize)
	if ok ~= true or type(size) ~= "number" then
		out("honor: C_CurrencyInfo.GetCurrencyListSize " .. (ok == true and format(size) or ok))
	else
		local found = 0
		for i = 1, size do
			local okInfo, info = call(listInfo, i)
			local name = okInfo == true and type(info) == "table" and info.name or nil
			if type(name) == "string" and string.find(string.lower(name), "honor", 1, true) then
				found = found + 1
				out(string.format("honor: currency list %d %s link=%s", i, format(info), show(listLink, i)))
			end
		end
		out(string.format("honor: %d of %d currency list entries match 'honor'", found, size))
	end

	out("honor: GetHonorCurrency " .. show(GetHonorCurrency))
	out("honor: GetPVPSessionStats " .. show(GetPVPSessionStats))
	out("honor: GetPVPLifetimeStats " .. show(GetPVPLifetimeStats))
end

local probeFrame

local function dumpCreateLine()
	if probeFrame == nil then
		local ok, frame = call(CreateFrame, "Frame")
		if ok ~= true or type(frame) ~= "table" then
			out("CreateLine: CreateFrame " .. (ok == true and format(frame) or ok))
			return
		end
		probeFrame = frame
	end
	out(
		string.format(
			"CreateLine: %s, CreateTexture: %s (on a Frame)",
			type(probeFrame.CreateLine) == "function" and "present" or "n/a",
			type(probeFrame.CreateTexture) == "function" and "present" or "n/a"
		)
	)
end

-- The events the client refused to register (Core.lua, ns.On): never logged.
function Debug.SkippedEvents()
	local skipped = ns.skippedEvents or {}
	if #skipped == 0 then
		return "events: every event registered"
	end
	return "events skipped (unknown to this client): " .. table.concat(skipped, ", ")
end

-- The one-shot snapshot of /bgl debug dump. It works with debug off and with
-- unusable saved data: it reads only the game.
function Debug.Dump()
	out("dump " .. Debug.Context())
	out(Debug.SkippedEvents())
	local key, source = ns.CurrentCharKey()
	out("character: key " .. format(key) .. " (realm source: " .. tostring(source) .. ")")
	dumpScoreboard()
	dumpHonor()
	dumpCreateLine()
end

local function command(args)
	local sub = string.lower(args or "")
	if sub == "dump" then
		Debug.Dump()
		return
	end
	if sub ~= "" then
		out("usage: /bgl debug (toggle the event log) or /bgl debug dump (one snapshot)")
		return
	end
	if not (ns.db and type(ns.db.settings) == "table") then
		out("cannot toggle: the saved data is unusable (" .. tostring(ns.dbError) .. "). /bgl debug dump still works.")
		return
	end
	ns.db.settings.debug = not Debug.IsOn()
	out(Debug.IsOn() and "on" or "off")
	if Debug.IsOn() then
		out(Debug.SkippedEvents())
	end
end

-- Exempt from the unusable-saved-data check: the dump only reads the game.
ns.Slash.Register("debug", command, true)
