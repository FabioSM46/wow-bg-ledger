-- Views/Filters.lua — the filter bar under the tab buttons: map, result and period, shared
-- by every tab, so history, summary and charts always describe the same games.
--
-- Views layer: it keeps the current filter and wires the buttons; Logic/Query.lua does the
-- filtering (Query.Apply, Query.PeriodRange) and lists the maps (Query.Maps). The filter
-- lives in Window.filter, in memory only: it is not saved, so it is "All" after a /reload.
--
--   Window.filter = { map = <name or nil>, result = <"win"|"loss"|"draw"|"left" or nil>,
--                     period = <"all"|"today"|"week"|"30days"> }
--
-- Each filter is a cycle button (dropdowns are deprecated in modern clients and unverified
-- on 16001): left click shows the next choice, right click the previous one. "Reset" puts
-- every filter back to All. The pure helpers (Next, Options, Label, QueryFilter, Apply,
-- Validate) take plain data and are tested with busted; only Register touches frames.
local _, ns = ...

local Filters = {}
ns.Filters = Filters

local Query = assert(ns.Query, "Logic/Query.lua must be loaded before Views/Filters.lua")
local Window = assert(ns.Window, "Views/Window.lua must be loaded before Views/Filters.lua")

-- The "All" choice of every cycle: a value no map name or result key can equal.
Filters.ALL = false

-- The choices of each filter, in the order the buttons cycle them ("all" first).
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
Filters.HINT = "Left click: next. Right click: previous."

-- Pure helpers ---------------------------------------------------------------------------

-- The choice after current in options (step 1) or before it (step -1), wrapping at
-- both ends. A current value that is not among the options gives the first one, so a
-- choice that no longer exists falls back to All. options is a dense, non-empty array.
function Filters.Next(options, current, step)
	local count = #options
	if count == 0 then
		return nil
	end
	local index
	for i = 1, count do
		if options[i] == current then
			index = i
			break
		end
	end
	if index == nil then
		return options[1]
	end
	-- Only the direction counts: a negative step goes back one choice, anything else forward.
	step = (type(step) == "number" and step < 0) and -1 or 1
	return options[(index - 1 + step) % count + 1]
end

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

-- The value the cycle compares for a filter of state: Filters.ALL for "any".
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

-- Stores a choice made by the cycle into state (Filters.ALL and "all" are stored as nil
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

-- The button text of a filter ("Map: Warsong Gulch") and the colour key of its choice. A
-- pipe in a map name is escaped: a font string would read it as the start of an escape.
function Filters.Label(kind, value)
	local title = Filters.TITLES[kind] or tostring(kind)
	local text, color = "All", "text"
	if kind == "period" then
		text = PERIOD_LABELS[value] or PERIOD_LABELS.all
	elseif value ~= Filters.ALL and value ~= nil then
		if kind == "result" then
			text = RESULT_LABELS[value] or tostring(value)
			color = RESULT_COLORS[value] or "text"
		else
			text = string.gsub(tostring(value), "|", "||")
		end
	end
	return title .. ": " .. text, color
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

Filters.WIDTHS = { map = 230, result = 130, period = 150 }
Filters.RESET_WIDTH = 60
Filters.GAP = 4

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

local function makeButton(parent, width, x)
	local button = CreateFrame("Button", nil, parent)
	button:SetSize(width, Window.FILTER_HEIGHT - 2)
	button:SetPoint("LEFT", parent, "LEFT", x, 0)
	local background = button:CreateTexture(nil, "BACKGROUND")
	background:SetAllPoints(button)
	Window.PaintTexture(background, "tabActive")
	local highlight = button:CreateTexture(nil, "HIGHLIGHT")
	highlight:SetAllPoints(button)
	Window.PaintTexture(highlight, "highlight")
	button.label = Window.FontString(button)
	button.label:SetPoint("CENTER", button, "CENTER", 0, 0)
	button.label:SetWidth(width - 8)
	return button
end

-- The bar's frames, kept for the refresh (and the specs): { buttons = { kind -> button }, reset }.
Filters.ui = nil

local function build(frame)
	local ui = { buttons = {} }
	local x = 0
	for _, kind in ipairs(Filters.KINDS) do
		local button = makeButton(frame, Filters.WIDTHS[kind], x)
		x = x + Filters.WIDTHS[kind] + Filters.GAP
		button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
		button:SetScript("OnClick", function(_, mouseButton)
			local step = mouseButton == "RightButton" and -1 or 1
			local state = Window.filter
			local options = Filters.Options(kind, Window.GetMatches())
			Filters.Set(state, kind, Filters.Next(options, Filters.Current(state, kind), step))
			Window.Refresh()
		end)
		button:SetScript("OnEnter", showHint)
		button:SetScript("OnLeave", hideHint)
		ui.buttons[kind] = button
	end
	ui.reset = makeButton(frame, Filters.RESET_WIDTH, x)
	ui.reset.label:SetText(Filters.RESET)
	Window.PaintText(ui.reset.label, "muted")
	ui.reset:SetScript("OnClick", function()
		Filters.Reset(Window.filter)
		Window.Refresh()
	end)
	Filters.ui = ui
end

-- Runs before the tabs read the filtered matches: a filter that no longer applies is put
-- back to All here, so the tabs never show a choice the bar cannot display.
local function refresh(_, ctx)
	local state = Window.filter
	Filters.Validate(state, ctx and ctx.matches or Window.GetMatches())
	if Filters.ui == nil then
		return
	end
	for kind, button in pairs(Filters.ui.buttons) do
		local text, color = Filters.Label(kind, Filters.Current(state, kind))
		button.label:SetText(text)
		Window.PaintText(button.label, color)
	end
end

Filters.Reset(Window.filter)
Window.RegisterFilterBar(build, refresh)
Window.SetMatchFilter(function(matches)
	local now, dateTable = clock()
	return Filters.Apply(matches, Window.filter, now, dateTable)
end)
