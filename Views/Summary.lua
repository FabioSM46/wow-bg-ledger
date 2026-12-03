-- Views/Summary.lua — the Overview tab of the /bgl show window: the numbers /bgl prints,
-- laid out so the main ones are read first.
--
-- Views layer: every number comes from Chat.Collect (Views/Chat.lua), the same pure data
-- /bgl prints, which reads ns.Stats, and from Logic/Form.lua, Logic/Records.lua and
-- Logic/TurnInStats.lua; this file only lays them out. Summary.Data and Summary.Layout take
-- plain data and are tested with busted; only build and refresh at the bottom create frames.
--
--   tiles      the matches the filters keep, in five large numbers: matches, winrate, wins
--              and losses, honor gained and marks
--   by period  today / this week / all time over every match of the scope (the periods are
--              filters already, so the filter bar does not apply, and the title says so
--              while a filter is on), with "Honor now", the total the game reports (D11)
--   left       "By map": one row per map of the filtered matches; the rows that do not fit
--              are folded into "...and N more maps", like /bgl. Under it "Records"
--              (Logic/Records.lua) over the same matches, one per line with its full text
--              on hover
--   right      "Form", over the filtered matches: a strip of the last Summary.STRIP results
--              (a tooltip per square), the winrate of the last Summary.RECENT and the
--              streaks (Logic/Form.lua); "Mark turn-ins", only when one is recorded in the
--              scope shown (issue #71): turn-ins, honor and marks per period, every number
--              again on hover with the marks by name, and the reputation they gave by
--              faction. Turn-ins are not matches: the filter bar does not apply to them, the
--              scope does (ctx.turnins)
--
-- The whole tab fits the content height without scrolling: the map table folds to the room
-- it has.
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
local Widgets = assert(ns.Widgets, "Views/Widgets.lua must be loaded before Views/Summary.lua")

-- Geometry (pixels): the tiles, the period table across the whole width, then two columns.
Summary.ROW_HEIGHT = 16
Summary.SMALL_ROW_HEIGHT = 14
Summary.TILE_HEIGHT = 50
Summary.GAP = 8
Summary.LABEL_WIDTH = 160
Summary.COLUMN_WIDTH = 64
Summary.MAP_LABEL_WIDTH = 150
Summary.MAP_COLUMN_WIDTHS = { 50, 36, 36, 36, 40, 62 }
Summary.RIGHT_WIDTH = 266
-- The width of a pair's label in the right column (the value takes the rest).
Summary.PAIR_LABEL_WIDTH = 120

-- The Form section: how many results the strip shows, how many matches the recent winrate
-- reads, the size of a strip square and the gap after it, and the date of a record.
Summary.STRIP = 10
Summary.RECENT = 20
Summary.SQUARE = 12
Summary.SQUARE_GAP = 4
Summary.RECORD_DATE_FORMAT = "%Y-%m-%d"

-- The columns of the period table, then of the per-map table, after the label column.
Summary.COLUMNS = { "Games", "W", "L", "D", "Left", "Winrate", "Honor", "Marks" }
Summary.MAP_COLUMNS = { "Games", "W", "L", "D", "Left", "Winrate" }

Summary.PERIOD_TITLE = "By period"
Summary.PERIOD_TITLE_FILTERED = "By period (every match: the filters do not apply here)"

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
--     recent = "Last 20: 60%",
--     streaks = { { "Current streak", "3 wins" }, { "Longest win streak", ... },
--                 { "Longest loss streak", ... } },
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
		streaks = {
			{ "Current streak", currentText },
			{ "Longest win streak", streakText(longestWin, "win") },
			{ "Longest loss streak", streakText(longestLoss, "loss") },
		},
		records = records,
	}
end

-- A period of turn-ins: "1 turn-in, 75 honor, 3 marks".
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
--   { periods = { { "Today", "1 turn-in, 75 honor, 3 marks" }, { "This week", ... },
--                 { "All time", ... } },   today and this week only with a readable clock
--     reputation = "<faction> +R, ..." or nil when none was gained,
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
	local rows, tip = {}, {}
	for _, period in ipairs({ { "today", "Today" }, { "week", "This week" }, { "all", "All time" } }) do
		local summary = periods[period[1]]
		if summary ~= nil then
			rows[#rows + 1] = { period[2], turnInTip(summary) }
			tip[#tip + 1] = { period[2], turnInTip(summary) }
		end
	end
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
		periods = rows,
		reputation = #reputation > 0 and table.concat(reputation, ", ") or nil,
		tip = { title = "Mark turn-ins", lines = tip },
	}
end

-- The numbers the tab shows, from ctx (see Views/Window.lua), dateTable =
-- date("*t", ctx.now), honorNow, the honor total the game reports (or nil), and dateFn,
-- the game's date function (or nil: dates show "-"). The total, the per-map rows and the
-- Form section read ctx.filtered; today, this week and all time read ctx.matches.
-- names are the turn-in names (see Summary.TurnInData), read by the game layer, or nil.
-- Returns { total, byMap, today, week, allTime, filtered, honorNow, form, turnins }:
-- filtered is true when the filters keep only some of the matches;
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
		filtered = #shown < #matches,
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

-- A count for a tile: "-" when the summary does not have it, never the word "nil".
local function count(value)
	if value == nil then
		return "-"
	end
	return tostring(value)
end

-- text in the colour of key, as a font-string escape (the tile that holds two states).
local function paint(key, text)
	local hex = ns.Colors[key]
	if type(hex) ~= "string" then
		return text
	end
	return "|c" .. hex .. text .. "|r"
end

-- "2 draws, 1 left", only the counts that are not zero; nil when both are.
local function neutralNote(total)
	local parts = {}
	if type(total.draws) == "number" and total.draws > 0 then
		parts[#parts + 1] = string.format("%d draw%s", total.draws, total.draws == 1 and "" or "s")
	end
	if type(total.left) == "number" and total.left > 0 then
		parts[#parts + 1] = string.format("%d left", total.left)
	end
	if #parts == 0 then
		return nil
	end
	return table.concat(parts, ", ")
end

-- The five tiles, from a Stats.Summarize summary of the matches the filters keep:
-- { { caption, value, note? } }. filtered marks the first one, so a small number of matches
-- is read as a selection and not as everything recorded.
function Summary.Tiles(total, filtered)
	total = type(total) == "table" and total or {}
	return {
		{ caption = "Matches", value = count(total.games), note = filtered and "filtered" or nil },
		{ caption = "Winrate", value = percent(total.winrate) },
		{
			caption = "Wins / Losses",
			value = paint("win", count(total.wins)) .. " / " .. paint("loss", count(total.losses)),
			note = neutralNote(total),
		},
		{ caption = "Honor gained", value = count(total.honor) },
		{ caption = "Marks", value = count(total.marks) },
	}
end

-- Where the two columns start: under the tiles and a period table of periodLines lines.
local function columnsTop(periodLines)
	return Summary.TILE_HEIGHT + Summary.GAP + Widgets.SECTION_HEIGHT + periodLines * Summary.ROW_HEIGHT + Summary.GAP
end

-- What the tab draws, from what Summary.Data returns, in a content area height high (nil:
-- no limit). Pure. Returns
--
--   { tiles,                    Summary.Tiles
--     periodTitle, periodNote,  the title of the period table and "Honor now: N"
--     periods = { rows },       the header, today and this week (with a readable clock)
--                               and all time
--     maps = { rows },          the header, then one row per map with games, as in /bgl;
--                               draws and early leaves show only when not zero. When the
--                               maps do not fit, the last row that fits becomes
--                               "...and N more maps"
--     columnsTop,               where the two columns start, in pixels from the top
--     form, turnins }           Summary.FormData and Summary.TurnInData, as given
--
-- Each row is { label, cells = { { text, color } }, header?, fold? } (Widgets.Table).
function Summary.Layout(data, height)
	local periods = { header("", Summary.COLUMNS) }
	if data.today ~= nil then
		periods[#periods + 1] = row("Today", data.today, Summary.COLUMNS)
	end
	if data.week ~= nil then
		periods[#periods + 1] = row("This week", data.week, Summary.COLUMNS)
	end
	periods[#periods + 1] = row("All time", data.allTime, Summary.COLUMNS)

	local mapRows = {}
	for _, entry in ipairs(data.byMap or {}) do
		if entry.summary.games > 0 then
			mapRows[#mapRows + 1] = row(plain(entry.map), entry.summary, Summary.MAP_COLUMNS, true)
		end
	end

	local top = columnsTop(#periods)
	-- Room for map rows under the section title and the table header, above the records.
	local records = data.form ~= nil and #data.form.records or 0
	local recordsHeight = 0
	if records > 0 then
		recordsHeight = Summary.GAP + Widgets.SECTION_HEIGHT + records * Summary.SMALL_ROW_HEIGHT
	end
	local room = #mapRows
	if type(height) == "number" then
		room = math.floor((height - top - Widgets.SECTION_HEIGHT - recordsHeight) / Summary.ROW_HEIGHT) - 1
		if room < 1 then
			room = 1
		end
	end
	local maps = { header("Map", Summary.MAP_COLUMNS) }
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

	return {
		tiles = Summary.Tiles(data.total, data.filtered),
		periodTitle = data.filtered and Summary.PERIOD_TITLE_FILTERED or Summary.PERIOD_TITLE,
		periodNote = Chat.HonorNowLine(data.honorNow),
		periods = periods,
		maps = maps,
		columnsTop = top,
		form = data.form,
		turnins = data.turnins,
	}
end

-- Drawing ------------------------------------------------------------------------------

-- frame -> the widgets of the tab. Kept per frame so that a second build on the same frame
-- (Window.RegisterTab run again) reuses what the first one made.
local states = {}

local function showTip(owner)
	if type(owner.tip) == "table" then
		Widgets.ShowTip(owner, owner.tip.title, owner.tip.lines)
	end
end

-- An unnamed mouse area on the tab frame that shows its tip on hover.
local function hoverArea(frame)
	local area = CreateFrame("Frame", nil, frame)
	area:EnableMouse(true)
	area:SetScript("OnEnter", showTip)
	area:SetScript("OnLeave", Widgets.HideTip)
	area:Hide()
	return area
end

local function at(region, frame, x, y)
	region:ClearAllPoints()
	region:SetPoint("TOPLEFT", frame, "TOPLEFT", x, -y)
end

local function smallText(frame, color, justify)
	local text = Widgets.FontString(frame, "GameFontHighlightSmall")
	text:SetJustifyH(justify or "LEFT")
	Widgets.NoWrap(text)
	Widgets.PaintText(text, color or "text")
	text:Hide()
	return text
end

local function newTile(frame, index, width)
	local tile = CreateFrame("Frame", nil, frame)
	tile:SetPoint("TOPLEFT", frame, "TOPLEFT", (index - 1) * (width + Summary.GAP), 0)
	tile:SetSize(width, Summary.TILE_HEIGHT)
	Widgets.Fill(tile, "BACKGROUND", "panel")
	Widgets.Border(tile, "border")
	tile.caption = Widgets.FontString(tile, "GameFontHighlightSmall")
	tile.caption:SetPoint("TOPLEFT", tile, "TOPLEFT", 8, -7)
	Widgets.PaintText(tile.caption, "muted")
	tile.note = Widgets.FontString(tile, "GameFontHighlightSmall")
	tile.note:SetPoint("BOTTOMRIGHT", tile, "BOTTOMRIGHT", -8, 10)
	Widgets.PaintText(tile.note, "muted")
	tile.value = Widgets.FontString(tile, "GameFontHighlightLarge")
	tile.value:SetPoint("BOTTOMLEFT", tile, "BOTTOMLEFT", 8, 8)
	return tile
end

-- A label on the left and its value on the right of a line of the right column.
local function pair(state, frame, index)
	local entry = state.pairs[index]
	if entry == nil then
		entry = { label = smallText(frame, "muted"), value = smallText(frame, "text", "RIGHT") }
		entry.label:SetWidth(Summary.PAIR_LABEL_WIDTH)
		entry.value:SetWidth(Summary.RIGHT_WIDTH - Summary.PAIR_LABEL_WIDTH)
		state.pairs[index] = entry
	end
	return entry
end

local function hideAll(state)
	for _, section in pairs(state.sections) do
		section:Hide()
	end
	state.periodTable:Hide()
	state.mapTable:Hide()
	for _, area in ipairs(state.squares) do
		area:Hide()
	end
	state.recent:Hide()
	for _, entry in ipairs(state.pairs) do
		entry.label:Hide()
		entry.value:Hide()
	end
	for _, area in ipairs(state.records) do
		area:Hide()
	end
	state.turninHover:Hide()
	state.reputation:Hide()
end

-- Window.RegisterTab keeps a tab's frame when the tab registers again, so build can run
-- twice on the same frame: what the first build made is hidden and reused by the next
-- refresh instead of being left on screen.
local function build(frame, ctx)
	local state = states[frame]
	if state ~= nil then
		hideAll(state)
		return
	end
	local width = (ctx and ctx.width) or Window.ContentSize()
	state = { width = width, tiles = {}, squares = {}, pairs = {}, records = {} }

	local tileWidth = math.floor((width - 4 * Summary.GAP) / 5)
	for i = 1, 5 do
		state.tiles[i] = newTile(frame, i, tileWidth)
	end

	state.sections = {
		period = Widgets.Section(frame, Summary.PERIOD_TITLE),
		maps = Widgets.Section(frame, "By map"),
		form = Widgets.Section(frame, "Form"),
		records = Widgets.Section(frame, "Records"),
		turnins = Widgets.Section(frame, "Mark turn-ins"),
	}
	state.periodTable = Widgets.Table(frame, {
		labelWidth = Summary.LABEL_WIDTH,
		columnWidth = Summary.COLUMN_WIDTH,
		columns = #Summary.COLUMNS,
		lineHeight = Summary.ROW_HEIGHT,
	})
	state.mapTable = Widgets.Table(frame, {
		labelWidth = Summary.MAP_LABEL_WIDTH,
		columnWidths = Summary.MAP_COLUMN_WIDTHS,
		lineHeight = Summary.ROW_HEIGHT,
	})

	for i = 1, Summary.STRIP do
		local area = hoverArea(frame)
		area:SetSize(Summary.SQUARE, Summary.SQUARE)
		area.texture = area:CreateTexture(nil, "ARTWORK")
		area.texture:SetAllPoints(area)
		state.squares[i] = area
	end
	state.recent = smallText(frame, "text", "RIGHT")
	state.turninHover = hoverArea(frame)
	state.reputation = smallText(frame, "muted")
	state.reputation:SetWidth(Summary.RIGHT_WIDTH)
	states[frame] = state
end

-- A record line: the text, cut to the column's width, with the whole of it on hover.
local function record(state, frame, index)
	local area = state.records[index]
	if area == nil then
		area = hoverArea(frame)
		area:SetSize(state.mapTable.width, Summary.SMALL_ROW_HEIGHT)
		area.text = smallText(area)
		area.text:SetPoint("TOPLEFT", area, "TOPLEFT", 0, 0)
		area.text:SetWidth(state.mapTable.width)
		area.text:Show()
		state.records[index] = area
	end
	return area
end

local function refresh(frame, ctx)
	if states[frame] == nil then
		build(frame, ctx)
	end
	local state = states[frame]
	local dateTable
	if type(date) == "function" and ctx.now ~= nil then
		dateTable = date("*t", ctx.now)
	end
	local honorNow = ns.Tracker and ns.Tracker.ReadHonor() or nil
	local dateFn = type(date) == "function" and date or nil
	-- The names are read only when a turn-in is shown; a missing game layer shows the IDs.
	local names
	if type(ctx.turnins) == "table" and #ctx.turnins > 0 and ns.GameTurnIns ~= nil then
		local ok, result = pcall(ns.GameTurnIns.Names)
		names = ok and result or nil
	end
	local layout = Summary.Layout(Summary.Data(ctx, dateTable, honorNow, dateFn, names), ctx.height)
	hideAll(state)

	for i, tile in ipairs(state.tiles) do
		local data = layout.tiles[i]
		tile.caption:SetText(data.caption)
		tile.value:SetText(data.value)
		tile.note:SetText(data.note or "")
	end

	local sections = state.sections
	local y = Summary.TILE_HEIGHT + Summary.GAP
	sections.period:SetText(layout.periodTitle)
	sections.period:SetNote(layout.periodNote)
	sections.period:Place(0, y, state.width)
	state.periodTable:Draw(layout.periods, 0, y + Widgets.SECTION_HEIGHT)

	-- Left column: the maps, then the records.
	local top = layout.columnsTop
	local line = Summary.SMALL_ROW_HEIGHT
	local form = layout.form
	sections.maps:Place(0, top, state.mapTable.width)
	y = top + Widgets.SECTION_HEIGHT
	y = y + state.mapTable:Draw(layout.maps, 0, y) + Summary.GAP
	if form ~= nil and #form.records > 0 then
		sections.records:Place(0, y, state.mapTable.width)
		y = y + Widgets.SECTION_HEIGHT
		for i, text in ipairs(form.records) do
			local area = record(state, frame, i)
			at(area, frame, 0, y)
			area.text:SetText(text)
			area.tip = { title = text }
			area:Show()
			y = y + line
		end
	end

	-- Right column: form and turn-ins, each only when it has something to show.
	local x = state.width - Summary.RIGHT_WIDTH
	local used = 0
	local function drawPair(label, value)
		used = used + 1
		local entry = pair(state, frame, used)
		at(entry.label, frame, x, y)
		entry.label:SetText(label)
		entry.label:Show()
		at(entry.value, frame, x + Summary.PAIR_LABEL_WIDTH, y)
		entry.value:SetText(value)
		entry.value:Show()
		y = y + line
	end

	y = top
	if form ~= nil then
		sections.form:Place(x, y, Summary.RIGHT_WIDTH)
		y = y + Widgets.SECTION_HEIGHT
		-- The strip: one square per result, oldest on the left, then the recent winrate.
		for i, area in ipairs(state.squares) do
			local square = form.strip[i]
			if square ~= nil then
				at(area, frame, x + (i - 1) * (Summary.SQUARE + Summary.SQUARE_GAP), y)
				Widgets.PaintTexture(area.texture, square.color)
				area.tip = square
				area:Show()
			end
		end
		state.recent:ClearAllPoints()
		state.recent:SetPoint("TOPRIGHT", frame, "TOPLEFT", x + Summary.RIGHT_WIDTH, -y)
		state.recent:SetText(form.recent)
		state.recent:Show()
		y = y + Summary.SQUARE + Summary.GAP
		for _, streak in ipairs(form.streaks) do
			drawPair(streak[1], streak[2])
		end
		y = y + Summary.GAP
	end

	local turnins = layout.turnins
	if turnins ~= nil then
		sections.turnins:Place(x, y, Summary.RIGHT_WIDTH)
		y = y + Widgets.SECTION_HEIGHT
		local first = y
		for _, period in ipairs(turnins.periods) do
			drawPair(period[1], period[2])
		end
		if turnins.reputation ~= nil then
			at(state.reputation, frame, x, y)
			state.reputation:SetText("Reputation: " .. turnins.reputation)
			state.reputation:Show()
			y = y + line
		end
		-- Every number again, with the marks and factions by name, on hover.
		at(state.turninHover, frame, x, first)
		state.turninHover:SetSize(Summary.RIGHT_WIDTH, y - first)
		state.turninHover.tip = turnins.tip
		state.turninHover:Show()
	end
end

-- Exposed so a spec can register the tab again on the same frame.
Summary.Build, Summary.Refresh = build, refresh

Window.RegisterTab("summary", build, refresh)
