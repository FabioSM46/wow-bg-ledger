-- Game/Debug.lua — /bgl debug: raw battleground events and API values in chat.
--
-- Game integration layer, diagnostics only: the one place where the addon prints what
-- the game reports (AGENTS.md, Definition of Done). It answers the open questions of
-- ROADMAP.md (draw value, instance ID, honor currency, CreateLine, mark turn-ins) in the
-- client before the tracker relies on them. It records nothing and keeps no state but the
-- setting.
--
--   /bgl debug        toggles settings.debug; while on, every event below prints a line
--   /bgl debug dump   prints a one-shot snapshot of the values, the scoreboard, honor, the
--                     Season PvP rank, the battleground marks in the bags and the
--                     battleground reputations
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

-- The events around a quest turn-in (issue #68): logged with their arguments only, not the
-- battlefield context. QUEST_TURNED_IN also prints the mark counts and the honor.
Debug.TURN_IN_EVENTS = {
	"QUEST_TURNED_IN",
	"QUEST_COMPLETE",
	"CHAT_MSG_COMBAT_FACTION_CHANGE",
	"UPDATE_FACTION",
	"BAG_UPDATE_DELAYED",
}

-- Battleground mark items: Alterac Valley, Warsong Gulch and Arathi Basin Mark of Honor.
-- The bag scan of the dump finds any other "Mark of Honor" (a Darkspear Islands one).
Debug.MARK_ITEM_IDS = { 20560, 20558, 20559 }
local MARK_NAME = "mark of honor"

-- Battleground factions: Stormpike Guard, Frostwolf Clan, Silverwing Sentinels, Warsong
-- Outriders, League of Arathor, The Defilers. The reputation list scan finds the others.
Debug.BG_FACTION_IDS = { 730, 729, 890, 889, 509, 510 }

-- Bags scanned for marks: the backpack (0) and the four bag slots.
local BAG_IDS = { 0, 1, 2, 3, 4 }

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

-- What the dump prints for a secret value: while a battleground is in progress the client
-- hands addons the scoreboard GUIDs and score columns as secret values, which can be passed
-- around but not measured, cut or searched (verified in game: #value raised "attempt to get
-- length of local 'value' (a secret string value ...)" and stopped the dump).
Debug.SECRET = "<secret>"

-- Whether the client marks value as secret (issecretvalue, guarded: older clients lack it).
local function isSecret(value)
	if type(issecretvalue) ~= "function" then
		return false
	end
	local ok, secret = pcall(issecretvalue, value)
	return ok and secret == true
end

-- A string as the dump prints it: quoted, cut to MAX_STRING characters, pipes escaped.
local function formatString(value)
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
end

local function format(value)
	if isSecret(value) then
		return Debug.SECRET
	end
	local kind = type(value)
	if kind == "string" then
		-- Any other string the client refuses to measure or cut is printed the same way,
		-- so one protected value never stops the rest of the dump.
		local ok, text = pcall(formatString, value)
		return ok and text or Debug.SECRET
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

-- The first of the readers that answers with a value of the wanted type. Returns the value
-- and the reader's label, or nil and "n/a" / "error" (error when one raised and none
-- answered) / "nil" (one answered with nothing usable).
local function firstAnswer(kind, readers, ...)
	local status = "n/a"
	for _, reader in ipairs(readers) do
		local ok, value = call(reader.fn, ...)
		if ok == true and type(value) == kind then
			return value, reader.label
		end
		if ok == "error" then
			status = "error"
		elseif ok == true and status == "n/a" then
			status = "nil"
		end
	end
	return nil, status
end

local function itemApi()
	return type(C_Item) == "table" and C_Item or {}
end

local function itemName(id)
	local item = itemApi()
	local name, source = firstAnswer("string", {
		{ fn = item.GetItemNameByID, label = "C_Item" },
		{ fn = GetItemInfo, label = "GetItemInfo" },
	}, id)
	return name and format(name) or "name " .. source
end

local function itemCount(id)
	local count, source = firstAnswer("number", {
		{ fn = GetItemCount, label = "GetItemCount" },
		{ fn = itemApi().GetItemCount, label = "C_Item" },
	}, id)
	return count and tostring(count) or source
end

-- "20560=3, 20558=0, 20559=n/a": the candidate marks in the bags.
function Debug.MarkCounts()
	local parts = {}
	for _, id in ipairs(Debug.MARK_ITEM_IDS) do
		parts[#parts + 1] = id .. "=" .. itemCount(id)
	end
	return table.concat(parts, ", ")
end

local function onTurnInEvent(event, ...)
	if not Debug.IsOn() then
		return
	end
	local line = event .. " [" .. join(select("#", ...), ...) .. "]"
	if event == "QUEST_TURNED_IN" then
		local tracker = ns.Tracker
		local readHonor = tracker and tracker.ReadHonor or nil
		local ok, honor = call(readHonor)
		line = line .. " marks " .. Debug.MarkCounts() .. "; honor " .. (ok == true and format(honor) or ok)
	end
	out(line)
end

for _, event in ipairs(Debug.TURN_IN_EVENTS) do
	ns.On(event, onTurnInEvent)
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

-- The Season PvP rank (issue #113): the raw renown progress of the rank's faction, then the
-- reading the tracker records (Tracker.ReadRank), with the totals it derives.
local function dumpRank()
	local id = ns.Rank and ns.Rank.FACTION_ID or 2800
	local api = type(C_MajorFactions) == "table" and C_MajorFactions or nil
	local progressInfo = api and api.GetMajorFactionProgressionInfo or nil
	local totalFor = api and api.GetTotalReputationForRenownLevel or nil
	out(string.format("rank: C_MajorFactions.GetMajorFactionProgressionInfo(%d) %s", id, show(progressInfo, id)))
	local tracker = ns.Tracker
	local reading = tracker and tracker.ReadRank and tracker.ReadRank() or nil
	if type(reading) ~= "table" then
		out(
			"rank: no reading (GetTotalReputationForRenownLevel "
				.. (type(totalFor) == "function" and "present" or "n/a")
				.. ")"
		)
		return
	end
	out(
		string.format(
			"rank: level=%s earned=%s threshold=%s total=%s weekMax=%s weekCapTotal=%s max=%s",
			format(reading.level),
			format(reading.earned),
			format(reading.threshold),
			format(reading.total),
			format(reading.weekMaxLevel),
			format(reading.weekCapTotal),
			format(reading.maxLevel)
		)
	)
end

-- The container API: C_Container on modern clients, the legacy globals otherwise.
-- Returns its label, the slot counter and a reader of (itemID, link) for a slot.
local function containerApi()
	local container = type(C_Container) == "table" and C_Container or nil
	if container and type(container.GetContainerNumSlots) == "function" then
		return "C_Container",
			container.GetContainerNumSlots,
			function(bag, slot)
				local ok, info = call(container.GetContainerItemInfo, bag, slot)
				if ok == true and type(info) == "table" then
					return info.itemID, info.hyperlink
				end
			end
	end
	if type(GetContainerNumSlots) == "function" then
		return "GetContainerNumSlots",
			GetContainerNumSlots,
			function(bag, slot)
				local ok, link = call(GetContainerItemLink, bag, slot)
				if ok == true and type(link) == "string" then
					return tonumber(string.match(link, "item:(%d+)")), link
				end
			end
	end
	return nil
end

-- The bag scan: one line per item whose name contains "Mark of Honor" and that is not a
-- candidate, then a summary line. No other bag item is ever printed.
local function scanBagsForMarks()
	local label, numSlots, readSlot = containerApi()
	if label == nil then
		out("marks: bag scan n/a (no container API)")
		return
	end
	local known, seen, slots, found = {}, {}, 0, 0
	for _, id in ipairs(Debug.MARK_ITEM_IDS) do
		known[id] = true
	end
	for _, bag in ipairs(BAG_IDS) do
		local ok, count = call(numSlots, bag)
		for slot = 1, (ok == true and type(count) == "number") and count or 0 do
			slots = slots + 1
			local id, link = readSlot(bag, slot)
			if type(id) == "number" and not known[id] and not seen[id] then
				local name = type(link) == "string" and string.match(link, "%[(.-)%]") or nil
				if name == nil then
					local okName, byId = call(itemApi().GetItemNameByID, id)
					name = okName == true and byId or nil
				end
				if type(name) == "string" and string.find(string.lower(name), MARK_NAME, 1, true) then
					seen[id] = true
					found = found + 1
					out(string.format("mark: %d %s count %s (bag scan)", id, format(name), itemCount(id)))
				end
			end
		end
	end
	out(string.format("marks: bag scan via %s, %d slots, %d other marks", label, slots, found))
end

local function dumpMarks()
	for _, id in ipairs(Debug.MARK_ITEM_IDS) do
		out(string.format("mark: %d %s count %s", id, itemName(id), itemCount(id)))
	end
	scanBagsForMarks()
end

local function reputationApi()
	return type(C_Reputation) == "table" and C_Reputation or {}
end

-- One faction's values: C_Reputation's table (name, reaction, standing, thresholds), or the
-- legacy GetFactionInfoByID (name, standingID, barMin, barMax, barValue).
local function factionLine(id)
	local ok, data = call(reputationApi().GetFactionDataByID, id)
	if ok == true and type(data) == "table" then
		return string.format(
			"C_Reputation %s reaction %s standing %s (%s-%s)",
			format(data.name),
			format(data.reaction),
			format(data.currentStanding),
			format(data.currentReactionThreshold),
			format(data.nextReactionThreshold)
		)
	end
	local modern = ok == true and "nil" or ok
	local okLegacy, name, _, standing, barMin, barMax, value = call(GetFactionInfoByID, id)
	if okLegacy ~= true then
		return "C_Reputation " .. modern .. ", GetFactionInfoByID " .. okLegacy
	end
	return "GetFactionInfoByID (" .. join(5, name, standing, barMin, barMax, value) .. ")"
end

-- A candidate faction's name through whichever API answers, or nil.
local function factionName(id)
	local ok, data = call(reputationApi().GetFactionDataByID, id)
	if ok == true and type(data) == "table" and type(data.name) == "string" then
		return data.name
	end
	local okLegacy, name = call(GetFactionInfoByID, id)
	if okLegacy == true and type(name) == "string" then
		return name
	end
end

-- A reputation list entry as (name, factionID, isHeader, standing, value), or nil.
local function factionEntry(i)
	local okData, data = call(reputationApi().GetFactionDataByIndex, i)
	if okData == true and type(data) == "table" then
		return data.name, data.factionID, data.isHeader, data.reaction, data.currentStanding
	end
	local ok, name, _, standing, _, _, value, _, _, isHeader, _, _, _, _, factionID = call(GetFactionInfo, i)
	if ok == true then
		return name, factionID, isHeader, standing, value
	end
end

local function looksLikeBattleground(name, header)
	local lower = string.lower(name)
	return string.find(lower, "darkspear", 1, true) ~= nil
		or string.find(lower, "island", 1, true) ~= nil
		or (header ~= nil and string.find(string.lower(header), "forces", 1, true) ~= nil)
end

-- The reputation list scan: factions under an "Alliance/Horde Forces" header or named like
-- the Darkspear Islands, other than the candidates. Candidates are excluded by ID and by
-- name: an older GetFactionInfo returns no factionID. Collapsed headers hide their factions.
local function scanReputationList()
	local count, source = firstAnswer("number", {
		{ fn = reputationApi().GetNumFactions, label = "C_Reputation" },
		{ fn = GetNumFactions, label = "GetNumFactions" },
	})
	if count == nil then
		out("faction: reputation list " .. source)
		return
	end
	local known, knownName, header, found = {}, {}, nil, 0
	for _, id in ipairs(Debug.BG_FACTION_IDS) do
		known[id] = true
		local name = factionName(id)
		if name ~= nil then
			knownName[string.lower(name)] = true
		end
	end
	for i = 1, count do
		local name, id, isHeader, standing, value = factionEntry(i)
		if type(name) == "string" then
			if isHeader then
				header = name
			elseif not known[id] and not knownName[string.lower(name)] and looksLikeBattleground(name, header) then
				found = found + 1
				out(
					string.format(
						"faction: list %d %s id %s under %s (%s)",
						i,
						format(name),
						format(id),
						format(header),
						join(2, standing, value)
					)
				)
			end
		end
	end
	out(string.format("faction: reputation list via %s, %d entries, %d other matches", source, count, found))
end

local function dumpFactions()
	for _, id in ipairs(Debug.BG_FACTION_IDS) do
		out(string.format("faction: %d %s", id, factionLine(id)))
	end
	scanReputationList()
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
	dumpRank()
	dumpMarks()
	dumpFactions()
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
