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
--   bottom  one row per map of the filtered matches; the rows that do not fit are
--           folded into "...and N more maps", like /bgl
--
-- The window shell (Views/Window.lua) handles the states every tab shares: unusable
-- saved data, no match yet, no match for the filters and the match in progress.
local _, ns = ...

local Summary = {}
ns.Summary = Summary

local Chat = assert(ns.Chat, "Views/Chat.lua must be loaded before Views/Summary.lua")
local Window = assert(ns.Window, "Views/Window.lua must be loaded before Views/Summary.lua")

Summary.ROW_HEIGHT = 16
Summary.LABEL_WIDTH = 160
Summary.COLUMN_WIDTH = 52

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

-- The numbers the tab shows, from ctx (see Views/Window.lua), dateTable =
-- date("*t", ctx.now) and honorNow, the honor total the game reports (or nil). The total
-- and the per-map rows are Chat.Collect over ctx.filtered; today, this week and all time
-- are Chat.Collect over ctx.matches.
-- Returns { total, byMap, today, week, allTime, filtered, honorNow }: filtered is true
-- when a match filter is in use (ctx.filtered is not ctx.matches itself).
function Summary.Data(ctx, dateTable, honorNow)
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

-- The rows the tab draws, from what Summary.Data returns, in at most maxRows rows (nil:
-- no limit). Pure: returns { top = { rows }, maps = { rows } }, each row
-- { label, cells, header?, wide? }. The top table ends with the "Honor now" line, a wide
-- label with no cells. Only maps with games are listed, as in /bgl; draws and early
-- leaves show only when not zero. When the maps do not fit, the last row that fits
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

	local maps = { header("Map", Summary.MAP_COLUMNS) }
	-- Room left for map rows once the top table, a blank row and the map header are drawn.
	local room = maxRows and (maxRows - #top - 2) or #mapRows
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
	return { top = top, maps = maps }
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

local function hide(entry)
	entry.label:Hide()
	for _, cell in ipairs(entry.cells) do
		cell:Hide()
	end
end

local function draw(entry, data)
	entry.label:SetText(data.label)
	entry.label:SetWidth((data.fold or data.wide) and Summary.LABEL_WIDTH * 2 or Summary.LABEL_WIDTH)
	Window.PaintText(entry.label, (data.header or data.fold) and "muted" or "text")
	entry.label:Show()
	for i, cell in ipairs(entry.cells) do
		local value = data.cells[i]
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
	local rows = Summary.Rows(Summary.Data(ctx, dateTable, honorNow), maxRows)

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
	local pool = lines[frame]
	for i = index + 1, #pool do
		hide(pool[i])
	end
end

-- Exposed so a spec can register the tab again on the same frame.
Summary.Build, Summary.Refresh = build, refresh

Window.RegisterTab("summary", build, refresh)
