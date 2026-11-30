-- Views/ChartsTab.lua — the Charts tab of the /bgl show window: per-map winrate, wins and
-- losses, honor and marks, next to the table that holds the same numbers.
--
-- Views layer: every number comes from Stats.ByMap over the filtered matches (ctx.filtered,
-- so the filter bar applies), and every chart row, scale and tooltip from
-- Logic/ChartData.lua; the toolkit (Views/Charts.lua) draws them. This file only picks the
-- maps that fit and lays the parts out. ChartsTab.Data takes plain data and is tested with
-- busted; only build and refresh at the bottom create frames.
--
--   top     the table: one row per charted map (games, W/L/D/left, winrate, honor, marks),
--           always visible; the maps past ChartsTab.MAX_MAPS are folded into
--           "...and N more maps"
--   bottom  one chart at a time, picked by a row of buttons (one thing per tab): winrate
--           (ratio axis), W/L stacked (win, loss, neutral), honor, marks. Each chart is a
--           toolkit handle made the first time it is shown and redrawn with :Update.
--
-- The window shell (Views/Window.lua) handles the states every tab shares: unusable saved
-- data, no match yet, no match for the filters and the match in progress.
local _, ns = ...

local ChartsTab = {}
ns.ChartsTab = ChartsTab

local Stats = assert(ns.Stats, "Logic/Stats.lua must be loaded before Views/ChartsTab.lua")
local ChartData = assert(ns.ChartData, "Logic/ChartData.lua must be loaded before Views/ChartsTab.lua")
local Window = assert(ns.Window, "Views/Window.lua must be loaded before Views/ChartsTab.lua")
local Charts = assert(ns.Charts, "Views/Charts.lua must be loaded before Views/ChartsTab.lua")

ChartsTab.MAX_MAPS = 8

-- The charts, in the order of their buttons.
ChartsTab.VIEWS = { "winrate", "wl", "honor", "marks" }
ChartsTab.VIEW_LABELS = { winrate = "Winrate", wl = "W/L", honor = "Honor", marks = "Marks" }
ChartsTab.DEFAULT_VIEW = "winrate"

-- The table columns after the map column.
ChartsTab.COLUMNS = { "Games", "W", "L", "D", "Left", "Winrate", "Honor", "Marks" }

-- Shown when the filtered matches hold no map with a result: there is nothing to chart.
ChartsTab.NO_MAP = "No battleground with a map and a result to chart yet."

-- Geometry (pixels). The table takes at most MAX_MAPS + 2 lines (header and fold), the
-- buttons one row, the chart MAX_MAPS rows and its axis: about 310 px, inside the content
-- height of Window.ContentSize() with the filter bar.
ChartsTab.LINE_HEIGHT = 14
ChartsTab.LABEL_WIDTH = 130
ChartsTab.COLUMN_WIDTH = 52
ChartsTab.BUTTON_WIDTH = 70
ChartsTab.BUTTON_HEIGHT = 18
ChartsTab.GAP = 6
ChartsTab.CHART_ROW_HEIGHT = 12
ChartsTab.CHART_ROW_GAP = 3

-- The colour of each count column; every other cell is plain text.
local COUNT_COLOR = { W = "win", L = "loss", D = "neutral", Left = "neutral" }

-- The toolkit options of each chart besides its position and size.
local CHART_OPTS = {
	winrate = { kind = "bars", ratio = true, color = "win" },
	wl = { kind = "stacked" },
	honor = { kind = "bars", color = "neutral" },
	marks = { kind = "bars", color = "neutral" },
}

local function isNumber(value)
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

-- A count as text, with the rule the ChartData tooltips use: whole numbers without a
-- decimal point, others with one decimal; blank when the summary does not have it.
local function countText(value)
	if not isNumber(value) then
		return ""
	end
	if value == math.floor(value) then
		return string.format("%d", value)
	end
	return string.format("%.1f", value)
end

-- A 0-1 winrate as the tooltip shows it ("66.7%"), or "-" when there is none.
local function winrateText(value)
	if not isNumber(value) then
		return "-"
	end
	return string.format("%.1f%%", value * 100)
end

-- A name the game reported, made safe for a font string: a pipe would start an escape.
local function plain(text)
	return (string.gsub(tostring(text), "|", "||"))
end

-- One table line: the label (escaped) and the cells of ChartsTab.COLUMNS from a summary
-- { games, wins, losses, draws, left, winrate, honor, marks }. Pure; the Trends tab draws
-- its bucket lines with it too, so both tables read the same way.
function ChartsTab.TableRow(label, summary)
	local values = {
		Games = countText(summary.games),
		W = countText(summary.wins),
		L = countText(summary.losses),
		D = countText(summary.draws),
		Left = countText(summary.left),
		Winrate = winrateText(summary.winrate),
		Honor = countText(summary.honor),
		Marks = countText(summary.marks),
	}
	local cells = {}
	for i, column in ipairs(ChartsTab.COLUMNS) do
		cells[i] = { text = values[column], color = COUNT_COLOR[column] or "text" }
	end
	return { label = plain(label), cells = cells }
end

-- The header line of the table, its first column titled title.
function ChartsTab.TableHeader(title)
	local cells = {}
	for i, column in ipairs(ChartsTab.COLUMNS) do
		cells[i] = { text = column, color = "muted" }
	end
	return { label = title, cells = cells, header = true }
end

-- What the tab shows, from byMap = Stats.ByMap(filtered matches, settings), keeping at most
-- maxMaps maps (ChartsTab.MAX_MAPS when nil) in the byMap order. Pure. Returns
--
--   { empty,                   true when byMap has no row: the tab shows ChartsTab.NO_MAP
--     maps,                    the charted byMap rows
--     more,                    how many maps were left out
--     rows = { { label, cells = { { text, color } }, header?, fold? } },  the table
--     charts = { winrate, wl, honor, marks } }   the toolkit rows, from Logic/ChartData.lua
function ChartsTab.Data(byMap, maxMaps)
	maxMaps = maxMaps or ChartsTab.MAX_MAPS
	local maps = {}
	local total = 0
	for _, entry in ipairs(type(byMap) == "table" and byMap or {}) do
		if type(entry) == "table" and type(entry.map) == "string" and type(entry.summary) == "table" then
			total = total + 1
			if #maps < maxMaps then
				maps[#maps + 1] = entry
			end
		end
	end

	local rows = { ChartsTab.TableHeader("Map") }
	for _, entry in ipairs(maps) do
		rows[#rows + 1] = ChartsTab.TableRow(entry.map, entry.summary)
	end
	local more = total - #maps
	if more > 0 then
		rows[#rows + 1] = {
			label = string.format("...and %d more map%s", more, more == 1 and "" or "s"),
			cells = {},
			fold = true,
		}
	end

	return {
		empty = total == 0,
		maps = maps,
		more = more,
		rows = rows,
		charts = {
			winrate = ChartData.PerMap(maps, "winrate"),
			wl = ChartData.StackedWL(maps),
			honor = ChartData.PerMap(maps, "honor"),
			marks = ChartData.PerMap(maps, "marks"),
		},
	}
end

-- Drawing ------------------------------------------------------------------------------

-- frame -> { lines = { { label, cells } }, buttons = { key -> button }, handles = { key ->
-- chart handle }, message, view }. Kept per frame so that a second build on the same
-- frame (Window.RegisterTab run again) reuses what the first one made.
local states = {}

local function noWrap(fontString)
	if type(fontString.SetWordWrap) == "function" then
		fontString:SetWordWrap(false)
	end
end

local function line(state, frame, index)
	local entry = state.lines[index]
	if entry ~= nil then
		return entry
	end
	local y = -(index - 1) * ChartsTab.LINE_HEIGHT
	entry = { cells = {} }
	entry.label = Window.FontString(frame, "GameFontHighlightSmall")
	entry.label:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, y)
	entry.label:SetWidth(ChartsTab.LABEL_WIDTH)
	entry.label:SetJustifyH("LEFT")
	noWrap(entry.label)
	for i = 1, #ChartsTab.COLUMNS do
		local cell = Window.FontString(frame, "GameFontHighlightSmall")
		cell:SetPoint("TOPLEFT", frame, "TOPLEFT", ChartsTab.LABEL_WIDTH + (i - 1) * ChartsTab.COLUMN_WIDTH, y)
		cell:SetWidth(ChartsTab.COLUMN_WIDTH)
		cell:SetJustifyH("RIGHT")
		noWrap(cell)
		entry.cells[i] = cell
	end
	state.lines[index] = entry
	return entry
end

local function hideLine(entry)
	entry.label:Hide()
	for _, cell in ipairs(entry.cells) do
		cell:Hide()
	end
end

local function drawLine(entry, data)
	entry.label:SetText(data.label)
	entry.label:SetWidth(data.fold and ChartsTab.LABEL_WIDTH * 3 or ChartsTab.LABEL_WIDTH)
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

local function paintButtons(state)
	for key, button in pairs(state.buttons) do
		if key == state.view then
			button.active:Show()
			Window.PaintText(button.label, "text")
		else
			button.active:Hide()
			Window.PaintText(button.label, "muted")
		end
	end
end

local function newButton(state, frame, key)
	local button = CreateFrame("Button", nil, frame)
	button:SetSize(ChartsTab.BUTTON_WIDTH, ChartsTab.BUTTON_HEIGHT)
	button.active = button:CreateTexture(nil, "BACKGROUND")
	button.active:SetAllPoints(button)
	Window.PaintTexture(button.active, "tabActive")
	local highlight = button:CreateTexture(nil, "HIGHLIGHT")
	highlight:SetAllPoints(button)
	Window.PaintTexture(highlight, "highlight")
	button.label = Window.FontString(button, "GameFontHighlightSmall")
	button.label:SetPoint("CENTER", button, "CENTER", 0, 0)
	button.label:SetText(ChartsTab.VIEW_LABELS[key])
	button:SetScript("OnClick", function()
		state.view = key
		paintButtons(state)
		Window.Refresh()
	end)
	return button
end

local function hideAll(state)
	for _, entry in ipairs(state.lines) do
		hideLine(entry)
	end
	for _, button in pairs(state.buttons) do
		button:Hide()
	end
	for _, handle in pairs(state.handles) do
		handle:Hide()
	end
	state.message:Hide()
end

-- Window.RegisterTab keeps a tab's frame when the tab registers again, so build can run
-- twice on the same frame: what the first build made is hidden and reused by the next
-- refresh instead of being left on screen.
local function build(frame)
	local state = states[frame]
	if state ~= nil then
		hideAll(state)
		return
	end
	state = { lines = {}, buttons = {}, handles = {}, view = ChartsTab.DEFAULT_VIEW }
	for _, key in ipairs(ChartsTab.VIEWS) do
		state.buttons[key] = newButton(state, frame, key)
		state.buttons[key]:Hide()
	end
	state.message = Window.FontString(frame)
	state.message:SetPoint("CENTER", frame, "CENTER", 0, 0)
	Window.PaintText(state.message, "muted")
	state.message:SetText(ChartsTab.NO_MAP)
	state.message:Hide()
	states[frame] = state
end

local function refresh(frame, ctx)
	if states[frame] == nil then
		build(frame)
	end
	local state = states[frame]
	local data = ChartsTab.Data(Stats.ByMap(ctx.filtered or ctx.matches, ctx.settings))

	if data.empty then
		hideAll(state)
		state.message:Show()
		return
	end
	state.message:Hide()

	for i, row in ipairs(data.rows) do
		drawLine(line(state, frame, i), row)
	end
	for i = #data.rows + 1, #state.lines do
		hideLine(state.lines[i])
	end

	local y = #data.rows * ChartsTab.LINE_HEIGHT + ChartsTab.GAP
	for i, key in ipairs(ChartsTab.VIEWS) do
		local button = state.buttons[key]
		button:ClearAllPoints()
		button:SetPoint("TOPLEFT", frame, "TOPLEFT", (i - 1) * (ChartsTab.BUTTON_WIDTH + 4), -y)
		button:Show()
	end
	paintButtons(state)
	y = y + ChartsTab.BUTTON_HEIGHT + ChartsTab.GAP

	for key, handle in pairs(state.handles) do
		if key ~= state.view then
			handle:Hide()
		end
	end
	local spec = CHART_OPTS[state.view]
	local opts = {
		x = 0,
		y = y,
		width = ctx.width,
		ratio = spec.ratio,
		color = spec.color,
		labelWidth = ChartsTab.LABEL_WIDTH,
		rowHeight = ChartsTab.CHART_ROW_HEIGHT,
		rowGap = ChartsTab.CHART_ROW_GAP,
	}
	local rows = data.charts[state.view]
	local handle = state.handles[state.view]
	if handle == nil then
		if spec.kind == "stacked" then
			handle = Charts.Stacked(frame, rows, opts)
		else
			handle = Charts.Bars(frame, rows, opts)
		end
		state.handles[state.view] = handle
	else
		handle:Update(rows, opts)
	end
end

-- Exposed so a spec can register the tab again on the same frame.
ChartsTab.Build, ChartsTab.Refresh = build, refresh

Window.RegisterTab("charts", build, refresh)
