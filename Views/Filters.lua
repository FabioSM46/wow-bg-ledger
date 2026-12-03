-- Views/Filters.lua — the filter bar under the tab row: map, result and period, shared
-- by the tabs, so the overview, the history and the maps always describe the same games.
--
-- Views layer: it keeps the current filter and wires the controls; Logic/Query.lua does the
-- filtering (Query.Apply, Query.PeriodRange) and lists the maps (Query.Maps). The filter
-- lives in Window.filter, in memory only: it is not saved, so it is "All" after a /reload.
--
--   Window.filter = { map = <name or nil>, result = <"win"|"loss"|"draw"|"left" or nil>,
--                     period = <"all"|"today"|"week"|"30days"> }
--
-- Each filter is a dropdown: a click opens the list of its choices (Views/Menu.lua), the
-- current one marked, and a click on a choice picks it. A filter that is not on "All" is
-- painted as active, "Reset" appears only while one is, and the right end of the bar says
-- how many matches are shown out of how many. A tab that follows only some filters gets only
-- those (Window.TabFilters): the others are hidden instead of sitting there doing nothing,
-- and a tab that follows none gets one sentence saying so. The pure helpers (Options, Items,
-- Label, Active, CountText, QueryFilter, Apply, Validate) take plain data and are tested
-- with busted; only the frame code at the bottom touches frames.
local _, ns = ...

local Filters = {}
ns.Filters = Filters

local Query = assert(ns.Query, "Logic/Query.lua must be loaded before Views/Filters.lua")
local Window = assert(ns.Window, "Views/Window.lua must be loaded before Views/Filters.lua")
local Widgets = assert(ns.Widgets, "Views/Widgets.lua must be loaded before Views/Filters.lua")
local Menu = assert(ns.Menu, "Views/Menu.lua must be loaded before Views/Filters.lua")

-- The "All" choice of every filter: a value no map name or result key can equal.
Filters.ALL = false

-- The choices of each filter, in the order the lists show them ("all" first).
Filters.KINDS = { "map", "result", "period" }
Filters.RESULTS = { "win", "loss", "draw", "left" }
Filters.PERIODS = { "all", "today", "week", "30days" }

Filters.TITLES = { map = "Map", result = "Result", period = "Period" }
local RESULT_LABELS = { win = "Win", loss = "Loss", draw = "Draw", left = "Left" }
local PERIOD_LABELS = { all = "All time", today = "Today", week = "This week", ["30days"] = "Last 30 days" }
-- The result choices are painted with the colour of their state (AGENTS.md: colour
-- signals state); every other label uses the plain text colour.
local RESULT_COLORS = { win = "win", loss = "loss", draw = "neutral", left = "neutral" }

Filters.RESET = "Reset"
-- Shown in place of the controls on a tab that follows no filter.
Filters.NOTE = "Filters do not apply to this tab: it reads every match of the scope shown."

-- Pure helpers ---------------------------------------------------------------------------

-- The choices of a filter, "All" first (Filters.ALL, or "all" for the period). The map
-- choices come from the recorded matches. Returns a new dense array.
function Filters.Options(kind, matches)
	local options = { Filters.ALL }
	local source
	if kind == "map" then
		source = Query.Maps(matches)
	elseif kind == "result" then
		source = Filters.RESULTS
	elseif kind == "period" then
		options, source = {}, Filters.PERIODS
	else
		return options
	end
	for _, value in ipairs(source) do
		options[#options + 1] = value
	end
	return options
end

-- The choice of a filter in state: Filters.ALL for "any".
function Filters.Current(state, kind)
	local value = type(state) == "table" and state[kind] or nil
	if kind == "period" then
		return PERIOD_LABELS[value] and value or "all"
	end
	if value == nil then
		return Filters.ALL
	end
	return value
end

-- Stores a choice into state (Filters.ALL and "all" are stored as nil
-- for map and result, as "all" for the period).
function Filters.Set(state, kind, value)
	if kind == "period" then
		state.period = PERIOD_LABELS[value] and value or "all"
	elseif value == Filters.ALL then
		state[kind] = nil
	else
		state[kind] = value
	end
end

-- Every filter back to All.
function Filters.Reset(state)
	state.map, state.result, state.period = nil, nil, "all"
end

-- The text of a choice ("All", "Warsong Gulch", "Win", "This week") and its colour key. A
-- pipe in a map name is escaped: a font string would read it as the start of an escape.
local function choiceText(kind, value)
	if kind == "period" then
		return PERIOD_LABELS[value] or PERIOD_LABELS.all, "text"
	end
	if value == Filters.ALL or value == nil then
		return "All", "text"
	end
	if kind == "result" then
		return RESULT_LABELS[value] or tostring(value), RESULT_COLORS[value] or "text"
	end
	return (string.gsub(tostring(value), "|", "||")), "text"
end

-- The button text of a filter ("Map: Warsong Gulch") and the colour key of its choice.
function Filters.Label(kind, value)
	local text, color = choiceText(kind, value)
	return (Filters.TITLES[kind] or tostring(kind)) .. ": " .. text, color
end

-- The lines of a filter's list, for Menu.Open: { { value, text, color, checked } }, All
-- first, the current choice of state checked.
function Filters.Items(kind, matches, state)
	local current = Filters.Current(state, kind)
	local items = {}
	for i, value in ipairs(Filters.Options(kind, matches)) do
		local text, color = choiceText(kind, value)
		items[i] = { value = value, text = text, color = color, checked = value == current }
	end
	return items
end

-- True when a filter of state keeps only some matches (it is not on All); without kind,
-- when any filter does.
function Filters.Active(state, kind)
	if kind == nil then
		for _, each in ipairs(Filters.KINDS) do
			if Filters.Active(state, each) then
				return true
			end
		end
		return false
	end
	local current = Filters.Current(state, kind)
	if kind == "period" then
		return current ~= "all"
	end
	return current ~= Filters.ALL
end

-- "12 of 40 matches", or "40 matches" when every one is shown.
function Filters.CountText(shown, total)
	shown = type(shown) == "number" and shown or 0
	total = type(total) == "number" and total or 0
	if shown >= total then
		return string.format("%d match%s", total, total == 1 and "" or "es")
	end
	return string.format("%d of %d matches", shown, total)
end

-- The Query.Apply filter of state: { map, result, from, to }. now and dateTable are the
-- caller's clock (time() and date("*t", now)); without them a period has no bound.
function Filters.QueryFilter(state, now, dateTable)
	if type(state) ~= "table" then
		state = {}
	end
	local from, to = Query.PeriodRange(Filters.Current(state, "period"), now, dateTable)
	local map = Filters.Current(state, "map")
	local result = Filters.Current(state, "result")
	return {
		map = map ~= Filters.ALL and map or nil,
		result = result ~= Filters.ALL and result or nil,
		from = from,
		to = to,
	}
end

-- The matches state keeps, through Query.Apply.
function Filters.Apply(matches, state, now, dateTable)
	return Query.Apply(matches, Filters.QueryFilter(state, now, dateTable))
end

-- Puts back to All a map filter whose map is no longer among the recorded matches (and a
-- result or period that is not a known choice). Returns true when it changed state.
function Filters.Validate(state, matches)
	local changed = false
	for _, kind in ipairs({ "map", "result" }) do
		local current = Filters.Current(state, kind)
		local known = false
		for _, option in ipairs(Filters.Options(kind, matches)) do
			if option == current then
				known = true
				break
			end
		end
		if not known then
			state[kind] = nil
			changed = true
		end
	end
	local period = Filters.Current(state, "period")
	if state.period ~= period then
		state.period = period
		changed = true
	end
	return changed
end

-- Frames -------------------------------------------------------------------------------

Filters.WIDTHS = { map = 210, result = 120, period = 160 }
Filters.RESET_WIDTH = 56
Filters.GAP = 6

local function clock()
	if type(time) ~= "function" then
		return nil, nil
	end
	local now = time()
	if type(date) ~= "function" then
		return now, nil
	end
	return now, date("*t", now)
end

-- The bar's frames, kept for the refresh (and the specs):
-- { buttons = { kind -> dropdown }, reset, count, note }.
Filters.ui = nil

local function build(frame)
	local ui = { buttons = {} }
	for _, kind in ipairs(Filters.KINDS) do
		local button = Widgets.Dropdown(frame, Filters.WIDTHS[kind], Window.FILTER_HEIGHT)
		button:SetScript("OnClick", function(self)
			local state = Window.filter
			Menu.Toggle(self, Filters.Items(kind, Window.GetMatches(), state), function(value)
				Filters.Set(state, kind, value)
				Window.Refresh()
			end, self.menuWidth)
		end)
		ui.buttons[kind] = button
	end
	ui.reset = Widgets.Button(frame, Filters.RESET_WIDTH, Window.FILTER_HEIGHT, Filters.RESET)
	ui.reset:SetScript("OnClick", function()
		Menu.Close()
		Filters.Reset(Window.filter)
		Window.Refresh()
	end)
	ui.count = Widgets.FontString(frame, "GameFontHighlightSmall")
	ui.count:SetPoint("RIGHT", frame, "RIGHT", 0, 0)
	ui.count:SetJustifyH("RIGHT")
	Widgets.PaintText(ui.count, "muted")
	ui.note = Widgets.FontString(frame, "GameFontHighlightSmall")
	ui.note:SetPoint("LEFT", frame, "LEFT", 0, 0)
	ui.note:SetJustifyH("LEFT")
	Widgets.PaintText(ui.note, "muted")
	ui.note:SetText(Filters.NOTE)
	ui.note:Hide()
	Filters.ui = ui
end

-- Runs before the tabs read the filtered matches: a filter that no longer applies is put
-- back to All here, so the tabs never show a choice the bar cannot display. Then the bar
-- shows the filters the selected tab follows (ctx.tabFilters; all of them without it).
local function refresh(frame, ctx)
	local state = Window.filter
	Filters.Validate(state, ctx and ctx.matches or Window.GetMatches())
	local ui = Filters.ui
	if ui == nil then
		return
	end
	local follows = ctx and ctx.tabFilters
	local x, any, partial, active = 0, false, false, false
	for _, kind in ipairs(Filters.KINDS) do
		local button = ui.buttons[kind]
		if follows == nil or follows[kind] then
			any = true
			active = active or Filters.Active(state, kind)
			local text, color = Filters.Label(kind, Filters.Current(state, kind))
			button.label:SetText(text)
			button:SetActive(Filters.Active(state, kind))
			Widgets.PaintText(button.label, color)
			button:ClearAllPoints()
			button:SetPoint("LEFT", frame, "LEFT", x, 0)
			button:Show()
			x = x + Filters.WIDTHS[kind] + Filters.GAP
		else
			partial = true
			if Menu.Owner() == button then
				Menu.Close()
			end
			button:Hide()
		end
	end
	-- Reset is offered for the filters on screen: a filter this tab does not follow is not
	-- something to undo from here.
	if active then
		ui.reset:ClearAllPoints()
		ui.reset:SetPoint("LEFT", frame, "LEFT", x, 0)
		ui.reset:Show()
	else
		ui.reset:Hide()
	end
	if any then
		ui.note:Hide()
	else
		ui.note:Show()
	end
	-- The count describes what every filter keeps: it is shown only where all of them apply.
	ui.countShown = any and not partial
	if not ui.countShown then
		ui.count:Hide()
	end
end

Filters.Reset(Window.filter)
Window.RegisterFilterBar(build, refresh)
Window.SetMatchFilter(function(matches)
	local now, dateTable = clock()
	return Filters.Apply(matches, Window.filter, now, dateTable)
end)
-- After the matches are filtered: how many of them the tabs show.
Window.OnRefresh(function(ctx)
	local ui = Filters.ui
	if ui == nil or not ui.countShown then
		return
	end
	ui.count:SetText(Filters.CountText(#(ctx.filtered or {}), #(ctx.matches or {})))
	ui.count:Show()
end)
