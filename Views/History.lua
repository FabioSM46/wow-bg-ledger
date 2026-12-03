-- Views/History.lua — the History tab: one row per match, sortable by column.
--
-- Views layer: it reads the matches the window hands it (ctx.filtered, the filter bar's
-- result, or every match of the scope shown without one), sorts them through Query.Sort
-- and shows them. In the account scope a Character column names whose match each row is,
-- read from ctx.keyOf (Account.Scope): the record itself does not carry it. It computes
-- no number: the honor comes from Query.MatchHonor (D11) and every other value is a raw
-- field of the record, only formatted here. The formatting, the sort toggle, the scroll
-- clamp and the scroll-bar geometry are pure functions, tested with busted; only the
-- frame code at the bottom touches the game.
--
-- Rows come from a fixed pool (History.MAX_ROWS at most) reused while scrolling: no frame
-- is created per match. The mouse wheel scrolls, and a slim bar on the right shows where
-- the visible rows sit. Hovering a row shows the full record in the game tooltip.
--
-- Reading aids: a thin strip in the colour of the result opens every row, so wins and
-- losses can be scanned down the left edge; every other row is faintly striped; the header
-- of the sort column carries a caret, and hovering a header says what the column holds and
-- that a click sorts by it.
--
-- The sort order and the scroll position live in this file only (History.state): they
-- are not saved, so the stored shape does not change.
local _, ns = ...

local History = {}
ns.History = History

local Query = assert(ns.Query, "Logic/Query.lua must be loaded before Views/History.lua")
local Window = assert(ns.Window, "Views/Window.lua must be loaded before Views/History.lua")
local Widgets = assert(ns.Widgets, "Views/Widgets.lua must be loaded before Views/History.lua")

-- The columns, in display order. key is the Query.Sort column; descending is the
-- direction a first click on the header sorts in (largest or newest first for numbers
-- and dates, alphabetical or win-first for map and result).
-- hint is what the header's tooltip says the column holds.
History.COLUMNS = {
	{ key = "date", label = "Date", width = 124, justify = "LEFT", descending = true, hint = "When the match ended" },
	{ key = "map", label = "Map", width = 176, justify = "LEFT", descending = false, hint = "The battleground" },
	{
		key = "result",
		label = "Result",
		width = 64,
		justify = "LEFT",
		descending = false,
		hint = "Win, loss, draw or left early",
	},
	{
		key = "duration",
		label = "Duration",
		width = 72,
		justify = "RIGHT",
		descending = true,
		hint = "Minutes and seconds",
	},
	{
		key = "honor",
		label = "Honor",
		width = 68,
		justify = "RIGHT",
		descending = true,
		hint = "Honor gained in the match",
	},
	{ key = "kb", label = "KB", width = 52, justify = "RIGHT", descending = true, hint = "Killing blows" },
	{ key = "hk", label = "HK", width = 52, justify = "RIGHT", descending = true, hint = "Honorable kills" },
	{ key = "deaths", label = "Deaths", width = 62, justify = "RIGHT", descending = true, hint = "Deaths" },
}

-- The columns in the account scope: the same, plus Character after Date, with Map and
-- the numbers narrowed so the table still fits the content frame. Character is not
-- sortable (sortable = false): Query.Sort sorts the records, which do not carry it.
History.ACCOUNT_COLUMNS = {
	{ key = "date", label = "Date", width = 124, justify = "LEFT", descending = true, hint = "When the match ended" },
	{ key = "character", label = "Character", width = 120, justify = "LEFT", sortable = false, hint = "Who played it" },
	{ key = "map", label = "Map", width = 132, justify = "LEFT", descending = false, hint = "The battleground" },
	{
		key = "result",
		label = "Result",
		width = 54,
		justify = "LEFT",
		descending = false,
		hint = "Win, loss, draw or left early",
	},
	{
		key = "duration",
		label = "Duration",
		width = 64,
		justify = "RIGHT",
		descending = true,
		hint = "Minutes and seconds",
	},
	{
		key = "honor",
		label = "Honor",
		width = 58,
		justify = "RIGHT",
		descending = true,
		hint = "Honor gained in the match",
	},
	{ key = "kb", label = "KB", width = 40, justify = "RIGHT", descending = true, hint = "Killing blows" },
	{ key = "hk", label = "HK", width = 40, justify = "RIGHT", descending = true, hint = "Honorable kills" },
	{ key = "deaths", label = "Deaths", width = 52, justify = "RIGHT", descending = true, hint = "Deaths" },
}

History.MISSING = "-"
History.DATE_FORMAT = "%Y-%m-%d %H:%M"
History.MAX_ROWS = 20
History.ROW_HEIGHT = 20
History.HEADER_HEIGHT = 22
History.SCROLL_STEP = 3
History.BAR_WIDTH = 4
History.MIN_THUMB = 12
-- The strip in the colour of the result at the start of every row, and the room it takes.
History.STRIP_WIDTH = 3
History.INSET = 8
History.SORT_HINT = "Click to sort; click again to reverse."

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
	for _, entry in ipairs(History.ACCOUNT_COLUMNS) do
		if entry.key == key then
			return entry
		end
	end
	return nil
end

-- The columns shown for a scope: History.ACCOUNT_COLUMNS for "account", History.COLUMNS
-- for anything else.
function History.Columns(scope)
	if scope == "account" then
		return History.ACCOUNT_COLUMNS
	end
	return History.COLUMNS
end

-- A character key for a cell: safe for a font string, "-" when unknown.
local function characterText(character)
	if type(character) ~= "string" or character == "" then
		return History.MISSING
	end
	return plain(character)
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
--   { date, character, map, result, duration, honor, kb, hk, deaths, resultColor }
-- character is the character key the window names for the match (ctx.keyOf), given only
-- in the account scope; the character cell is nil without it and "-" when it is "".
-- Every other missing value is "-". resultColor is nil for an unknown result (plain text).
function History.FormatRow(match, dateFn, character)
	if type(match) ~= "table" then
		match = {}
	end
	local map = match.map
	return {
		date = History.FormatTime(rowTime(match), dateFn),
		character = character ~= nil and characterText(character) or nil,
		map = (type(map) == "string" and map ~= "") and plain(map) or History.MISSING,
		result = RESULT_LABEL[match.result] or History.MISSING,
		resultColor = RESULT_COLOR[match.result],
		duration = History.FormatDuration(match.duration),
		honor = History.FormatNumber(Query.MatchHonor(match)),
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

-- The tooltip of a row: a title and the full record as { label, value } pairs. With a
-- character (the account scope) the first pair names it.
function History.TooltipLines(match, dateFn, character)
	if type(match) ~= "table" then
		match = {}
	end
	local row = History.FormatRow(match, dateFn, character)
	local title = row.map
	local lines = {}
	if character ~= nil then
		lines[1] = { "Character", row.character }
	end
	for _, line in ipairs({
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
	}) do
		lines[#lines + 1] = line
	end
	return title, lines
end

-- The sort state after a click on a column header: the active column reverses, another
-- column starts in its own default direction. The scroll position goes back to the top.
-- An unknown or unsortable column leaves the state as it is. Returns a new table.
function History.NextSort(state, key)
	state = type(state) == "table" and state or History.state
	local entry = column(key)
	if entry == nil or entry.sortable == false then
		return { column = state.column, descending = state.descending, offset = state.offset or 0 }
	end
	if state.column == key then
		return { column = key, descending = not state.descending, offset = 0 }
	end
	return { column = key, descending = entry.descending, offset = 0 }
end

-- The caret of a header: "down" or "up" when it is the active sort column (down for
-- descending), nil otherwise.
function History.HeaderCaret(key, state)
	if type(state) ~= "table" or state.column ~= key then
		return nil
	end
	return state.descending and "down" or "up"
end

-- A header's tooltip: its title and lines. An unsortable column does not offer the sort.
function History.HeaderHint(key)
	local entry = column(key)
	if entry == nil then
		return tostring(key), {}
	end
	local lines = {}
	if entry.sortable ~= false then
		lines[1] = History.SORT_HINT
	end
	return entry.hint or entry.label, lines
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

local function showTooltip(row)
	if row.match == nil then
		return
	end
	local title, lines = History.TooltipLines(row.match, gameDate(), row.character)
	Widgets.ShowTip(row, title, lines)
end

local hideTooltip = Widgets.HideTip

local function cell(parent)
	local fontString = Window.FontString(parent)
	if type(fontString.SetWordWrap) == "function" then
		fontString:SetWordWrap(false)
	end
	return fontString
end

-- Puts a cell at x in its parent, entry.width wide.
local function placeCell(fontString, parent, entry, x, height)
	fontString:ClearAllPoints()
	fontString:SetPoint("TOPLEFT", parent, "TOPLEFT", x + 2, 0)
	fontString:SetSize(entry.width - 6, height)
	fontString:SetJustifyH(entry.justify)
	fontString:Show()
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
	local showCharacter = view.columns == History.ACCOUNT_COLUMNS
	for i, row in ipairs(view.pool) do
		local match = rows[state.offset + i]
		row.match = match
		row.character = nil
		if showCharacter and match ~= nil then
			-- "" when the window names no character for it: the cell and tooltip show "-".
			row.character = view.keyOf[match] or ""
		end
		if match == nil then
			row:Hide()
		else
			local cells = History.FormatRow(match, dateFn, row.character)
			for _, entry in ipairs(view.columns) do
				row.cells[entry.key]:SetText(cells[entry.key])
			end
			Window.PaintText(row.cells.result, cells.resultColor or "text")
			Window.PaintTexture(row.strip, cells.resultColor or "track")
			row:Show()
		end
	end
	for _, entry in ipairs(view.columns) do
		local button = view.headers[entry.key]
		local direction = History.HeaderCaret(entry.key, state)
		Window.PaintText(button.label, direction and "text" or "muted")
		if direction ~= nil then
			button.caret:SetDirection(direction)
			button.caret:Show()
		else
			button.caret:Hide()
		end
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

-- A header button for a column; layout() places it. An unsortable column has no click
-- and no highlight. The caret sits after the label of a left-aligned column and before
-- the label of a right-aligned one, so it never covers the text.
local function header(frame, entry)
	local button = CreateFrame("Button", nil, frame)
	if entry.sortable ~= false then
		Widgets.Fill(button, "HIGHLIGHT", "highlight")
		button:SetScript("OnClick", function()
			History.state = History.NextSort(History.state, entry.key)
			Window.Refresh()
		end)
	end
	button.label = cell(button)
	button.label:SetText(entry.label)
	Window.PaintText(button.label, "muted")
	button.caret = Widgets.Caret(button, "down", "accent")
	button.caret:Hide()
	button:SetScript("OnEnter", function(self)
		local title, lines = History.HeaderHint(entry.key)
		Widgets.ShowTip(self, title, lines, "ANCHOR_TOP")
	end)
	button:SetScript("OnLeave", hideTooltip)
	return button
end

-- A pooled row, with a cell for every column of either scope; layout() places them.
local function poolRow(frame, index)
	local row = CreateFrame("Button", nil, frame)
	row:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -(History.HEADER_HEIGHT + (index - 1) * History.ROW_HEIGHT))
	if index % 2 == 0 then
		Widgets.Fill(row, "BACKGROUND", "stripe")
	end
	Widgets.Fill(row, "HIGHLIGHT", "highlight")
	row.strip = row:CreateTexture(nil, "ARTWORK")
	row.strip:SetPoint("TOPLEFT", row, "TOPLEFT", 0, -2)
	row.strip:SetSize(History.STRIP_WIDTH, History.ROW_HEIGHT - 4)
	row.cells = {}
	for _, entry in ipairs(History.ACCOUNT_COLUMNS) do
		row.cells[entry.key] = cell(row)
		if entry.key ~= "result" then
			Window.PaintText(row.cells[entry.key], "text")
		end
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

-- Places the headers and the row cells for a column set and hides the others.
local function layout(columns)
	view.columns = columns
	local shown, x = {}, History.INSET
	for _, entry in ipairs(columns) do
		shown[entry.key] = true
		local button = view.headers[entry.key]
		button:ClearAllPoints()
		button:SetPoint("TOPLEFT", view.frame, "TOPLEFT", x, 0)
		button:SetSize(entry.width, History.HEADER_HEIGHT)
		button:Show()
		placeCell(button.label, button, entry, 0, History.HEADER_HEIGHT - 2)
		button.caret:ClearAllPoints()
		if entry.justify == "RIGHT" then
			-- Right-aligned text ends at the column's edge: the caret goes at its start.
			button.caret:SetPoint("LEFT", button, "LEFT", 0, 0)
		else
			button.caret:SetPoint("RIGHT", button, "RIGHT", -6, 0)
		end
		for _, row in ipairs(view.pool) do
			placeCell(row.cells[entry.key], row, entry, x, History.ROW_HEIGHT)
		end
		x = x + entry.width
	end
	for key, button in pairs(view.headers) do
		if not shown[key] then
			button:Hide()
			for _, row in ipairs(view.pool) do
				row.cells[key]:Hide()
			end
		end
	end
	for _, row in ipairs(view.pool) do
		row:SetSize(x, History.ROW_HEIGHT)
	end
end

function History.Build(frame, ctx)
	view = { frame = frame, headers = {}, pool = {}, rows = {}, keyOf = {} }
	view.visible = History.VisibleRows(ctx and ctx.height)
	for _, entry in ipairs(History.ACCOUNT_COLUMNS) do
		view.headers[entry.key] = header(frame, entry)
	end
	for index = 1, view.visible do
		view.pool[index] = poolRow(frame, index)
	end
	layout(History.Columns(ctx and ctx.scope))

	-- A line between the column titles and the rows.
	view.rule = frame:CreateTexture(nil, "ARTWORK")
	view.rule:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -(History.HEADER_HEIGHT - 2))
	view.rule:SetSize((ctx and ctx.width) or Window.ContentSize(), 1)
	Window.PaintTexture(view.rule, "border")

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
	local columns = History.Columns(ctx and ctx.scope)
	if columns ~= view.columns then
		layout(columns)
	end
	view.keyOf = ctx and type(ctx.keyOf) == "table" and ctx.keyOf or {}
	local state = History.state
	view.rows = Query.Sort(ctx and ctx.filtered or {}, state.column, state.descending)
	draw()
end

-- Mouse-wheel scrolling, for the spec: delta 1 is one notch up, -1 one notch down.
History.Scroll = scroll

Window.RegisterTab("history", History.Build, History.Refresh)
