-- Views/History.lua — the History tab: one row per match, sortable by column.
--
-- Views layer: it reads the matches the window hands it (ctx.filtered, the filter bar's
-- result, or every match of the character without one), sorts them through Query.Sort
-- and shows them. It computes no number: the honor delta comes from Query.HonorDelta and
-- every other value is a raw field of the record, only formatted here. The formatting,
-- the sort toggle, the scroll clamp and the scroll-bar geometry are pure functions,
-- tested with busted; only the frame code at the bottom touches the game.
--
-- Rows come from a fixed pool (History.MAX_ROWS at most) reused while scrolling: no frame
-- is created per match. The mouse wheel scrolls, and a slim bar on the right shows where
-- the visible rows sit. Hovering a row shows the full record in the game tooltip.
--
-- The sort order and the scroll position live in this file only (History.state): they
-- are not saved, so the stored shape does not change.
local _, ns = ...

local History = {}
ns.History = History

local Query = assert(ns.Query, "Logic/Query.lua must be loaded before Views/History.lua")
local Window = assert(ns.Window, "Views/Window.lua must be loaded before Views/History.lua")

-- The columns, in display order. key is the Query.Sort column; descending is the
-- direction a first click on the header sorts in (largest or newest first for numbers
-- and dates, alphabetical or win-first for map and result).
History.COLUMNS = {
	{ key = "date", label = "Date", width = 112, justify = "LEFT", descending = true },
	{ key = "map", label = "Map", width = 134, justify = "LEFT", descending = false },
	{ key = "result", label = "Result", width = 56, justify = "LEFT", descending = false },
	{ key = "duration", label = "Duration", width = 62, justify = "RIGHT", descending = true },
	{ key = "honor", label = "Honor", width = 56, justify = "RIGHT", descending = true },
	{ key = "kb", label = "KB", width = 40, justify = "RIGHT", descending = true },
	{ key = "hk", label = "HK", width = 40, justify = "RIGHT", descending = true },
	{ key = "deaths", label = "Deaths", width = 50, justify = "RIGHT", descending = true },
}

History.MISSING = "-"
History.DATE_FORMAT = "%Y-%m-%d %H:%M"
History.MAX_ROWS = 15
History.ROW_HEIGHT = 20
History.HEADER_HEIGHT = 20
History.SCROLL_STEP = 3
History.BAR_WIDTH = 4
History.MIN_THUMB = 12
-- The arrow after the active header: plain characters every client font has.
History.ARROW_DOWN = " v"
History.ARROW_UP = " ^"

-- The labels and colour keys of the results; draws and early leaves share the neutral
-- colour (AGENTS.md: colour signals state).
local RESULT_LABEL = { win = "Win", loss = "Loss", draw = "Draw", left = "Left" }
local RESULT_COLOR = { win = "win", loss = "loss", draw = "neutral", left = "neutral" }

-- The sort order and scroll position shown; the default is date, newest first.
History.state = { column = "date", descending = true, offset = 0 }

-- Pure helpers ------------------------------------------------------------------------

-- A real number: not nil, not a string, not NaN.
local function isNumber(value)
	return type(value) == "number" and value == value
end

-- A text the game reported, made safe for a font string: a pipe would start an escape.
local function plain(text)
	return (string.gsub(tostring(text), "|", "||"))
end

local function column(key)
	for _, entry in ipairs(History.COLUMNS) do
		if entry.key == key then
			return entry
		end
	end
	return nil
end

-- A timestamp as History.DATE_FORMAT through dateFn (the game's date), or "-" when the
-- timestamp or dateFn is unusable.
function History.FormatTime(timestamp, dateFn)
	if not isNumber(timestamp) or type(dateFn) ~= "function" then
		return History.MISSING
	end
	local ok, text = pcall(dateFn, History.DATE_FORMAT, timestamp)
	if not ok or type(text) ~= "string" then
		return History.MISSING
	end
	return text
end

-- Seconds as m:ss (minutes are not folded into hours: "75:03"), or "-" when unknown.
function History.FormatDuration(seconds)
	if not isNumber(seconds) or seconds < 0 then
		return History.MISSING
	end
	local whole = math.floor(seconds + 0.5)
	return string.format("%d:%02d", math.floor(whole / 60), whole % 60)
end

-- A count or delta as an integer, or "-" when unknown: a missing value is never "0".
function History.FormatNumber(value)
	if not isNumber(value) then
		return History.MISSING
	end
	return string.format("%d", value)
end

local function scoreValue(match, name)
	local score = match.score
	if type(score) ~= "table" then
		return nil
	end
	return score[name]
end

-- The time a row's Date shows: endedAt, else startedAt, the same time Query.Sort and the
-- period filters use, so the column reads in the order it sorts.
local function rowTime(match)
	if isNumber(match.endedAt) then
		return match.endedAt
	end
	return match.startedAt
end

-- The cells of one row, as text, plus the colour key of the Result cell:
--   { date, map, result, duration, honor, kb, hk, deaths, resultColor }
-- Every missing value is "-". resultColor is nil for an unknown result (plain text).
function History.FormatRow(match, dateFn)
	if type(match) ~= "table" then
		match = {}
	end
	local map = match.map
	return {
		date = History.FormatTime(rowTime(match), dateFn),
		map = (type(map) == "string" and map ~= "") and plain(map) or History.MISSING,
		result = RESULT_LABEL[match.result] or History.MISSING,
		resultColor = RESULT_COLOR[match.result],
		duration = History.FormatDuration(match.duration),
		honor = History.FormatNumber(Query.HonorDelta(match)),
		kb = History.FormatNumber(scoreValue(match, "killingBlows")),
		hk = History.FormatNumber(scoreValue(match, "honorableKills")),
		deaths = History.FormatNumber(scoreValue(match, "deaths")),
	}
end

-- A raw value for the tooltip: strings made safe, anything else through tostring, "-"
-- for nil.
local function raw(value)
	if value == nil then
		return History.MISSING
	end
	return plain(value)
end

-- The tooltip of a row: a title and the full record as { label, value } pairs.
function History.TooltipLines(match, dateFn)
	if type(match) ~= "table" then
		match = {}
	end
	local row = History.FormatRow(match, dateFn)
	local title = row.map
	local lines = {
		{ "Result", row.result },
		{ "Start", History.FormatTime(match.startedAt, dateFn) },
		{ "End", History.FormatTime(match.endedAt, dateFn) },
		{ "Duration", row.duration },
		{ "Faction", raw(match.faction) },
		{ "Winner (raw)", raw(match.winnerRaw) },
		{ "Honor before", History.FormatNumber(match.honorBefore) },
		{ "Honor after", History.FormatNumber(match.honorAfter) },
		{ "Honor", row.honor },
		{ "Killing blows", row.kb },
		{ "Honorable kills", row.hk },
		{ "Deaths", row.deaths },
		{ "Instance", raw(match.instanceId) },
	}
	return title, lines
end

-- The sort state after a click on a column header: the active column reverses, another
-- column starts in its own default direction. The scroll position goes back to the top.
-- An unknown column leaves the state as it is. Returns a new table.
function History.NextSort(state, key)
	state = type(state) == "table" and state or History.state
	local entry = column(key)
	if entry == nil then
		return { column = state.column, descending = state.descending, offset = state.offset or 0 }
	end
	if state.column == key then
		return { column = key, descending = not state.descending, offset = 0 }
	end
	return { column = key, descending = entry.descending, offset = 0 }
end

-- A header's text: the label, with an arrow when it is the active sort column.
function History.HeaderLabel(key, state)
	local entry = column(key)
	local label = entry and entry.label or tostring(key)
	if type(state) == "table" and state.column == key then
		return label .. (state.descending and History.ARROW_DOWN or History.ARROW_UP)
	end
	return label
end

-- The first row shown (0-based), clamped so the pool never runs past either end:
-- between 0 and total - visible (0 when everything fits).
function History.ClampOffset(offset, total, visible)
	if not isNumber(offset) then
		offset = 0
	end
	if not isNumber(total) or total < 0 then
		total = 0
	end
	if not isNumber(visible) or visible < 1 then
		visible = 1
	end
	local maxOffset = math.max(0, math.floor(total) - math.floor(visible))
	offset = math.floor(offset)
	if offset < 0 then
		return 0
	end
	if offset > maxOffset then
		return maxOffset
	end
	return offset
end

-- The scroll bar's thumb as height, top (pixels from the top of a track trackHeight
-- high), or nil when every row fits and there is nothing to scroll.
function History.ThumbLayout(offset, total, visible, trackHeight)
	if not isNumber(total) or not isNumber(visible) or not isNumber(trackHeight) then
		return nil
	end
	if visible < 1 or total <= visible or trackHeight <= 0 then
		return nil
	end
	local height = math.max(math.min(History.MIN_THUMB, trackHeight), trackHeight * visible / total)
	local maxOffset = total - visible
	local top = (trackHeight - height) * History.ClampOffset(offset, total, visible) / maxOffset
	return height, top
end

-- How many pooled rows fit in a content area height high, at most History.MAX_ROWS.
function History.VisibleRows(height)
	if not isNumber(height) then
		return 1
	end
	local fit = math.floor((height - History.HEADER_HEIGHT) / History.ROW_HEIGHT)
	return math.max(1, math.min(History.MAX_ROWS, fit))
end

-- Frames -----------------------------------------------------------------------------

local view -- the frames and the last sorted rows, nil until the tab is first built

local function gameDate()
	if type(date) == "function" then
		return date
	end
	return nil
end

local function tooltip()
	if type(GameTooltip) == "table" and type(GameTooltip.SetOwner) == "function" then
		return GameTooltip
	end
	return nil
end

local function showTooltip(row)
	local tip = tooltip()
	if tip == nil or row.match == nil then
		return
	end
	local title, lines = History.TooltipLines(row.match, gameDate())
	tip:SetOwner(row, "ANCHOR_RIGHT")
	tip:ClearLines()
	-- Only r, g, b: AddLine's fourth argument is the wrap flag, not an alpha.
	local lr, lg, lb = ns.ColorRGBA("muted")
	local vr, vg, vb = ns.ColorRGBA("text")
	tip:AddLine(title, vr, vg, vb)
	for _, line in ipairs(lines) do
		if type(tip.AddDoubleLine) == "function" then
			tip:AddDoubleLine(line[1], line[2], lr, lg, lb, vr, vg, vb)
		else
			tip:AddLine(line[1] .. ": " .. line[2], vr, vg, vb)
		end
	end
	tip:Show()
end

local function hideTooltip(row)
	local tip = tooltip()
	if tip == nil then
		return
	end
	if type(tip.IsOwned) ~= "function" or tip:IsOwned(row) then
		tip:Hide()
	end
end

local function cell(parent, entry, x, height)
	local fontString = Window.FontString(parent)
	fontString:SetPoint("TOPLEFT", parent, "TOPLEFT", x + 2, 0)
	fontString:SetSize(entry.width - 4, height)
	fontString:SetJustifyH(entry.justify)
	if type(fontString.SetWordWrap) == "function" then
		fontString:SetWordWrap(false)
	end
	return fontString
end

local function placeThumb()
	local total = view.rows and #view.rows or 0
	local trackHeight = view.visible * History.ROW_HEIGHT
	local height, top = History.ThumbLayout(History.state.offset, total, view.visible, trackHeight)
	if height == nil then
		view.track:Hide()
		view.thumb:Hide()
		return
	end
	view.track:Show()
	view.thumb:Show()
	view.thumb:ClearAllPoints()
	view.thumb:SetPoint("TOPRIGHT", view.frame, "TOPRIGHT", 0, -(History.HEADER_HEIGHT + top))
	view.thumb:SetSize(History.BAR_WIDTH, height)
end

-- Fills the pooled rows from view.rows at the current offset.
local function draw()
	local rows = view.rows or {}
	local state = History.state
	state.offset = History.ClampOffset(state.offset, #rows, view.visible)
	local dateFn = gameDate()
	for i, row in ipairs(view.pool) do
		local match = rows[state.offset + i]
		row.match = match
		if match == nil then
			row:Hide()
		else
			local cells = History.FormatRow(match, dateFn)
			for _, entry in ipairs(History.COLUMNS) do
				row.cells[entry.key]:SetText(cells[entry.key])
			end
			Window.PaintText(row.cells.result, cells.resultColor or "text")
			row:Show()
		end
	end
	for _, entry in ipairs(History.COLUMNS) do
		view.headers[entry.key].label:SetText(History.HeaderLabel(entry.key, state))
	end
	placeThumb()
	-- The record under the cursor may have changed: show the new one.
	if view.hovered ~= nil then
		if view.hovered.match ~= nil and view.hovered:IsShown() then
			showTooltip(view.hovered)
		else
			hideTooltip(view.hovered)
			view.hovered = nil
		end
	end
end

local function scroll(delta)
	if view == nil or not isNumber(delta) then
		return
	end
	local rows = view.rows or {}
	local offset = History.state.offset - delta * History.SCROLL_STEP
	History.state.offset = History.ClampOffset(offset, #rows, view.visible)
	draw()
end

local function onWheel(_, delta)
	scroll(delta)
end

local function header(frame, entry, x)
	local button = CreateFrame("Button", nil, frame)
	button:SetPoint("TOPLEFT", frame, "TOPLEFT", x, 0)
	button:SetSize(entry.width, History.HEADER_HEIGHT)
	local highlight = button:CreateTexture(nil, "HIGHLIGHT")
	highlight:SetAllPoints(button)
	Window.PaintTexture(highlight, "highlight")
	button.label = cell(button, entry, 0, History.HEADER_HEIGHT)
	Window.PaintText(button.label, "muted")
	button:SetScript("OnClick", function()
		History.state = History.NextSort(History.state, entry.key)
		Window.Refresh()
	end)
	return button
end

local function poolRow(frame, index)
	local row = CreateFrame("Button", nil, frame)
	row:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -(History.HEADER_HEIGHT + (index - 1) * History.ROW_HEIGHT))
	row:SetSize(view.tableWidth, History.ROW_HEIGHT)
	local highlight = row:CreateTexture(nil, "HIGHLIGHT")
	highlight:SetAllPoints(row)
	Window.PaintTexture(highlight, "highlight")
	row.cells = {}
	local x = 0
	for _, entry in ipairs(History.COLUMNS) do
		row.cells[entry.key] = cell(row, entry, x, History.ROW_HEIGHT)
		if entry.key ~= "result" then
			Window.PaintText(row.cells[entry.key], "text")
		end
		x = x + entry.width
	end
	row:EnableMouseWheel(true)
	row:SetScript("OnMouseWheel", onWheel)
	row:SetScript("OnEnter", function(self)
		view.hovered = self
		showTooltip(self)
	end)
	row:SetScript("OnLeave", function(self)
		if view.hovered == self then
			view.hovered = nil
		end
		hideTooltip(self)
	end)
	-- A frame hidden under the cursor gets no OnLeave: closing the window or switching tab
	-- while hovering a row hides the rows (OnHide fires on children too), so the tooltip
	-- goes with them instead of staying on screen.
	row:SetScript("OnHide", function(self)
		if view.hovered == self then
			view.hovered = nil
			hideTooltip(self)
		end
	end)
	row:Hide()
	return row
end

function History.Build(frame, ctx)
	view = { frame = frame, headers = {}, pool = {}, rows = {} }
	view.visible = History.VisibleRows(ctx and ctx.height)
	local x = 0
	for _, entry in ipairs(History.COLUMNS) do
		view.headers[entry.key] = header(frame, entry, x)
		x = x + entry.width
	end
	view.tableWidth = x
	for index = 1, view.visible do
		view.pool[index] = poolRow(frame, index)
	end

	view.track = frame:CreateTexture(nil, "BACKGROUND")
	view.track:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, -History.HEADER_HEIGHT)
	view.track:SetSize(History.BAR_WIDTH, view.visible * History.ROW_HEIGHT)
	Window.PaintTexture(view.track, "track")
	view.thumb = frame:CreateTexture(nil, "ARTWORK")
	Window.PaintTexture(view.thumb, "muted")

	frame:EnableMouseWheel(true)
	frame:SetScript("OnMouseWheel", onWheel)
end

function History.Refresh(_, ctx)
	if view == nil then
		return
	end
	local state = History.state
	view.rows = Query.Sort(ctx and ctx.filtered or {}, state.column, state.descending)
	draw()
end

-- Mouse-wheel scrolling, for the spec: delta 1 is one notch up, -1 one notch down.
History.Scroll = scroll

Window.RegisterTab("history", History.Build, History.Refresh)
