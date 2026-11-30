-- Views/Summary.lua — the Summary tab of the /bgl show window: the numbers /bgl prints.
--
-- Views layer: every number comes from Chat.Collect (Views/Chat.lua), the same pure data
-- /bgl prints, which reads ns.Stats; this file only lays them out. Summary.Data and
-- Summary.Rows take plain data and are tested with busted; only build and refresh at
-- the bottom create frames.
--
--   top     one table: the filtered total, then today / this week / all time over every
--           match (the periods are filters already, so the filter bar does not apply),
--           then "Honor now", the total the game reports (D11)
--   middle  one row per map of the filtered matches; the rows that do not fit are
--           folded into "...and N more maps", like /bgl
--   turn-ins  only when a mark turn-in is recorded in the scope shown (issue #71): one line
--           with the count and honor of today, this week and all time and the marks spent,
--           every number again on hover with the marks by name, then one line of the
--           reputation the turn-ins gave by faction. Turn-ins are not matches: the filter
--           bar does not apply to them, the scope does (ctx.turnins)
--   bottom  "Form", over the filtered matches: a strip of the last Summary.STRIP results
--           (a tooltip per square), the winrate of the last Summary.RECENT, the current
--           and longest streaks (Logic/Form.lua), then the records (Logic/Records.lua),
--           two per row, each with its full line on hover
--
-- Every row, the Form section included, counts against the content height: the map table
-- folds to make room, so the whole tab fits without scrolling.
--
-- The window shell (Views/Window.lua) handles the states every tab shares: unusable
-- saved data, no match yet, no match for the filters and the match in progress.
local _, ns = ...

local Summary = {}
ns.Summary = Summary

local Chat = assert(ns.Chat, "Views/Chat.lua must be loaded before Views/Summary.lua")
local Window = assert(ns.Window, "Views/Window.lua must be loaded before Views/Summary.lua")
local History = assert(ns.History, "Views/History.lua must be loaded before Views/Summary.lua")
local Form = assert(ns.Form, "Logic/Form.lua must be loaded before Views/Summary.lua")
local Records = assert(ns.Records, "Logic/Records.lua must be loaded before Views/Summary.lua")
local TurnInStats = assert(ns.TurnInStats, "Logic/TurnInStats.lua must be loaded before Views/Summary.lua")

Summary.ROW_HEIGHT = 16
Summary.LABEL_WIDTH = 160
Summary.COLUMN_WIDTH = 52
-- The width of a row that spans the label and every column.
Summary.WIDTH = Summary.LABEL_WIDTH + 8 * Summary.COLUMN_WIDTH

-- The Form section: how many results the strip shows, how many matches the recent winrate
-- reads, the size of a strip square and the gap after it, and the date of a record.
Summary.STRIP = 10
Summary.RECENT = 20
Summary.SQUARE = 12
Summary.SQUARE_GAP = 4
Summary.RECORD_DATE_FORMAT = "%Y-%m-%d"

-- The columns of the top table, then of the per-map table, after the label column.
Summary.COLUMNS = { "Games", "W", "L", "D", "Left", "Winrate", "Honor", "Marks" }
Summary.MAP_COLUMNS = { "Games", "W", "L", "D", "Left", "Winrate" }

-- The colour of each count column; every other cell is plain text.
local COUNT_COLOR = { W = "win", L = "loss", D = "neutral", Left = "neutral" }

-- A 0-1 ratio as a whole percentage, or "-" when there is none: the rule /bgl uses.
local function percent(ratio)
	if type(ratio) ~= "number" or ratio ~= ratio then
		return "-"
	end
	return string.format("%d%%", math.floor(ratio * 100 + 0.5))
end

-- A name the game reported, made safe for a font string: a pipe would start an escape.
local function plain(text)
	return (string.gsub(tostring(text), "|", "||"))
end

-- The colour key of each result in the strip (AGENTS.md: colour signals state).
local RESULT_COLOR = { win = "win", loss = "loss", draw = "neutral", left = "neutral" }

-- A streak length as "3 wins" / "1 loss", or "-" when there is no such streak.
local function streakText(length, kind)
	if type(length) ~= "number" or length < 1 then
		return "-"
	end
	local noun = kind == "win" and "win" or "loss"
	if length ~= 1 then
		noun = kind == "win" and "wins" or "losses"
	end
	return string.format("%d %s", length, noun)
end

-- The Form section's data over matches (the filtered ones), settings (the winrate rule)
-- and dateFn (the game's date, or nil). Every number comes from Logic/Form.lua and
-- Logic/Records.lua; this only turns them into text.
-- Returns nil when no match has a result (the section is not drawn), otherwise
--   { strip = { { color, title, lines = { { label, value } } } },  oldest first
--     recent = "Last 20: 60%", streak = "Current streak: ...",
--     records = { "<Records.Lines line>" } }
function Summary.FormData(matches, settings, dateFn)
	local recent = Form.Recent(matches, Summary.STRIP)
	if #recent == 0 then
		return nil
	end
	local strip = {}
	for i, entry in ipairs(recent) do
		local row = History.FormatRow(entry, dateFn)
		strip[i] = {
			color = RESULT_COLOR[entry.result] or "neutral",
			title = row.map,
			lines = { { "Result", row.result }, { "Date", row.date } },
		}
	end

	local streaks = Form.Streaks(matches)
	local current = streaks.current or {}
	local currentText = current.kind ~= nil and streakText(current.length, current.kind) or "none"
	local longestWin = streaks.longestWin and streaks.longestWin.length
	local longestLoss = streaks.longestLoss and streaks.longestLoss.length

	local formatDate
	if type(dateFn) == "function" then
		formatDate = function(timestamp)
			local ok, text = pcall(dateFn, Summary.RECORD_DATE_FORMAT, timestamp)
			if ok and type(text) == "string" then
				return text
			end
			return nil
		end
	end
	local records = {}
	for i, text in ipairs(Records.Lines(Records.Compute(matches), formatDate)) do
		records[i] = plain(text)
	end

	return {
		strip = strip,
		recent = string.format(
			"Last %d: %s",
			Summary.RECENT,
			percent(Form.RecentWinrate(matches, Summary.RECENT, settings))
		),
		streak = string.format(
			"Current streak: %s    Longest win streak: %s    Longest loss streak: %s",
			currentText,
			streakText(longestWin, "win"),
			streakText(longestLoss, "loss")
		),
		records = records,
	}
end

-- "1 (75 honor)", "5 (375 honor, 15 marks)": a period of turn-ins, from a
-- TurnInStats.Summarize summary. withMarks adds the marks spent; the honor is left out when
-- no turn-in reported one.
local function turnInPeriod(summary, withMarks)
	local extra = {}
	if type(summary.honor) == "number" then
		extra[#extra + 1] = string.format("%d honor", summary.honor)
	end
	if withMarks then
		extra[#extra + 1] = string.format("%d marks", TurnInStats.MarkTotal(summary.marks))
	end
	if #extra == 0 then
		return tostring(summary.count)
	end
	return string.format("%d (%s)", summary.count, table.concat(extra, ", "))
end

-- The tooltip value of a period: "1 turn-in, 75 honor, 3 marks".
local function turnInTip(summary)
	local parts = { string.format("%d turn-in%s", summary.count, summary.count == 1 and "" or "s") }
	if type(summary.honor) == "number" then
		parts[#parts + 1] = string.format("%d honor", summary.honor)
	end
	parts[#parts + 1] = string.format("%d marks", TurnInStats.MarkTotal(summary.marks))
	return table.concat(parts, ", ")
end

-- The turn-ins section's data over turnins (the scope's turn-ins), now, dateTable =
-- date("*t", now) and names = { marks = { [itemId] = name }, factions = { [factionId] = name } }
-- read by the game layer (nil, or a missing name: the ID shows). Every number comes from
-- Logic/TurnInStats.lua; this only turns them into text.
-- Returns nil when no turn-in is recorded (the section is not drawn), otherwise
--   { line = "Turn-ins: today 1 (75 honor), this week ..., all time 5 (375 honor, 15 marks)",
--     reputation = "Reputation from turn-ins: <faction> +R, ..." or nil when none was gained,
--     tip = { title, lines = { { label, value } } }   every period, then each mark and
--                                                      faction by name (all time) }
function Summary.TurnInData(turnins, now, dateTable, names)
	local periods = TurnInStats.Periods(turnins, now, dateTable)
	local all = periods.all
	if all.count == 0 then
		return nil
	end
	if type(names) ~= "table" then
		names = {}
	end
	local parts, tip = {}, {}
	for _, period in ipairs({ { "today", "Today" }, { "week", "This week" } }) do
		local summary = periods[period[1]]
		if summary ~= nil then
			parts[#parts + 1] = string.lower(period[2]) .. " " .. turnInPeriod(summary, false)
			tip[#tip + 1] = { period[2], turnInTip(summary) }
		end
	end
	parts[#parts + 1] = "all time " .. turnInPeriod(all, true)
	tip[#tip + 1] = { "All time", turnInTip(all) }
	for _, mark in ipairs(TurnInStats.MarkLines(all.marks, names.marks)) do
		tip[#tip + 1] = { plain(mark.name), string.format("%d", mark.value) }
	end
	local reputation = {}
	for _, faction in ipairs(TurnInStats.FactionLines(all.reputation, names.factions)) do
		local text = string.format("%+d", faction.value)
		reputation[#reputation + 1] = plain(faction.name) .. " " .. text
		tip[#tip + 1] = { plain(faction.name), text }
	end
	return {
		line = "Turn-ins: " .. table.concat(parts, ", "),
		reputation = #reputation > 0 and ("Reputation from turn-ins: " .. table.concat(reputation, ", ")) or nil,
		tip = { title = "Turn-ins", lines = tip },
	}
end

-- The numbers the tab shows, from ctx (see Views/Window.lua), dateTable =
-- date("*t", ctx.now), honorNow, the honor total the game reports (or nil), and dateFn,
-- the game's date function (or nil: dates show "-"). The total, the per-map rows and the
-- Form section read ctx.filtered; today, this week and all time read ctx.matches.
-- names are the turn-in names (see Summary.TurnInData), read by the game layer, or nil.
-- Returns { total, byMap, today, week, allTime, filtered, honorNow, form, turnins }:
-- filtered is true when a match filter is in use (ctx.filtered is not ctx.matches itself);
-- form is Summary.FormData over the filtered matches (nil with none); turnins is
-- Summary.TurnInData over ctx.turnins (nil with none).
function Summary.Data(ctx, dateTable, honorNow, dateFn, names)
	local matches = type(ctx.matches) == "table" and ctx.matches or {}
	local shown = type(ctx.filtered) == "table" and ctx.filtered or matches
	local all = Chat.Collect(matches, nil, ctx.settings, ctx.now, dateTable)
	local data = all
	if shown ~= matches then
		data = Chat.Collect(shown, nil, ctx.settings, ctx.now, dateTable)
	end
	return {
		total = data.total,
		byMap = data.byMap,
		today = all.today,
		week = all.week,
		allTime = all.total,
		filtered = shown ~= matches,
		honorNow = honorNow,
		form = Summary.FormData(shown, ctx.settings, dateFn),
		turnins = Summary.TurnInData(ctx.turnins, ctx.now, dateTable, names),
	}
end

-- One table row: label, then one cell per column, each { text, color } with color a key
-- of ns.Colors.
local function row(label, summary, columns, hideZeroNeutral)
	local values = {
		Games = summary.games,
		W = summary.wins,
		L = summary.losses,
		D = summary.draws,
		Left = summary.left,
		Winrate = percent(summary.winrate),
		Honor = summary.honor,
		Marks = summary.marks,
	}
	local cells = {}
	for i, column in ipairs(columns) do
		local value = values[column]
		-- A count missing from a summary shows blank, never the word "nil".
		local text = value == nil and "" or tostring(value)
		if hideZeroNeutral and (column == "D" or column == "Left") and value == 0 then
			text = ""
		end
		cells[i] = { text = text, color = COUNT_COLOR[column] or "text" }
	end
	return { label = label, cells = cells }
end

local function header(label, columns)
	local cells = {}
	for i, column in ipairs(columns) do
		cells[i] = { text = column, color = "muted" }
	end
	return { label = label, cells = cells, header = true }
end

-- The Form section's rows, from Summary.FormData (none when it is nil):
--   { kind = "strip", label = "Form", squares = <the strip>, text = "Last 20: ..." }
--   { label = <streak line>, cells = {}, full = true }
--   { label = "Records", cells = {}, header = true }   only when a record exists
--   { kind = "records", records = { text, text? } }     two records per row
local function formRows(form)
	local rows = {}
	if form == nil then
		return rows
	end
	rows[1] = { kind = "strip", label = "Form", squares = form.strip, text = form.recent }
	rows[2] = { label = form.streak, cells = {}, full = true }
	if #form.records > 0 then
		rows[3] = { label = "Records", cells = {}, header = true }
		for i = 1, #form.records, 2 do
			rows[#rows + 1] = { kind = "records", records = { form.records[i], form.records[i + 1] } }
		end
	end
	return rows
end

-- The turn-ins section's rows, from Summary.TurnInData (none when it is nil):
--   { kind = "turnins", label = <line>, cells = {}, full = true, tip = <tooltip> }
--   { label = <reputation line>, cells = {}, full = true }   only when reputation was gained
local function turnInRows(turnins)
	local rows = {}
	if turnins == nil then
		return rows
	end
	rows[1] = { kind = "turnins", label = turnins.line, cells = {}, full = true, tip = turnins.tip }
	if turnins.reputation ~= nil then
		rows[2] = { label = turnins.reputation, cells = {}, full = true }
	end
	return rows
end

-- The rows the tab draws, from what Summary.Data returns, in at most maxRows rows (nil:
-- no limit). Pure: returns { top = { rows }, maps = { rows }, turnins = { rows },
-- form = { rows } }, each row { label, cells, header?, wide?, full? }, a turn-ins row (see
-- turnInRows) or a Form row (see formRows). The top table ends with the "Honor now" line,
-- a wide label with no cells. Only maps with games are listed, as in /bgl; draws and early
-- leaves show only when not zero. A blank line separates the tables, and the turn-ins and
-- Form sections when they have rows. When the maps do not fit, the last row that fits
-- becomes "...and N more maps".
function Summary.Rows(data, maxRows)
	local top = { header("", Summary.COLUMNS) }
	top[#top + 1] = row(data.filtered and "Filtered total" or "Total", data.total, Summary.COLUMNS)
	if data.today ~= nil then
		top[#top + 1] = row("Today", data.today, Summary.COLUMNS)
	end
	if data.week ~= nil then
		top[#top + 1] = row("This week", data.week, Summary.COLUMNS)
	end
	top[#top + 1] = row("All time", data.allTime, Summary.COLUMNS)
	top[#top + 1] = { label = Chat.HonorNowLine(data.honorNow), cells = {}, wide = true }

	local mapRows = {}
	for _, entry in ipairs(data.byMap or {}) do
		if entry.summary.games > 0 then
			mapRows[#mapRows + 1] = row(plain(entry.map), entry.summary, Summary.MAP_COLUMNS, true)
		end
	end

	local form = formRows(data.form)
	local formHeight = #form > 0 and #form + 1 or 0 -- its rows and the blank line above
	local turnins = turnInRows(data.turnins)
	local turninHeight = #turnins > 0 and #turnins + 1 or 0

	local maps = { header("Map", Summary.MAP_COLUMNS) }
	-- Room left for map rows once the top table, a blank row, the map header and the
	-- turn-ins and Form sections are drawn.
	local room = maxRows and (maxRows - #top - 2 - turninHeight - formHeight) or #mapRows
	if room < 1 then
		room = 1
	end
	if #mapRows <= room then
		for _, mapRow in ipairs(mapRows) do
			maps[#maps + 1] = mapRow
		end
	else
		for i = 1, room - 1 do
			maps[#maps + 1] = mapRows[i]
		end
		local more = #mapRows - (room - 1)
		maps[#maps + 1] =
			{ label = string.format("...and %d more map%s", more, more == 1 and "" or "s"), cells = {}, fold = true }
	end
	return { top = top, maps = maps, turnins = turnins, form = form }
end

-- How many lines Summary.Rows' result takes on screen, blank lines included.
function Summary.LineCount(rows)
	local count = #rows.top + 1 + #rows.maps
	if rows.turnins ~= nil and #rows.turnins > 0 then
		count = count + 1 + #rows.turnins
	end
	if #rows.form > 0 then
		count = count + 1 + #rows.form
	end
	return count
end

-- Drawing ------------------------------------------------------------------------------

local lines = {} -- frame -> { { label, cells = { fontString } } } pool, one entry per line

local function noWrap(fontString)
	if type(fontString.SetWordWrap) == "function" then
		fontString:SetWordWrap(false)
	end
end

local function line(frame, index)
	local pool = lines[frame]
	if pool[index] ~= nil then
		return pool[index]
	end
	local y = -(index - 1) * Summary.ROW_HEIGHT
	local entry = { cells = {} }
	entry.label = Window.FontString(frame)
	entry.label:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, y)
	entry.label:SetWidth(Summary.LABEL_WIDTH)
	entry.label:SetJustifyH("LEFT")
	noWrap(entry.label)
	for i = 1, #Summary.COLUMNS do
		local cell = Window.FontString(frame)
		cell:SetPoint("TOPLEFT", frame, "TOPLEFT", Summary.LABEL_WIDTH + (i - 1) * Summary.COLUMN_WIDTH, y)
		cell:SetWidth(Summary.COLUMN_WIDTH)
		cell:SetJustifyH("RIGHT")
		noWrap(cell)
		entry.cells[i] = cell
	end
	pool[index] = entry
	return entry
end

-- The game tooltip, or nil on a client without one.
local function tooltip()
	if type(GameTooltip) == "table" and type(GameTooltip.SetOwner) == "function" then
		return GameTooltip
	end
	return nil
end

-- Shows owner.tip ({ title, lines = { { label, value } } }) in the game tooltip.
local function showTooltip(owner)
	local tip = tooltip()
	if tip == nil or type(owner.tip) ~= "table" then
		return
	end
	tip:SetOwner(owner, "ANCHOR_RIGHT")
	tip:ClearLines()
	-- Only r, g, b: AddLine's fourth argument is the wrap flag, not an alpha.
	local lr, lg, lb = ns.ColorRGBA("muted")
	local vr, vg, vb = ns.ColorRGBA("text")
	tip:AddLine(owner.tip.title, vr, vg, vb, true)
	for _, pair in ipairs(owner.tip.lines or {}) do
		if type(tip.AddDoubleLine) == "function" then
			tip:AddDoubleLine(pair[1], pair[2], lr, lg, lb, vr, vg, vb)
		else
			tip:AddLine(pair[1] .. ": " .. pair[2], vr, vg, vb)
		end
	end
	tip:Show()
end

local function hideTooltip(owner)
	local tip = tooltip()
	if tip == nil then
		return
	end
	if type(tip.IsOwned) ~= "function" or tip:IsOwned(owner) then
		tip:Hide()
	end
end

-- An unnamed mouse area on the tab frame that shows its tip on hover.
local function hoverArea(frame, x, y, width, height)
	local area = CreateFrame("Frame", nil, frame)
	area:SetPoint("TOPLEFT", frame, "TOPLEFT", x, y)
	area:SetSize(width, height)
	area:EnableMouse(true)
	area:SetScript("OnEnter", showTooltip)
	area:SetScript("OnLeave", hideTooltip)
	return area
end

-- The extra widgets of a Form line, made the first time the line draws a strip or records.
local function squares(frame, entry, index)
	if entry.squares ~= nil then
		return entry.squares, entry.after
	end
	local y = -(index - 1) * Summary.ROW_HEIGHT
	local inset = (Summary.ROW_HEIGHT - Summary.SQUARE) / 2
	entry.squares = {}
	for i = 1, Summary.STRIP do
		local x = Summary.LABEL_WIDTH + (i - 1) * (Summary.SQUARE + Summary.SQUARE_GAP)
		local area = hoverArea(frame, x, y - inset, Summary.SQUARE, Summary.SQUARE)
		area.texture = area:CreateTexture(nil, "ARTWORK")
		area.texture:SetAllPoints(area)
		entry.squares[i] = area
	end
	local afterX = Summary.LABEL_WIDTH + Summary.STRIP * (Summary.SQUARE + Summary.SQUARE_GAP) + Summary.SQUARE_GAP
	entry.after = Window.FontString(frame)
	entry.after:SetPoint("TOPLEFT", frame, "TOPLEFT", afterX, y)
	entry.after:SetWidth(Summary.WIDTH - afterX)
	entry.after:SetJustifyH("LEFT")
	noWrap(entry.after)
	return entry.squares, entry.after
end

local function halves(frame, entry, index)
	if entry.halves ~= nil then
		return entry.halves
	end
	local y = -(index - 1) * Summary.ROW_HEIGHT
	local width = math.floor(Summary.WIDTH / 2)
	entry.halves = {}
	for i = 1, 2 do
		local area = hoverArea(frame, (i - 1) * width, y, width, Summary.ROW_HEIGHT)
		area.text = Window.FontString(area, "GameFontHighlightSmall")
		area.text:SetPoint("TOPLEFT", area, "TOPLEFT", 0, 0)
		area.text:SetSize(width - Summary.SQUARE_GAP * 2, Summary.ROW_HEIGHT)
		area.text:SetJustifyH("LEFT")
		noWrap(area.text)
		entry.halves[i] = area
	end
	return entry.halves
end

-- The hover area of a turn-ins line, as wide as the line.
local function lineHover(frame, entry, index)
	if entry.hover == nil then
		entry.hover = hoverArea(frame, 0, -(index - 1) * Summary.ROW_HEIGHT, Summary.WIDTH, Summary.ROW_HEIGHT)
	end
	return entry.hover
end

-- Hides the Form and turn-ins widgets of a line, when it has any.
local function hideExtras(entry)
	if entry.hover ~= nil then
		entry.hover.tip = nil
		entry.hover:Hide()
	end
	for _, area in ipairs(entry.squares or {}) do
		area:Hide()
	end
	if entry.after ~= nil then
		entry.after:Hide()
	end
	for _, area in ipairs(entry.halves or {}) do
		area:Hide()
	end
end

local function hide(entry)
	entry.label:Hide()
	for _, cell in ipairs(entry.cells) do
		cell:Hide()
	end
	hideExtras(entry)
end

local function draw(entry, data)
	hideExtras(entry)
	if data.kind == "records" then
		entry.label:Hide()
	else
		entry.label:SetText(data.label)
		local width = Summary.LABEL_WIDTH
		if data.full then
			width = Summary.WIDTH
		elseif data.fold or data.wide then
			width = Summary.LABEL_WIDTH * 2
		end
		entry.label:SetWidth(width)
		local muted = data.header or data.fold or data.kind == "strip"
		Window.PaintText(entry.label, muted and "muted" or "text")
		entry.label:Show()
	end
	for i, cell in ipairs(entry.cells) do
		local value = data.cells and data.cells[i]
		if value ~= nil then
			cell:SetText(value.text)
			Window.PaintText(cell, value.color)
			cell:Show()
		else
			cell:SetText("")
			cell:Hide()
		end
	end
end

-- A strip line: the label, one square per result (oldest on the left), then the text.
local function drawStrip(frame, entry, index, data)
	draw(entry, data)
	local areas, after = squares(frame, entry, index)
	for i, area in ipairs(areas) do
		local square = data.squares[i]
		if square ~= nil then
			Window.PaintTexture(area.texture, square.color)
			area.tip = square
			area:Show()
		else
			area.tip = nil
			area:Hide()
		end
	end
	after:SetText(data.text)
	Window.PaintText(after, "text")
	after:Show()
end

-- A records line: up to two records, each with its full line in the tooltip.
local function drawRecords(frame, entry, index, data)
	draw(entry, data)
	for i, area in ipairs(halves(frame, entry, index)) do
		local text = data.records[i]
		if text ~= nil then
			area.text:SetText(text)
			Window.PaintText(area.text, "text")
			area.tip = { title = text }
			area:Show()
		else
			area.tip = nil
			area:Hide()
		end
	end
end

-- A turn-ins line: the text, with every number again in the tooltip.
local function drawTurnIns(frame, entry, index, data)
	draw(entry, data)
	local area = lineHover(frame, entry, index)
	area.tip = data.tip
	area:Show()
end

-- Window.RegisterTab keeps a tab's frame when the tab registers again, so build can run
-- twice on the same frame: the lines already made stay in the pool (hidden until the next
-- refresh draws them) instead of being orphaned on screen.
local function build(frame)
	local pool = lines[frame]
	if pool == nil then
		lines[frame] = {}
		return
	end
	for _, entry in ipairs(pool) do
		hide(entry)
	end
end

local function refresh(frame, ctx)
	if lines[frame] == nil then
		lines[frame] = {}
	end
	local dateTable
	if type(date) == "function" and ctx.now ~= nil then
		dateTable = date("*t", ctx.now)
	end
	local maxRows = math.floor((ctx.height or 0) / Summary.ROW_HEIGHT)
	local honorNow = ns.Tracker and ns.Tracker.ReadHonor() or nil
	local dateFn = type(date) == "function" and date or nil
	-- The names are read only when a turn-in is shown; a missing game layer shows the IDs.
	local names
	if type(ctx.turnins) == "table" and #ctx.turnins > 0 and ns.GameTurnIns ~= nil then
		local ok, result = pcall(ns.GameTurnIns.Names)
		names = ok and result or nil
	end
	local rows = Summary.Rows(Summary.Data(ctx, dateTable, honorNow, dateFn, names), maxRows)

	local index = 0
	for _, data in ipairs(rows.top) do
		index = index + 1
		draw(line(frame, index), data)
	end
	index = index + 1 -- a blank line between the two tables
	hide(line(frame, index))
	for _, data in ipairs(rows.maps) do
		index = index + 1
		draw(line(frame, index), data)
	end
	if #rows.turnins > 0 then
		index = index + 1 -- a blank line before the turn-ins section
		hide(line(frame, index))
		for _, data in ipairs(rows.turnins) do
			index = index + 1
			local entry = line(frame, index)
			if data.kind == "turnins" then
				drawTurnIns(frame, entry, index, data)
			else
				draw(entry, data)
			end
		end
	end
	if #rows.form > 0 then
		index = index + 1 -- a blank line before the Form section
		hide(line(frame, index))
		for _, data in ipairs(rows.form) do
			index = index + 1
			local entry = line(frame, index)
			if data.kind == "strip" then
				drawStrip(frame, entry, index, data)
			elseif data.kind == "records" then
				drawRecords(frame, entry, index, data)
			else
				draw(entry, data)
			end
		end
	end
	local pool = lines[frame]
	for i = index + 1, #pool do
		hide(pool[i])
	end
end

-- Exposed so a spec can register the tab again on the same frame.
Summary.Build, Summary.Refresh = build, refresh

Window.RegisterTab("summary", build, refresh)
