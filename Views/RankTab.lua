-- Views/RankTab.lua — the Rank tab of the /bgl show window: the Season PvP rank, the rank
-- goal and when it is reached, and which battleground gives the most rank points (issue #114).
--
-- Views layer: every number comes from Logic/Rank.lua (ByMap, Progress, Goal),
-- Logic/Projection.lua (RankPace, MatchesPerDay, Estimate) and Logic/ChartData.lua (the
-- chart rows and tooltips); the current rank comes from Game/Tracker.lua (ReadRank,
-- ReadRankTotal). RankTab.Data takes plain data and is tested with busted; only build and
-- refresh at the bottom create frames and read the game.
--
--   top      two panels side by side: "Season rank" (the rank, a bar of the points inside
--            it, the season total, the week's cap and what is left to it) and "Goal" (the
--            rank goal, picked in its top right corner, what is left, the pace and the
--            estimate, or the sentence saying why there is none)
--   middle   "By battleground": the table of Rank.ByMap, fastest first
--   bottom   one chart at a time, picked from joined buttons: rank points per hour by
--            battleground (bars), or the season total over time with the week's cap (line)
--
-- The table and the per-hour chart follow the window's scope; the current rank, the goal's
-- pace and the progress line are always the current character's (rank points belong to one
-- character, and a total of several characters means nothing). The
-- tab reads ctx.matches (ownMatches) and does not follow the filter bar (filters = false).
-- The window shell handles unusable saved data, no match yet and the match in progress.
local _, ns = ...

local RankTab = {}
ns.RankTab = RankTab

local Rank = assert(ns.Rank, "Logic/Rank.lua must be loaded before Views/RankTab.lua")
local Projection = assert(ns.Projection, "Logic/Projection.lua must be loaded before Views/RankTab.lua")
local ChartData = assert(ns.ChartData, "Logic/ChartData.lua must be loaded before Views/RankTab.lua")
local Schema = assert(ns.Schema, "Logic/Schema.lua must be loaded before Views/RankTab.lua")
local Account = assert(ns.Account, "Logic/Account.lua must be loaded before Views/RankTab.lua")
local Window = assert(ns.Window, "Views/Window.lua must be loaded before Views/RankTab.lua")
local Widgets = assert(ns.Widgets, "Views/Widgets.lua must be loaded before Views/RankTab.lua")
local Charts = assert(ns.Charts, "Views/Charts.lua must be loaded before Views/RankTab.lua")
local Menu = assert(ns.Menu, "Views/Menu.lua must be loaded before Views/RankTab.lua")

-- The charts, in the order of their buttons.
RankTab.VIEWS = { "perHour", "progress" }
RankTab.VIEW_LABELS = { perHour = "Per hour by battleground", progress = "Season total" }
RankTab.VIEW_WIDTHS = { perHour = 170, progress = 110 }
RankTab.DEFAULT_VIEW = "perHour"

-- The table columns after the battleground column.
RankTab.COLUMNS = { "Matches", "At cap", "Points", "Per match", "Per hour" }

-- The goal list's first choice: no goal set, the next rank.
RankTab.NEXT = "next"

RankTab.NO_RANK = "The game reports no PvP rank for this character."
RankTab.NO_DATA = "No match with rank points yet: play a battleground and it will be measured."

-- Geometry (pixels): two panels of up to 6 lines, the table (header and up to MAX_MAPS maps), the
-- chart picker and the chart, inside Window.ContentSize().
RankTab.MAX_MAPS = 5
RankTab.LINE_HEIGHT = 16
RankTab.PANEL_HEIGHT = 150
RankTab.BUTTON_HEIGHT = 20
RankTab.CHOICE_WIDTH = 110
RankTab.LABEL_WIDTH = 150
RankTab.COLUMN_WIDTH = 74
RankTab.INSET = 10
RankTab.BAR_HEIGHT = 8
RankTab.GAP = 8
RankTab.CHART_ROW_HEIGHT = 14
RankTab.CHART_ROW_GAP = 4

local SCOPE_WORDS = { character = "this character", account = "every character of the account" }

local function isNumber(value)
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function whole(value)
	if not isNumber(value) then
		return "-"
	end
	return string.format("%d", math.floor(value + 0.5))
end

local function decimal(value)
	return string.format("%.1f", value)
end

local function plain(text)
	return (string.gsub(tostring(text), "|", "||"))
end

-- "2026-12-04" through dateOf(ts) = date("*t", ts), or nil when it cannot be read.
local function day(dateOf, ts)
	if type(dateOf) ~= "function" or not isNumber(ts) then
		return nil
	end
	local ok, t = pcall(dateOf, ts)
	if not ok or type(t) ~= "table" or not (isNumber(t.year) and isNumber(t.month) and isNumber(t.day)) then
		return nil
	end
	return string.format("%04d-%02d-%02d", t.year, t.month, t.day)
end

-- A fraction in [0, 1] for the progress bar, or nil when it cannot be read.
local function fraction(part, total)
	if not isNumber(part) or not isNumber(total) or total <= 0 then
		return nil
	end
	return math.max(0, math.min(1, part / total))
end

-- The "Season rank" panel: what the game reports now.
local function rankPanel(reading)
	local panel = { heading = "Season rank", rows = {} }
	if type(reading) ~= "table" then
		panel.message = RankTab.NO_RANK
		return panel
	end
	local rows = panel.rows
	local of = isNumber(reading.maxLevel) and (" of " .. whole(reading.maxLevel)) or ""
	rows[#rows + 1] = { label = "Rank (this character)", text = whole(reading.level) .. of }
	if isNumber(reading.threshold) then
		rows[#rows + 1] = { label = "In rank", text = whole(reading.earned) .. " / " .. whole(reading.threshold) }
		panel.bar = fraction(reading.earned, reading.threshold)
		if panel.bar ~= nil then
			panel.barText = string.format("%d%%", math.floor(panel.bar * 100 + 0.5))
		end
	else
		rows[#rows + 1] = { label = "In rank", text = whole(reading.earned) }
	end
	rows[#rows + 1] = { label = "Season total", text = whole(reading.total) }
	if isNumber(reading.weekCapTotal) then
		local level = isNumber(reading.weekMaxLevel) and (" (rank " .. whole(reading.weekMaxLevel) .. ")") or ""
		rows[#rows + 1] = { label = "Week's cap", text = whole(reading.weekCapTotal) .. level }
	end
	if isNumber(reading.total) and isNumber(reading.weekCapTotal) then
		rows[#rows + 1] = { label = "To the cap", text = whole(math.max(0, reading.weekCapTotal - reading.total)) }
	end
	return panel
end

-- The estimate rows: matches left, hours left, matches a day and the date.
-- dateLabel names the date row ("Estimated date", or "Cap reached on").
local function estimateRows(rows, remaining, pace, rate, input, dateLabel)
	local estimate = Projection.Estimate(remaining, pace, rate.perDay, input.now)
	rows[#rows + 1] = { label = "Matches left", text = estimate.matches and whole(estimate.matches) or "-" }
	rows[#rows + 1] = {
		label = "Hours left",
		text = estimate.hours and decimal(estimate.hours) or "too few timed matches",
		color = estimate.hours and "text" or "muted",
	}
	local date = day(input.dateOf, estimate.date)
	if date ~= nil then
		rows[#rows + 1] = { label = dateLabel, text = date }
	elseif not isNumber(rate.perDay) then
		rows[#rows + 1] = {
			label = dateLabel,
			text = string.format("needs %d matches in %d days", Projection.MIN_MATCHES, Projection.DEFAULT_DAYS),
			color = "muted",
		}
	end
end

-- "Based on the last 20 matches (14 with rank points, 2 at the cap left out)."
local function basisLine(basis, scope)
	if type(basis) ~= "table" then
		return nil
	end
	local capped = ""
	if isNumber(basis.capped) and basis.capped > 0 then
		capped = string.format(", %d at the cap left out", basis.capped)
	end
	return string.format(
		"Pace of %s: the last %d matches (%d with rank points%s).",
		SCOPE_WORDS[scope] or SCOPE_WORDS.character,
		basis.n or Projection.DEFAULT_LAST_N,
		basis.matches or 0,
		capped
	)
end

-- The "Goal" panel: the rank goal, what is left and when it is reached.
local function goalPanel(input, goal)
	local panel = { heading = "Goal", rows = {}, notes = {} }
	local target = input.goals and input.goals.rankTarget
	panel.choice = target and ("Rank " .. whole(target)) or "Next rank"
	if goal == nil then
		panel.message = RankTab.NO_RANK
		return panel
	end
	if goal.max then
		panel.message = "Highest rank reached."
		return panel
	end
	local rows = panel.rows
	rows[#rows + 1] = { label = "Target", text = "Rank " .. whole(goal.targetLevel) }
	if goal.remaining == nil then
		panel.message = "The game reports no total for this rank."
		return panel
	end
	rows[#rows + 1] = { label = "Remaining", text = whole(goal.remaining) }
	if goal.reached then
		panel.message = string.format("Goal reached: rank %s.", whole(goal.targetLevel))
		return panel
	end
	if goal.atCap then
		panel.message = "At this week's cap: no more rank points until the cap rises."
		return panel
	end

	local pace = Projection.RankPace(input.matches, { kind = "lastN", n = Projection.DEFAULT_LAST_N })
	panel.notes[#panel.notes + 1] = basisLine(pace.basis, input.scope)
	if pace.perMatch == nil then
		panel.message = string.format(
			"Not enough data for a pace: %d of %d matches with rank points.",
			type(pace.basis) == "table" and pace.basis.matches or 0,
			Projection.MIN_MATCHES
		)
		return panel
	end
	rows[#rows + 1] = {
		label = "Per match / per hour",
		text = whole(pace.perMatch) .. " / " .. (pace.perHour and whole(pace.perHour) or "-"),
	}
	if pace.perMatch <= 0 then
		panel.message = "No rank points gained per match: no estimate."
		return panel
	end
	local rate = Projection.MatchesPerDay(input.matches, input.now, Projection.DEFAULT_DAYS)
	if goal.beyondCap and goal.toCap == nil then
		panel.message = string.format(
			"Rank %s is above this week's cap (rank %s), and the game reports no total for the cap.",
			whole(goal.targetLevel),
			whole(goal.capLevel)
		)
		return panel
	end
	if goal.beyondCap then
		-- The weekly cap growth is not known in advance: the estimate stops at the cap.
		estimateRows(rows, goal.toCap, pace, rate, input, "Cap reached on")
		panel.message = string.format(
			"Rank %s is above this week's cap (rank %s): the estimate is to the cap.",
			whole(goal.targetLevel),
			whole(goal.capLevel)
		)
		return panel
	end
	estimateRows(rows, goal.remaining, pace, rate, input, "Estimated date")
	return panel
end

-- One table line of a Rank.ByMap row.
local function tableRow(row)
	local values = {
		whole(row.matches),
		(isNumber(row.capped) and row.capped > 0) and whole(row.capped) or "",
		whole(row.points),
		whole(row.perMatch),
		whole(row.perHour),
	}
	local cells = {}
	for i, text in ipairs(values) do
		cells[i] = { text = text, color = i == 5 and "accent" or "text" }
	end
	return { label = plain(row.map), cells = cells }
end

-- What the tab shows. Pure. input = {
--   matches      the matches of the window's scope (ctx.matches): the table and the bars
--   charMatches  the current character's matches: the goal's pace and the progress line
--   reading      Tracker.ReadRank(), or nil
--   totalOf      function(level) -> the season total of a level (Tracker.ReadRankTotal),
--                handed to Rank.Goal, which reads the total of the level it resolves
--   goals        Schema.GoalSettings(db)
--   now, dateOf  the clock and date("*t", ts)
--   scope        "character" or "account"
-- }
-- Returns { rank = panel, goal = panel, target, empty, rows, more, charts = { perHour, progress } }:
--   panel   { heading, choice?, rows = { { label, text, color? } }, bar?, barText?, message?,
--           notes? }
--   target  Rank.Goal (nil without a reading)
--   empty   true when no match carries rank points: the table and chart say RankTab.NO_DATA
--   rows    the table (a header, then up to MAX_MAPS battlegrounds), more the maps left out
function RankTab.Data(input)
	input = type(input) == "table" and input or {}
	local goals = type(input.goals) == "table" and input.goals or {}
	local goal = Rank.Goal(input.reading, goals.rankTarget, input.totalOf)
	local data = {
		rank = rankPanel(input.reading),
		-- Rank points belong to one character: the goal's pace reads the current
		-- character's matches whatever the window's scope.
		goal = goalPanel({
			matches = input.charMatches,
			goals = goals,
			now = input.now,
			dateOf = input.dateOf,
			scope = "character",
		}, goal),
		target = goal,
	}

	local byMap = Rank.ByMap(input.matches)
	data.empty = #byMap == 0
	local header = { label = "Battleground", cells = {}, header = true }
	for i, column in ipairs(RankTab.COLUMNS) do
		header.cells[i] = { text = column, color = "muted" }
	end
	data.rows = { header }
	local shown = {}
	for _, row in ipairs(byMap) do
		if #shown < RankTab.MAX_MAPS then
			shown[#shown + 1] = row
			data.rows[#data.rows + 1] = tableRow(row)
		end
	end
	data.more = #byMap - #shown
	if data.more > 0 then
		data.rows[#data.rows + 1] = {
			label = string.format("...and %d more battleground%s", data.more, data.more == 1 and "" or "s"),
			cells = {},
			fold = true,
		}
	end
	data.charts = {
		perHour = ChartData.RankPerMap(shown),
		progress = ChartData.RankProgress(Rank.Progress(input.charMatches), input.dateOf),
	}
	return data
end

-- The lines of the goal list, for Menu.Open: "Next rank", then every rank above the
-- current one up to the season's last (Schema.MAX_RANK without a reading). Pure.
function RankTab.GoalItems(current, reading)
	local from, to = 1, Schema.MAX_RANK
	if type(reading) == "table" then
		if isNumber(reading.level) then
			from = math.floor(reading.level) + 1
		end
		if isNumber(reading.maxLevel) then
			to = math.min(to, math.floor(reading.maxLevel))
		end
	end
	local items = { { value = RankTab.NEXT, text = "Next rank", checked = current == nil } }
	for level = from, to do
		items[#items + 1] = { value = level, text = "Rank " .. level, checked = current == level }
	end
	return items
end

-- Writes the goal choice into settings.goals.rankTarget through Schema.GoalSettings, so it
-- persists like /bgl goal rank. Returns the value the settings hold afterwards (nil for
-- the next rank), or nil when db is not a table.
function RankTab.SetGoal(db, choice)
	local goals = Schema.GoalSettings(db)
	if goals == nil then
		return nil
	end
	goals.rankTarget = choice ~= RankTab.NEXT and choice or nil
	return Schema.GoalSettings(db).rankTarget
end

-- Drawing ------------------------------------------------------------------------------

local states = {}

local function newText(parent, color, justify)
	local text = Window.FontString(parent, "GameFontHighlightSmall")
	text:SetJustifyH(justify or "LEFT")
	Widgets.NoWrap(text)
	Window.PaintText(text, color or "text")
	text:Hide()
	return text
end

local function at(region, parent, x, y)
	region:ClearAllPoints()
	region:SetPoint("TOPLEFT", parent, "TOPLEFT", x, -y)
end

local function newPanel(frame, x, width, withChoice)
	local panel = { inner = width - 2 * RankTab.INSET, lines = {}, notes = {} }
	panel.frame = CreateFrame("Frame", nil, frame)
	panel.frame:SetPoint("TOPLEFT", frame, "TOPLEFT", x, 0)
	panel.frame:SetSize(width, RankTab.PANEL_HEIGHT)
	Widgets.Fill(panel.frame, "BACKGROUND", "panel")
	Widgets.Border(panel.frame, "border")
	panel.heading = Window.FontString(panel.frame, "GameFontNormal")
	panel.heading:SetPoint("TOPLEFT", panel.frame, "TOPLEFT", RankTab.INSET, -(RankTab.INSET + 3))
	if withChoice then
		panel.choice = Widgets.Dropdown(panel.frame, RankTab.CHOICE_WIDTH, RankTab.BUTTON_HEIGHT, { small = true })
		panel.choice:SetPoint("TOPRIGHT", panel.frame, "TOPRIGHT", -RankTab.INSET, -RankTab.INSET)
	end
	panel.track = panel.frame:CreateTexture(nil, "BORDER")
	Window.PaintTexture(panel.track, "track")
	panel.bar = panel.frame:CreateTexture(nil, "ARTWORK")
	Window.PaintTexture(panel.bar, "accent")
	panel.percent = newText(panel.frame, "text", "RIGHT")
	panel.percent:SetWidth(40)
	panel.message = Window.FontString(panel.frame, "GameFontHighlightSmall")
	panel.message:SetJustifyH("LEFT")
	panel.message:SetWidth(panel.inner)
	Window.PaintText(panel.message, "muted")
	panel.message:Hide()
	return panel
end

local function drawPanel(panel, data)
	local parent, x = panel.frame, RankTab.INSET
	panel.heading:SetText(data.heading)
	if panel.choice ~= nil then
		panel.choice.label:SetText(data.choice or "")
	end
	local y = RankTab.INSET + RankTab.BUTTON_HEIGHT + 4
	panel.track:Hide()
	panel.bar:Hide()
	panel.percent:Hide()
	if data.bar ~= nil then
		local length = panel.inner - 44
		at(panel.track, parent, x, y)
		panel.track:SetSize(length, RankTab.BAR_HEIGHT)
		panel.track:Show()
		local filled = math.floor(length * data.bar + 0.5)
		if filled > 0 then
			at(panel.bar, parent, x, y)
			panel.bar:SetSize(filled, RankTab.BAR_HEIGHT)
			panel.bar:Show()
		end
		at(panel.percent, parent, x + length + 4, y - 2)
		panel.percent:SetText(data.barText or "")
		panel.percent:Show()
		y = y + RankTab.BAR_HEIGHT + 4
	end
	for i, row in ipairs(data.rows) do
		local entry = panel.lines[i]
		if entry == nil then
			entry = { label = newText(parent, "muted"), value = newText(parent, "text", "RIGHT") }
			entry.label:SetWidth(panel.inner / 2)
			entry.value:SetWidth(panel.inner / 2)
			panel.lines[i] = entry
		end
		at(entry.label, parent, x, y)
		entry.label:SetText(row.label)
		entry.label:Show()
		at(entry.value, parent, x + panel.inner / 2, y)
		entry.value:SetText(row.text)
		Window.PaintText(entry.value, row.color or "text")
		entry.value:Show()
		y = y + RankTab.LINE_HEIGHT
	end
	for i = #data.rows + 1, #panel.lines do
		panel.lines[i].label:Hide()
		panel.lines[i].value:Hide()
	end
	-- The message, else the first note (the basis of the pace), under the rows.
	local text = data.message or (data.notes and data.notes[1]) or nil
	if text ~= nil then
		at(panel.message, parent, x, y + 2)
		panel.message:SetText(text)
		panel.message:Show()
	else
		panel.message:Hide()
	end
end

local function hideAll(state)
	state.panels.rank.frame:Hide()
	state.panels.goal.frame:Hide()
	state.sections.maps:Hide()
	state.sections.chart:Hide()
	state.table:Hide()
	state.picker:Hide()
	for _, handle in pairs(state.handles) do
		handle:Hide()
	end
	state.empty:Hide()
end

local function tracker()
	return ns.Tracker
end

local function reading()
	local t = tracker()
	return t and t.ReadRank and t.ReadRank() or nil
end

local function build(frame, ctx)
	local state = states[frame]
	if state ~= nil then
		hideAll(state)
		return
	end
	local width = (ctx and ctx.width) or Window.ContentSize()
	local half = math.floor((width - RankTab.GAP) / 2)
	state = { handles = {}, view = RankTab.DEFAULT_VIEW }
	state.panels = {
		rank = newPanel(frame, 0, half, false),
		goal = newPanel(frame, half + RankTab.GAP, width - half - RankTab.GAP, true),
	}
	state.panels.goal.choice:SetScript("OnClick", function(self)
		local goals = Schema.GoalSettings(ns.db)
		if goals == nil then
			return
		end
		Menu.Toggle(self, RankTab.GoalItems(goals.rankTarget, reading()), function(value)
			RankTab.SetGoal(ns.db, value)
			Window.Refresh()
		end, self.menuWidth)
	end)
	state.sections = {
		maps = Widgets.Section(frame, "By battleground"),
		chart = Widgets.Section(frame, "Chart"),
	}
	state.table = Widgets.Table(frame, {
		labelWidth = RankTab.LABEL_WIDTH,
		columnWidth = RankTab.COLUMN_WIDTH,
		columns = #RankTab.COLUMNS,
		lineHeight = RankTab.LINE_HEIGHT,
	})
	local items = {}
	for i, key in ipairs(RankTab.VIEWS) do
		items[i] = { key = key, label = RankTab.VIEW_LABELS[key], width = RankTab.VIEW_WIDTHS[key] }
	end
	state.picker = Widgets.Segmented(frame, items, {
		height = RankTab.BUTTON_HEIGHT,
		small = true,
		onSelect = function(key)
			state.view = key
			Window.Refresh()
		end,
	})
	state.picker:Hide()
	state.empty = Window.FontString(frame, "GameFontHighlightSmall")
	Window.PaintText(state.empty, "muted")
	state.empty:SetText(RankTab.NO_DATA)
	state.empty:Hide()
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
		build(frame, ctx)
	end
	local state = states[frame]
	hideAll(state)
	local db = ns.db
	if type(db) ~= "table" then
		return
	end
	local goals = Schema.GoalSettings(db)
	local now = reading()
	local t = tracker()
	local data = RankTab.Data({
		matches = ctx.matches,
		charMatches = Account.Scope(db, "character", ns.CurrentCharKey()),
		reading = now,
		totalOf = t and t.ReadRankTotal or nil,
		goals = goals,
		now = ctx.now,
		dateOf = dateOf,
		scope = ctx.scope,
	})

	for key, panel in pairs(state.panels) do
		panel.frame:Show()
		drawPanel(panel, data[key])
	end

	local width = ctx.width or Window.ContentSize()
	local y = RankTab.PANEL_HEIGHT + RankTab.GAP
	state.sections.maps:Place(0, y, width)
	y = y + Widgets.SECTION_HEIGHT
	if data.empty then
		state.empty:ClearAllPoints()
		state.empty:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -y)
		state.empty:Show()
		return
	end
	y = y + state.table:Draw(data.rows, 0, y) + RankTab.GAP

	state.sections.chart:Place(0, y, width)
	y = y + Widgets.SECTION_HEIGHT
	state.picker.frame:ClearAllPoints()
	state.picker.frame:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -y)
	state.picker:Select(state.view)
	state.picker:Show()
	y = y + RankTab.BUTTON_HEIGHT + RankTab.GAP

	local _, height = Window.ContentSize()
	height = (ctx.height or height) - y
	local opts = {
		x = 0,
		y = y,
		width = width,
		color = "accent",
		labelWidth = RankTab.LABEL_WIDTH,
		rowHeight = RankTab.CHART_ROW_HEIGHT,
		rowGap = RankTab.CHART_ROW_GAP,
	}
	local rows = data.charts[state.view]
	local handle = state.handles[state.view]
	if handle == nil then
		if state.view == "progress" then
			opts.labelWidth, opts.height = nil, math.max(60, height)
			handle = Charts.Line(frame, rows, opts)
		else
			handle = Charts.Bars(frame, rows, opts)
		end
		state.handles[state.view] = handle
	else
		if state.view == "progress" then
			opts.labelWidth, opts.height = nil, math.max(60, height)
		end
		handle:Update(rows, opts)
	end
end

-- Exposed so a spec can register the tab again on the same frame.
RankTab.Build, RankTab.Refresh = build, refresh

Window.RegisterTab("rank", build, refresh, { ownMatches = true, filters = false })
