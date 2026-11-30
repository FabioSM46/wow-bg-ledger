-- Views/TrendsTab.lua — the Trends tab of the /bgl show window: winrate, games, honor and
-- marks per day or per week, over the last 7 days, the last 30 days or all time.
--
-- Views layer: the buckets come from Logic/Trends.lua, the rolling winrate from
-- Logic/Form.lua, every chart row and tooltip line from Logic/ChartData.lua; the toolkit
-- (Views/Charts.lua) draws them. This file picks the period, the table lines and the chart
-- and lays the parts out. TrendsTab.Data and TrendsTab.Source take plain data and are tested
-- with busted; only build and refresh at the bottom create frames.
--
--   top     the period cycle button (kept in memory, Last 30 days by default), one button
--           per chart and a note that the filter bar's period does not apply here: the
--           map and result filters do, the period is this tab's own
--   middle  the table: one line per day (or week) with games, newest first, at most
--           TrendsTab.MAX_ROWS, the older ones folded into "...and N earlier days";
--           always visible, a chart never replaces it
--   bottom  one chart at a time (one thing per tab): winrate (per bucket, green, and the
--           rolling winrate over the last TrendsTab.ROLLING matches, white), games (stacked
--           columns: win, loss, neutral), honor and marks (columns with the running total
--           as a line on the right axis). Each chart is a toolkit handle made the first
--           time it is shown and redrawn with :Update.
--
-- The window shell (Views/Window.lua) handles unusable saved data, no match yet and the
-- match in progress. The tab registers with ownMatches, so the shell does not hide it when
-- the filter bar's period keeps no match: a selection with no battleground in the tab's
-- period shows TrendsTab.NO_MATCH and keeps the period button, to pick another one.
local _, ns = ...

local TrendsTab = {}
ns.TrendsTab = TrendsTab

local Trends = assert(ns.Trends, "Logic/Trends.lua must be loaded before Views/TrendsTab.lua")
local Form = assert(ns.Form, "Logic/Form.lua must be loaded before Views/TrendsTab.lua")
local ChartData = assert(ns.ChartData, "Logic/ChartData.lua must be loaded before Views/TrendsTab.lua")
local Window = assert(ns.Window, "Views/Window.lua must be loaded before Views/TrendsTab.lua")
local Charts = assert(ns.Charts, "Views/Charts.lua must be loaded before Views/TrendsTab.lua")
local Filters = assert(ns.Filters, "Views/Filters.lua must be loaded before Views/TrendsTab.lua")
local ChartsTab = assert(ns.ChartsTab, "Views/ChartsTab.lua must be loaded before Views/TrendsTab.lua")

-- The periods, in the order the cycle button goes through them.
TrendsTab.PERIODS = { "7days", "30days", "all" }
TrendsTab.PERIOD_LABELS = { ["7days"] = "Last 7 days", ["30days"] = "Last 30 days", all = "All time" }
TrendsTab.DEFAULT_PERIOD = "30days"

-- The charts, in the order of their buttons.
TrendsTab.VIEWS = { "winrate", "games", "honor", "marks" }
TrendsTab.VIEW_LABELS = { winrate = "Winrate", games = "Games", honor = "Honor", marks = "Marks" }
TrendsTab.DEFAULT_VIEW = "winrate"

-- The window of the rolling winrate, in matches.
TrendsTab.ROLLING = 20

TrendsTab.MAX_ROWS = 6

TrendsTab.NO_MATCH = "No battleground in this period."
TrendsTab.NOTE = "Filter bar period: not used here"

-- Geometry (pixels). The buttons take one row, the caption one line, the table at most
-- MAX_ROWS + 2 lines (header and fold), the chart Charts.PLOT_HEIGHT: about 300 px, inside
-- the content height of Window.ContentSize() with the filter bar.
TrendsTab.LINE_HEIGHT = 14
TrendsTab.LABEL_WIDTH = 110
TrendsTab.COLUMN_WIDTH = 52
TrendsTab.PERIOD_WIDTH = 120
TrendsTab.BUTTON_WIDTH = 64
TrendsTab.BUTTON_HEIGHT = 18
TrendsTab.GAP = 6

-- The toolkit and options of each chart besides its position and size.
local CHART_OPTS = {
	winrate = { kind = "line", ratio = true },
	games = { kind = "columns" },
	honor = { kind = "columns", color = "neutral" },
	marks = { kind = "columns", color = "neutral" },
}

local UNIT_WORDS = { day = { "day", "days" }, week = { "week", "weeks" } }

-- The caption over each chart; %s is "day" or "week".
local CAPTIONS = {
	winrate = "Winrate per %s (green) and over the last %d matches (white).",
	games = "Games per %s: wins green, losses red, draws and leaves grey.",
	honor = "Honor per %s (columns, left axis) and its running total (line, right axis).",
	marks = "Marks per %s (columns, left axis) and their running total (line, right axis).",
}

local function isNumber(value)
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

-- The calendar table of ts through dateOf, or nil when it cannot be read.
local function calendar(dateOf, ts)
	if type(dateOf) ~= "function" then
		return nil
	end
	local ok, t = pcall(dateOf, ts)
	if ok and type(t) == "table" then
		return t
	end
	return nil
end

-- What a bucket is called in the table and the tooltips: "11-30", or "Week of 11-24".
local function title(bucket, unit)
	local label = bucket.label ~= "" and bucket.label or "?"
	if unit == "week" then
		return "Week of " .. label
	end
	return label
end

-- The matches of the tab: matches through the filter bar's map and result filters, with
-- its period left out (the tab has its own). state is Window.filter. Pure.
function TrendsTab.Source(matches, state)
	-- A copy of the whole state with only the period overridden, so a filter the bar gains
	-- later applies here as on the other tabs.
	local filters = {}
	for key, value in pairs(type(state) == "table" and state or {}) do
		filters[key] = value
	end
	filters.period = "all"
	return Filters.Apply(matches, filters)
end

-- The rolling winrate at the end of each bucket: for bucket i, the entry of rolling (from
-- Form.RollingWinrate, in time order) of the last match ending before the next bucket
-- starts (before to for the last one). Nil before the first match. Picks, computes nothing.
local function rollingAt(rolling, buckets, to)
	local out = {}
	local j = 0
	for i = 1, #buckets do
		local stop = buckets[i + 1] and buckets[i + 1].start or to
		while rolling[j + 1] ~= nil and isNumber(rolling[j + 1].endedAt) and rolling[j + 1].endedAt < stop do
			j = j + 1
		end
		out[i] = j > 0 and rolling[j].winrate or nil
	end
	return out
end

-- An overlay line of a running total: one point per column, its tooltip from ChartData.
local function runningTotal(buckets, titles, field, name)
	local totals = Trends.Cumulative(buckets, field)
	local points = {}
	for i = 1, #buckets do
		points[i] = { x = i, y = totals[i], tooltip = ChartData.PointTooltip(titles[i], name, totals[i]) }
	end
	return { key = field .. "Total", points = points }
end

-- What the tab shows for matches (already through TrendsTab.Source) under settings, for
-- period ("7days", "30days" or "all"), with the clock now and dateOf(ts) = date("*t", ts).
-- maxRows defaults to TrendsTab.MAX_ROWS. Pure. Returns
--
--   { period, unit, from, to,
--     empty,                     true when no bucket holds a game: the tab shows NO_MATCH
--     buckets,                   Trends.Buckets over the period
--     more,                      how many buckets with games the table leaves out
--     rows = { { label, cells, header?, fold? } },   the table, newest first
--     caption,                   the sentence over the current chart (per view)
--     captions = { view -> text },
--     charts = { winrate = <Line series>, games = <Columns rows>,
--                honor = { rows, overlay }, marks = { rows, overlay } } }
function TrendsTab.Data(matches, settings, period, now, dateOf, maxRows)
	maxRows = maxRows or TrendsTab.MAX_ROWS
	if TrendsTab.PERIOD_LABELS[period] == nil then
		period = TrendsTab.DEFAULT_PERIOD
	end
	local data = { period = period, empty = true, buckets = {}, more = 0, rows = {}, captions = {}, charts = {} }
	local from, to, unit = Trends.PeriodRange(period, now, calendar(dateOf, now), matches)
	if from == nil then
		return data
	end
	data.from, data.to, data.unit = from, to, unit

	local buckets = Trends.Buckets(matches, settings, unit, from, to, dateOf)
	data.buckets = buckets

	-- Each bucket as a Stats.ByMap row, so the tooltips and chart rows are those of the
	-- Charts tab, titled by the bucket.
	local titles, entries = {}, {}
	for i, bucket in ipairs(buckets) do
		titles[i] = title(bucket, unit)
		entries[i] = { map = titles[i], summary = bucket }
		if isNumber(bucket.games) and bucket.games > 0 then
			data.empty = false
		end
	end

	local words = UNIT_WORDS[unit]
	for _, view in ipairs(TrendsTab.VIEWS) do
		data.captions[view] = string.format(CAPTIONS[view], words[1], TrendsTab.ROLLING)
	end

	-- The table: the buckets with games, newest first.
	data.rows[1] = ChartsTab.TableHeader(unit == "week" and "Week" or "Day")
	local withGames = 0
	for i = #buckets, 1, -1 do
		local bucket = buckets[i]
		if isNumber(bucket.games) and bucket.games > 0 then
			withGames = withGames + 1
			if withGames <= maxRows then
				data.rows[#data.rows + 1] = ChartsTab.TableRow(titles[i], bucket)
			end
		end
	end
	data.more = math.max(0, withGames - maxRows)
	if data.more > 0 then
		data.rows[#data.rows + 1] = {
			label = string.format("...and %d earlier %s", data.more, words[data.more == 1 and 1 or 2]),
			cells = {},
			fold = true,
		}
	end

	-- Winrate: the bucket's own (green) and the rolling one at the end of the bucket.
	local perBucket = ChartData.PerMap(entries, "winrate")
	local rolling = rollingAt(Form.RollingWinrate(matches, TrendsTab.ROLLING, settings), buckets, to)
	local own, last = {}, {}
	local rollingName = string.format("Last %d matches", TrendsTab.ROLLING)
	for i, row in ipairs(perBucket) do
		own[i] = { x = i, y = row.value, tooltip = row.tooltip, label = buckets[i].label }
		last[i] = { x = i, y = rolling[i], tooltip = ChartData.PointTooltip(titles[i], rollingName, rolling[i], true) }
	end
	data.charts.winrate = {
		{ key = "winrate", color = "win", points = own },
		{ key = "rolling", color = "text", points = last },
	}

	local function columns(rows)
		for i, row in ipairs(rows) do
			row.label = buckets[i].label
		end
		return rows
	end
	data.charts.games = columns(ChartData.StackedWL(entries))
	data.charts.honor = {
		rows = columns(ChartData.PerMap(entries, "honor")),
		overlay = runningTotal(buckets, titles, "honor", "Honor in the period"),
	}
	data.charts.marks = {
		rows = columns(ChartData.PerMap(entries, "marks")),
		overlay = runningTotal(buckets, titles, "marks", "Marks in the period"),
	}
	return data
end

-- Drawing ------------------------------------------------------------------------------

-- frame -> { lines, buttons = { view -> button }, period (button), note, caption, message,
-- handles = { view -> chart handle }, view, periodKey }. Kept per frame so that a second
-- build on the same frame (Window.RegisterTab run again) reuses what the first one made.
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
	entry = { cells = {} }
	entry.label = Window.FontString(frame, "GameFontHighlightSmall")
	entry.label:SetWidth(TrendsTab.LABEL_WIDTH)
	entry.label:SetJustifyH("LEFT")
	noWrap(entry.label)
	for i = 1, #ChartsTab.COLUMNS do
		local cell = Window.FontString(frame, "GameFontHighlightSmall")
		cell:SetWidth(TrendsTab.COLUMN_WIDTH)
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

local function drawLine(frame, entry, data, y)
	entry.label:ClearAllPoints()
	entry.label:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -y)
	entry.label:SetText(data.label)
	entry.label:SetWidth(data.fold and TrendsTab.LABEL_WIDTH * 3 or TrendsTab.LABEL_WIDTH)
	Window.PaintText(entry.label, (data.header or data.fold) and "muted" or "text")
	entry.label:Show()
	for i, cell in ipairs(entry.cells) do
		local value = data.cells[i]
		cell:ClearAllPoints()
		cell:SetPoint("TOPLEFT", frame, "TOPLEFT", TrendsTab.LABEL_WIDTH + (i - 1) * TrendsTab.COLUMN_WIDTH, -y)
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

local function newButton(frame, width, text)
	local button = CreateFrame("Button", nil, frame)
	button:SetSize(width, TrendsTab.BUTTON_HEIGHT)
	button.active = button:CreateTexture(nil, "BACKGROUND")
	button.active:SetAllPoints(button)
	Window.PaintTexture(button.active, "tabActive")
	local highlight = button:CreateTexture(nil, "HIGHLIGHT")
	highlight:SetAllPoints(button)
	Window.PaintTexture(highlight, "highlight")
	button.label = Window.FontString(button, "GameFontHighlightSmall")
	button.label:SetPoint("CENTER", button, "CENTER", 0, 0)
	button.label:SetText(text)
	return button
end

local function showHint(button)
	if type(GameTooltip) ~= "table" or type(GameTooltip.SetOwner) ~= "function" then
		return
	end
	GameTooltip:SetOwner(button, "ANCHOR_BOTTOM")
	GameTooltip:SetText(Filters.HINT)
	GameTooltip:Show()
end

local function hideHint()
	if type(GameTooltip) == "table" and type(GameTooltip.Hide) == "function" then
		GameTooltip:Hide()
	end
end

local function periodText(state)
	return "Period: " .. TrendsTab.PERIOD_LABELS[state.periodKey]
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
	state.period:Hide()
	state.note:Hide()
	state.caption:Hide()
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
	state = {
		lines = {},
		buttons = {},
		handles = {},
		view = TrendsTab.DEFAULT_VIEW,
		periodKey = TrendsTab.DEFAULT_PERIOD,
	}

	state.period = newButton(frame, TrendsTab.PERIOD_WIDTH, "")
	state.period:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
	state.period:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	state.period:SetScript("OnClick", function(_, mouseButton)
		local step = mouseButton == "RightButton" and -1 or 1
		state.periodKey = Filters.Next(TrendsTab.PERIODS, state.periodKey, step)
		Window.Refresh()
	end)
	state.period:SetScript("OnEnter", showHint)
	state.period:SetScript("OnLeave", hideHint)
	state.period:Hide()

	local x = TrendsTab.PERIOD_WIDTH + 4
	for _, key in ipairs(TrendsTab.VIEWS) do
		local button = newButton(frame, TrendsTab.BUTTON_WIDTH, TrendsTab.VIEW_LABELS[key])
		button:SetPoint("TOPLEFT", frame, "TOPLEFT", x, 0)
		button:SetScript("OnClick", function()
			state.view = key
			paintButtons(state)
			Window.Refresh()
		end)
		button:Hide()
		state.buttons[key] = button
		x = x + TrendsTab.BUTTON_WIDTH + 4
	end

	state.note = Window.FontString(frame, "GameFontHighlightSmall")
	state.note:SetPoint("TOPLEFT", frame, "TOPLEFT", x + 4, -3)
	Window.PaintText(state.note, "muted")
	state.note:SetText(TrendsTab.NOTE)
	state.note:Hide()

	state.caption = Window.FontString(frame, "GameFontHighlightSmall")
	state.caption:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -(TrendsTab.BUTTON_HEIGHT + TrendsTab.GAP))
	state.caption:SetJustifyH("LEFT")
	Window.PaintText(state.caption, "muted")
	state.caption:Hide()

	state.message = Window.FontString(frame)
	state.message:SetPoint("CENTER", frame, "CENTER", 0, 0)
	Window.PaintText(state.message, "muted")
	state.message:SetText(TrendsTab.NO_MATCH)
	state.message:Hide()
	states[frame] = state
end

local function dateOf(ts)
	if type(date) ~= "function" then
		return nil
	end
	return date("*t", ts)
end

local function refresh(frame, ctx)
	if states[frame] == nil then
		build(frame)
	end
	local state = states[frame]
	local matches = TrendsTab.Source(ctx.matches, Window.filter)
	local data = TrendsTab.Data(matches, ctx.settings, state.periodKey, ctx.now, dateOf)

	hideAll(state)
	state.period.label:SetText(periodText(state))
	Window.PaintText(state.period.label, "text")
	state.period:Show()
	state.note:Show()
	if data.empty then
		state.message:Show()
		return
	end

	for _, button in pairs(state.buttons) do
		button:Show()
	end
	paintButtons(state)
	state.caption:SetText(data.captions[state.view])
	state.caption:Show()

	local y = TrendsTab.BUTTON_HEIGHT + TrendsTab.GAP + TrendsTab.LINE_HEIGHT
	for i, row in ipairs(data.rows) do
		drawLine(frame, line(state, frame, i), row, y)
		y = y + TrendsTab.LINE_HEIGHT
	end
	y = y + TrendsTab.GAP

	local spec = CHART_OPTS[state.view]
	local chart = data.charts[state.view]
	local rows, overlay = chart, nil
	if state.view == "honor" or state.view == "marks" then
		rows, overlay = chart.rows, chart.overlay
	end
	local opts = {
		x = 0,
		y = y,
		width = ctx.width,
		height = Charts.PLOT_HEIGHT,
		ratio = spec.ratio,
		color = spec.color,
		overlay = overlay,
	}
	local handle = state.handles[state.view]
	if handle == nil then
		if spec.kind == "line" then
			handle = Charts.Line(frame, rows, opts)
		else
			handle = Charts.Columns(frame, rows, opts)
		end
		state.handles[state.view] = handle
	else
		handle:Update(rows, opts)
	end
end

-- Exposed so a spec can register the tab again on the same frame.
TrendsTab.Build, TrendsTab.Refresh = build, refresh

-- ownMatches: the tab reads ctx.matches through TrendsTab.Source, so a filter bar period
-- that keeps no match must not hide it behind the shell's "No match for these filters.".
Window.RegisterTab("trends", build, refresh, { ownMatches = true })
