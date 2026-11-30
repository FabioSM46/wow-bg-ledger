-- Views/Chat.lua — /bgl: a short summary of the current character's battlegrounds in chat.
--
-- Views layer: it reads the store and the results of ns.Stats and turns them into chat
-- lines. It computes no number itself (AGENTS.md: "A number shown anywhere is computed in
-- layer 1"); it only formats them. Collect and FormatSummary take plain data and are
-- tested with busted; only the slash handlers at the bottom read the game.
--
--   /bgl          totals, one line per map, today / this week / all time, the honor now,
--                 then one line of mark turn-ins when any is recorded (issue #71)
--   /bgl account  the same summary over every character of the account (Account.AllMatches
--                 and Account.AllTurnIns), under a line naming how many characters it covers
--   /bgl help     the list of commands
--
-- /bgl show is registered by Views/Window.lua, /bgl export by Views/ExportDialog.lua, /bgl goal
-- by Game/Goals.lua.
local _, ns = ...

local Chat = {}
ns.Chat = Chat

local Stats = assert(ns.Stats, "Logic/Stats.lua must be loaded before Views/Chat.lua")
local Account = assert(ns.Account, "Logic/Account.lua must be loaded before Views/Chat.lua")
local TurnInStats = assert(ns.TurnInStats, "Logic/TurnInStats.lua must be loaded before Views/Chat.lua")

-- The colours come from ns.Colors (Views/Colors.lua); this file writes no colour literal.
assert(ns.Colors, "Views/Colors.lua must be loaded before Views/Chat.lua")

-- Maps printed at most; the rest is folded into one line, so the summary stays short.
Chat.MAX_MAPS = 5

Chat.EMPTY = "Play a battleground: it will be recorded automatically."

local HELP = {
	"/bgl: a summary of your battlegrounds on this character",
	"/bgl account: the same summary for every character of the account",
	"/bgl show: open or close the window (/bgl show reset: back to the middle of the screen)",
	"/bgl export: copy the matches the window shows as CSV (/bgl export json: as JSON)",
	"/bgl minimap: hide or show the minimap button",
	"/bgl goal: your honor and reputation goals",
	"/bgl goal honor <amount>: the honor target (at most the game's maximum)",
	"/bgl goal faction <id> or auto: the battleground faction of the reputation goal",
	"/bgl goal standing <name>: the reputation standing to reach (hated to exalted)",
	"/bgl debug: toggle the log of battleground events",
	"/bgl debug dump: print one snapshot of the game values",
	"/bgl help: this list",
}

-- text wrapped in the colour of state, or text alone when the table has no such colour.
local function paint(colors, state, text)
	local color = type(colors) == "table" and colors[state] or nil
	if type(color) ~= "string" then
		return text
	end
	return "|c" .. color .. text .. "|r"
end

-- A name the game reported, made safe for chat: a pipe would start an escape sequence.
local function plain(text)
	return (string.gsub(tostring(text), "|", "||"))
end

-- A 0-1 ratio as a whole percentage, or "-" when there is none.
local function percent(ratio)
	if type(ratio) ~= "number" or ratio ~= ratio then
		return "-"
	end
	return string.format("%d%%", math.floor(ratio * 100 + 0.5))
end

local function games(n)
	return n == 1 and "1 game" or (n .. " games")
end

-- "3W 2L 1D 1 left", each part in the colour of its result. The draws and early leaves
-- are always shown when withNeutral is set, otherwise only when one of them is not zero,
-- so the parts always add up to the game count.
local function record(summary, colors, withNeutral)
	local parts = {
		paint(colors, "win", summary.wins .. "W"),
		paint(colors, "loss", summary.losses .. "L"),
	}
	if withNeutral or summary.draws > 0 or summary.left > 0 then
		parts[#parts + 1] = paint(colors, "neutral", summary.draws .. "D")
		parts[#parts + 1] = paint(colors, "neutral", summary.left .. " left")
	end
	return table.concat(parts, " ")
end

-- "Honor now: N", the player's honor total as the game reports it (D11): never a sum the
-- addon computed. "-" when the game reports none. Shared with Views/Summary.lua.
function Chat.HonorNowLine(honor)
	if type(honor) ~= "number" or honor ~= honor or honor == math.huge or honor == -math.huge then
		return "Honor now: -"
	end
	return string.format("Honor now: %d", honor)
end

local function periodLine(label, summary)
	return string.format(
		"%s: %s, winrate %s, %d honor, %d marks",
		label,
		games(summary.games),
		percent(summary.winrate),
		summary.honor,
		summary.marks
	)
end

-- The numbers the summary shows, all computed by ns.Stats.
--
--   matches    the character's recorded matches (a list, may be empty)
--   open       the match being recorded, or nil
--   settings   BGLedgerDB.settings
--   now        the current timestamp; dateTable = date("*t", now)
--   honorNow   the honor total the game reports (Tracker.ReadHonor), or nil
--   turnins    the recorded mark turn-ins (a list), or nil
-- Returns { total, byMap, today, week, open, honorNow, turnins }; today and week are nil
-- when the period bounds cannot be computed; turnins is the all-time
-- TurnInStats.Summarize of the turn-ins, nil when none is recorded.
function Chat.Collect(matches, open, settings, now, dateTable, honorNow, turnins)
	local data = {
		total = Stats.Summarize(matches, settings),
		byMap = Stats.ByMap(matches, settings),
		honorNow = honorNow,
	}
	local turninSummary = TurnInStats.Summarize(turnins)
	if turninSummary.count > 0 then
		data.turnins = turninSummary
	end
	local bounds = Stats.PeriodBounds(now, dateTable)
	if bounds ~= nil then
		data.today = Stats.Summarize(Stats.Filter(matches, bounds.today, nil), settings)
		data.week = Stats.Summarize(Stats.Filter(matches, bounds.week, nil), settings)
	end
	if type(open) == "table" then
		data.open = open
	end
	return data
end

-- "Turn-ins: N, honor H, reputation: <faction> +R, ...", the line of a turn-in summary
-- (TurnInStats.Summarize), or nil when it counts none. factionNames maps a faction ID to its
-- name (read by the game layer); a missing name shows the ID. The honor shows "-" when no
-- turn-in reported one; the reputation part is left out when no turn-in gave any.
function Chat.TurnInLine(summary, factionNames)
	if type(summary) ~= "table" or type(summary.count) ~= "number" or summary.count < 1 then
		return nil
	end
	local honor = type(summary.honor) == "number" and string.format("%d", summary.honor) or "-"
	local line = string.format("Turn-ins: %d, honor %s", summary.count, honor)
	local parts = {}
	for i, row in ipairs(TurnInStats.FactionLines(summary.reputation, factionNames)) do
		parts[i] = string.format("%s %+d", plain(row.name), row.value)
	end
	if #parts > 0 then
		line = line .. ", reputation: " .. table.concat(parts, ", ")
	end
	return line
end

-- The match part of the summary: every line FormatSummary prints but the turn-in line.
local function matchLines(data, colors)
	local lines = {}
	local open = data.open
	if open ~= nil then
		local map = type(open.map) == "string" and open.map ~= "" and plain(open.map) or "a battleground"
		lines[#lines + 1] = "Recording a match on " .. map .. "."
	end

	local total = data.total
	if total == nil or total.games == 0 then
		if open == nil then
			lines[#lines + 1] = Chat.EMPTY
		end
		return lines
	end

	lines[#lines + 1] = string.format(
		"Total: %s, %s, winrate %s, %d honor, %d marks",
		games(total.games),
		record(total, colors, true),
		percent(total.winrate),
		total.honor,
		total.marks
	)

	-- Only maps with games are printed, and the fold line counts only those.
	local rows = {}
	for _, row in ipairs(data.byMap or {}) do
		if row.summary.games > 0 then
			rows[#rows + 1] = row
		end
	end
	for i = 1, math.min(#rows, Chat.MAX_MAPS) do
		local row = rows[i]
		lines[#lines + 1] = string.format(
			"  %s: %s, %s, winrate %s",
			plain(row.map),
			games(row.summary.games),
			record(row.summary, colors, false),
			percent(row.summary.winrate)
		)
	end
	if #rows > Chat.MAX_MAPS then
		local more = #rows - Chat.MAX_MAPS
		lines[#lines + 1] = string.format("  ...and %d more map%s", more, more == 1 and "" or "s")
	end

	if data.today ~= nil then
		lines[#lines + 1] = periodLine("Today", data.today)
	end
	if data.week ~= nil then
		lines[#lines + 1] = periodLine("This week", data.week)
	end
	lines[#lines + 1] = periodLine("All time", total)
	lines[#lines + 1] = Chat.HonorNowLine(data.honorNow)
	return lines
end

-- The chat lines of the summary, from what Collect returns, and factionNames for the
-- turn-in line (see Chat.TurnInLine). Pure: returns a list of strings.
function Chat.FormatSummary(data, colors, factionNames)
	local lines = matchLines(data, colors)
	local turnin = Chat.TurnInLine(data.turnins, factionNames)
	if turnin ~= nil then
		lines[#lines + 1] = turnin
	end
	return lines
end

-- The first line of /bgl account: "Account: N characters", N from Account.Characters.
function Chat.AccountHeader(characterCount)
	local count = type(characterCount) == "number" and characterCount == characterCount and characterCount or 0
	return string.format("Account: %d character%s", count, count == 1 and "" or "s")
end

function Chat.HelpLines()
	local lines = {}
	for i, line in ipairs(HELP) do
		lines[i] = line
	end
	return lines
end

-- The first line carries the addon prefix, the others follow it unprefixed.
local function printLines(lines)
	for i, line in ipairs(lines) do
		if i == 1 then
			ns.Print(line)
		else
			DEFAULT_CHAT_FRAME:AddMessage(line)
		end
	end
end

-- The current character's entry in the store, or nil (not created before its first match,
-- or no name during a loading screen).
local function currentChar(db)
	if type(db.chars) ~= "table" then
		return nil
	end
	local key = ns.CurrentCharKey()
	local char = key and db.chars[key]
	if type(char) ~= "table" then
		return nil
	end
	return char
end

-- The faction names of the turn-in line, read through Game/TurnIns.lua only when a turn-in
-- is shown: nil (the IDs show) when there is none or the game layer is missing.
local function factionNames(data)
	if data.turnins == nil or ns.GameTurnIns == nil then
		return nil
	end
	local ok, names = pcall(ns.GameTurnIns.Names)
	return ok and type(names) == "table" and names.factions or nil
end

local function summary()
	local db = ns.db
	if type(db) ~= "table" then
		ns.Print("the saved data is not loaded yet.")
		return
	end
	local char = currentChar(db)
	local matches = char and type(char.matches) == "table" and char.matches or {}
	local open = char and char.open or nil
	local turnins = char and type(char.turnins) == "table" and char.turnins or nil
	local now = time()
	local honorNow = ns.Tracker and ns.Tracker.ReadHonor() or nil
	local data = Chat.Collect(matches, open, db.settings, now, date("*t", now), honorNow, turnins)
	printLines(Chat.FormatSummary(data, ns.Colors, factionNames(data)))
end

-- /bgl account: every character's matches. The match being recorded is the current
-- character's, as in /bgl.
local function accountSummary()
	local db = ns.db
	if type(db) ~= "table" then
		ns.Print("the saved data is not loaded yet.")
		return
	end
	local matches = Account.AllMatches(db)
	local char = currentChar(db)
	local open = char and char.open or nil
	local now = time()
	local honorNow = ns.Tracker and ns.Tracker.ReadHonor() or nil
	local data = Chat.Collect(matches, open, db.settings, now, date("*t", now), honorNow, Account.AllTurnIns(db))
	local lines = Chat.FormatSummary(data, ns.Colors, factionNames(data))
	table.insert(lines, 1, Chat.AccountHeader(#Account.Characters(db)))
	printLines(lines)
end

ns.Slash.Register("", summary)
ns.Slash.Register("account", accountSummary)
-- Exempt from the unusable-saved-data check: the list reads nothing.
ns.Slash.Register("help", function()
	printLines(Chat.HelpLines())
end, true)
