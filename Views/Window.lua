-- Views/Window.lua — the /bgl show window: a movable frame with a title bar (the name, whose
-- matches are shown, the match being recorded, the scope switch and the close button), a row
-- of tabs, a filter bar under it and one content frame per tab.
--
-- Views layer: it reads ns.db (the matches of the scope shown and the window settings)
-- and shows what the tab files draw. It computes no number. It owns the states every tab
-- shares (unusable saved data, no match yet, no match for the filters, a match in
-- progress), so a tab file only draws its own data.
--
-- The window is not a secure frame and calls no protected API: it can be opened, moved
-- and refreshed in combat. Every frame is created unnamed (no global), the first time the
-- window opens, so loading this file creates nothing.
--
-- API for the tab and filter files (each adds only its own file, loaded after this one):
--
--   Window.RegisterTab(key, build, refresh, opts)
--       key is one of Window.TABS ("summary", "history", "charts", "trends", "goals", "rank").
--       build(frame, ctx) runs once, the first time the tab is shown with data;
--       refresh(frame, ctx) runs every time the window refreshes while that tab is shown
--       with data. frame is the tab's
--       content frame (Window.ContentSize() wide and high), shown only while the tab is
--       selected and there is something to show. Either function may be nil. A second
--       registration of the same key replaces the first. Returns false for an unknown key.
--       opts (optional):
--         ownMatches = true   for a tab that picks its own matches from ctx.matches (the
--                             Trends tab, with its own period; the Goals tab, whose paces
--                             ignore the filters): the shell does not replace it with
--                             "No match for these filters." and leaves that state to the tab
--         filters             which filters of the bar the tab follows: nil for all of them,
--                             false for none (the bar says so instead of showing controls
--                             that do nothing), or a list of kinds ({ "map", "result" }): the
--                             bar shows only those
--
--   Window.RegisterFilterBar(build, refresh)
--       The bar under the tab row, Window.FILTER_HEIGHT high and as wide as the
--       content; the content frames move down to make room for it. build(frame, ctx) runs
--       once; refresh(frame, ctx) runs on every refresh before the tabs (so it can fix a
--       filter that no longer applies before the tabs read GetFilteredMatches). The bar is
--       hidden while there is no match at all and with unusable saved data.
--
--   Window.SetMatchFilter(fn)
--       fn(matches) returns the matches the tabs show (Logic/Query.lua does the
--       filtering); nil removes the filter. Window.filter is free for the filter file to
--       keep its state in.
--
--   Window.GetMatches()          the matches of the scope shown (a new list, may be empty):
--                                the current character's, or the whole account's
--   Window.GetFilteredMatches()  the same through the match filter (all of them without one)
--   Window.Refresh()             re-renders the shown tab; does nothing while the window is closed
--   Window.Show() / Hide() / Toggle() / IsShown() / Select(key) / Selected()
--   Window.Scope() / SetScope(scope)
--                                the scope shown, one of Account.SCOPES ("character", the
--                                default, or "account"); every tab follows it
--   Window.TabFilters(key)       { [kind] = true } for the filters the tab follows
--   Window.ResetPosition()       back to the middle of the screen (also "/bgl show reset")
--   Window.ContentSize()         width, height of a tab's content frame
--   Window.Frames()              the root frame and the content frame, nil until the window
--                                first opens (for the export dialog, which lays itself over
--                                the content)
--   Window.OnRefresh(fn)         fn(ctx) runs at the end of every refresh, after the tabs
--                                (the export dialog follows the scope, filters and data this
--                                way); an error in fn is reported and does not stop the window
--   Window.FontString, Window.PaintTexture, Window.PaintText
--                                the helpers of Views/Widgets.lua, kept here for the chart
--                                toolkit and the tab files
--
-- ctx, the table build and refresh receive (fresh on every refresh, read-only):
--   ctx.matches    GetMatches()                         ctx.filtered  GetFilteredMatches()
--   ctx.open       the match being recorded, or nil     ctx.settings  BGLedgerDB.settings
--   ctx.now        time()                               ctx.width, ctx.height  ContentSize()
--   ctx.scope      Window.Scope()                       ctx.keyOf     { [match] = "Name-Realm" }
--   ctx.turnins    the mark turn-ins of the scope shown (Account.ScopeTurnIns, a new list)
--   ctx.turninKeyOf  { [turnin] = "Name-Realm" }: the character of every turn-in in ctx.turnins
--   ctx.tab        the selected tab                     ctx.tabFilters  Window.TabFilters(ctx.tab)
--
-- ctx.keyOf (Account.Scope) names the character of every match in ctx.matches; it holds
-- after the matches are filtered or sorted, since those keep the same tables.
--
-- The scope is kept in memory only (issue #73): it goes back to "character" on /reload, so
-- the stored shape does not change. Both scopes are always visible in the title bar, the
-- shown one selected, and the text next to the title names whose matches are shown.
--
-- The window refreshes on open, on tab change, on a scope change and on
-- ns.Notify("matchesChanged") or ns.Notify("turninsChanged").
local _, ns = ...

local Window = {}
ns.Window = Window

local Schema = assert(ns.Schema, "Logic/Schema.lua must be loaded before Views/Window.lua")
local Account = assert(ns.Account, "Logic/Account.lua must be loaded before Views/Window.lua")
local Widgets = assert(ns.Widgets, "Views/Widgets.lua must be loaded before Views/Window.lua")
local Menu = assert(ns.Menu, "Views/Menu.lua must be loaded before Views/Window.lua")
assert(ns.Slash, "Game/Slash.lua must be loaded before Views/Window.lua")

-- The tabs, left to right: the overview first, then the list of matches, then the
-- breakdowns. The keys are those the settings store (Schema.VALID_TABS).
Window.TABS = Schema.VALID_TABS
Window.LABELS = {
	summary = "Overview",
	history = "History",
	charts = "Maps",
	trends = "Trends",
	goals = "Goals",
	rank = "Rank",
}

Window.WIDTH = 720
Window.HEIGHT = 540
Window.TITLE_HEIGHT = 30
Window.TAB_HEIGHT = 24
Window.TAB_WIDTH = 92
Window.FILTER_HEIGHT = 22
Window.PADDING = 12
Window.GAP = 8
Window.SCOPE_WIDTHS = { character = 110, account = 76 }
Window.CLOSE_WIDTH = 30

Window.SCOPES = Account.SCOPES
Window.SCOPE_LABELS = { character = "This character", account = "Account" }

Window.TITLE = "BG Ledger"
Window.EMPTY = "Play a battleground: it will be recorded automatically."
Window.NO_MATCH = "No match for these filters."

-- Free for the filter bar file (issue #22) to keep the current filter in.
Window.filter = {}

local tabs = {} -- key -> { build, refresh, frame, built }
local filterBar -- { build, refresh, frame, built }
local matchFilter
local ui -- the frames, nil until the window first opens
local selected
local refreshListeners = {}
local scope = Account.SCOPES[1] -- in memory only: "character" again after a /reload

local function knownScope(value)
	for _, known in ipairs(Account.SCOPES) do
		if known == value then
			return true
		end
	end
	return false
end

local function knownTab(key)
	for _, tab in ipairs(Window.TABS) do
		if tab == key then
			return true
		end
	end
	return false
end

-- Reports an error raised by a tab or filter file without stopping the window.
local function report(err)
	if type(geterrorhandler) == "function" then
		pcall(geterrorhandler(), err)
	end
end

-- Pure helpers ------------------------------------------------------------------------

-- What the content area shows: "error" (unusable saved data, nothing else), "empty" (no
-- match recorded yet), "noMatch" (matches exist but the filter keeps none) or "tab".
function Window.State(dbError, matchCount, filteredCount)
	if dbError ~= nil then
		return "error"
	end
	if (matchCount or 0) == 0 then
		return "empty"
	end
	if (filteredCount or 0) == 0 then
		return "noMatch"
	end
	return "tab"
end

-- The title-bar status for the match being recorded, or nil when there is none. A pipe in
-- the map name is escaped: a font string would read it as the start of an escape.
function Window.StatusText(open)
	if type(open) ~= "table" then
		return nil
	end
	local map = open.map
	if type(map) ~= "string" or map == "" then
		return "Recording: a battleground"
	end
	return "Recording: " .. string.gsub(map, "|", "||")
end

-- The sentence the content area shows instead of a tab, or nil for "tab".
function Window.Message(state, dbError)
	if state == "error" then
		return "Cannot use the saved data: " .. tostring(dbError) .. ". Nothing is recorded until it is fixed."
	elseif state == "empty" then
		return Window.EMPTY
	elseif state == "noMatch" then
		return Window.NO_MATCH
	end
	return nil
end

-- Whose matches are shown, next to the title: the character's name for the character
-- scope ("this character" when the game does not report it), or "account: N characters"
-- with the count of characters in the store (Account.Characters). A pipe in a name is
-- escaped: a font string would read it as the start of an escape.
function Window.ScopeText(value, charKey, characterCount)
	if value ~= "account" then
		if type(charKey) ~= "string" or charKey == "" then
			return "this character"
		end
		return (string.gsub(charKey, "|", "||"))
	end
	local count = type(characterCount) == "number" and characterCount == characterCount and characterCount or 0
	return string.format("account: %d character%s", count, count == 1 and "" or "s")
end

-- Where the rows under the title bar start, from the top of the window.
local function tabTop()
	return Window.TITLE_HEIGHT + Window.GAP
end

local function filterTop()
	return tabTop() + Window.TAB_HEIGHT + Window.GAP
end

-- Drawing helpers, shared with the tab files (Views/Widgets.lua holds them) -----------

Window.PaintTexture = Widgets.PaintTexture
Window.PaintText = Widgets.PaintText
Window.FontString = Widgets.FontString

-- Data ---------------------------------------------------------------------------------

-- The store, or nil while the saved data is unusable, like settings(): the window then
-- shows only the reason, and a tab file asking for matches gets none.
local function usableDb()
	if ns.dbError ~= nil then
		return nil
	end
	local db = ns.db
	if type(db) ~= "table" or type(db.chars) ~= "table" then
		return nil
	end
	return db
end

local function currentChar()
	local db = usableDb()
	if db == nil then
		return nil
	end
	local key = ns.CurrentCharKey()
	local char = key and db.chars[key]
	if type(char) ~= "table" then
		return nil
	end
	return char
end

-- The single place that picks the matches every tab reads: Account.Scope for the scope
-- shown. Returns matches, keyOf.
local function scoped()
	local db = usableDb()
	if db == nil then
		return {}, {}
	end
	local matches, _, keyOf = Account.Scope(db, scope, ns.CurrentCharKey())
	return matches, keyOf
end

-- The turn-ins of the scope shown, as scoped() picks the matches. Returns turnins, keyOf:
-- the account's keys come from Account.AllTurnIns; every turn-in of the character scope
-- belongs to the current character.
local function scopedTurnIns()
	local db = usableDb()
	if db == nil then
		return {}, {}
	end
	if scope == "account" then
		local turnins, _, keyOf = Account.AllTurnIns(db)
		return turnins, keyOf
	end
	local key = ns.CurrentCharKey()
	local turnins, keyOf = Account.ScopeTurnIns(db, scope, key), {}
	for _, turnin in ipairs(turnins) do
		keyOf[turnin] = key
	end
	return turnins, keyOf
end

function Window.GetMatches()
	local matches = scoped()
	return matches
end

-- The number of characters in the store, for the account title.
local function characterCount()
	local db = usableDb()
	if db == nil then
		return 0
	end
	return #Account.Characters(db)
end

local function filtered(matches)
	if matchFilter == nil then
		return matches
	end
	local result = matchFilter(matches)
	if type(result) ~= "table" then
		return matches
	end
	return result
end

function Window.GetFilteredMatches()
	return filtered(Window.GetMatches())
end

-- The window settings in the store (validated by Schema.WindowSettings), or nil while
-- the saved data is unusable.
local function settings()
	if ns.dbError ~= nil or type(ns.db) ~= "table" then
		return nil
	end
	return Schema.WindowSettings(ns.db)
end

-- Registration -------------------------------------------------------------------------

-- The content frames start under the tab row, and under the filter bar when there is one.
local function contentTop()
	if filterBar ~= nil then
		return filterTop() + Window.FILTER_HEIGHT + Window.GAP
	end
	return filterTop()
end

function Window.ContentSize()
	return Window.WIDTH - 2 * Window.PADDING, Window.HEIGHT - contentTop() - Window.PADDING
end

local ALL_FILTERS = { "map", "result", "period" }

-- The filters of the bar a tab follows, as { [kind] = true }: every one for a tab that
-- registered no opts.filters (or is not registered), none for false, otherwise those listed.
function Window.TabFilters(key)
	local tab = tabs[key]
	local kinds = tab and tab.filters
	local set = {}
	if kinds == false then
		return set
	end
	for _, kind in ipairs(type(kinds) == "table" and kinds or ALL_FILTERS) do
		set[kind] = true
	end
	return set
end

local function layout()
	if ui == nil then
		return
	end
	local top = contentTop()
	ui.content:ClearAllPoints()
	ui.content:SetPoint("TOPLEFT", ui.frame, "TOPLEFT", Window.PADDING, -top)
	ui.content:SetPoint("BOTTOMRIGHT", ui.frame, "BOTTOMRIGHT", -Window.PADDING, Window.PADDING)
end

local function tabFrame(key)
	local tab = tabs[key]
	if tab.frame == nil and ui ~= nil then
		tab.frame = CreateFrame("Frame", nil, ui.content)
		tab.frame:SetAllPoints(ui.content)
		tab.frame:Hide()
	end
	return tab.frame
end

function Window.RegisterTab(key, build, refresh, opts)
	if not knownTab(key) then
		return false
	end
	local tab = tabs[key] or {}
	tab.build, tab.refresh, tab.built = build, refresh, false
	tab.ownMatches = type(opts) == "table" and opts.ownMatches == true
	tab.filters = nil
	if type(opts) == "table" and (opts.filters == false or type(opts.filters) == "table") then
		tab.filters = opts.filters
	end
	if tab.frame ~= nil then
		tab.frame:Hide()
	end
	tabs[key] = tab
	Window.Refresh()
	return true
end

function Window.RegisterFilterBar(build, refresh)
	local frame = filterBar and filterBar.frame
	filterBar = { build = build, refresh = refresh, frame = frame, built = false }
	layout()
	Window.Refresh()
end

function Window.SetMatchFilter(fn)
	matchFilter = fn
	Window.Refresh()
end

function Window.OnRefresh(fn)
	if type(fn) == "function" then
		refreshListeners[#refreshListeners + 1] = fn
	end
end

function Window.Frames()
	if ui == nil then
		return nil, nil
	end
	return ui.frame, ui.content
end

-- Building the frame ----------------------------------------------------------------------

local function savePosition()
	local window = settings()
	if window == nil or ui == nil then
		return
	end
	local point, _, relativePoint, x, y = ui.frame:GetPoint(1)
	if point == nil then
		return
	end
	window.point = point
	window.relativePoint = relativePoint or point
	window.x = math.floor((x or 0) + 0.5)
	window.y = math.floor((y or 0) + 0.5)
	-- Reset in place when the game reported something the window cannot anchor at.
	Schema.WindowSettings(ns.db)
end

local function restorePosition()
	local window = settings()
	ui.frame:ClearAllPoints()
	if window == nil or window.point == nil then
		ui.frame:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
	else
		ui.frame:SetPoint(window.point, UIParent, window.relativePoint, window.x, window.y)
	end
end

-- The scope switch: both scopes side by side in the title bar, the shown one selected.
local function scopeSwitch(frame)
	local items = {}
	for i, key in ipairs(Account.SCOPES) do
		items[i] = { key = key, label = Window.SCOPE_LABELS[key] or key, width = Window.SCOPE_WIDTHS[key] }
	end
	local control = Widgets.Segmented(frame, items, {
		height = Window.TITLE_HEIGHT - 10,
		small = true,
		onSelect = function(key)
			Window.SetScope(key)
		end,
	})
	control.frame:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -(Window.CLOSE_WIDTH + Window.GAP), -5)
	return control
end

local function closeButton(frame)
	local ok, button = pcall(CreateFrame, "Button", nil, frame, "UIPanelCloseButton")
	if ok and button ~= nil then
		button:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 1, 1)
	else
		button = CreateFrame("Button", nil, frame)
		button:SetSize(Window.CLOSE_WIDTH, Window.TITLE_HEIGHT)
		button:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 0)
		local label = Window.FontString(button)
		label:SetPoint("CENTER", button, "CENTER", 0, 0)
		label:SetText("x")
		Widgets.Fill(button, "HIGHLIGHT", "highlight")
	end
	button:SetScript("OnClick", function()
		Window.Hide()
	end)
	return button
end

local function tabButton(frame, key, index)
	local button = Widgets.Button(frame, Window.TAB_WIDTH, Window.TAB_HEIGHT, Window.LABELS[key] or key, {
		flat = true,
		idleColor = "muted",
	})
	button:SetPoint("TOPLEFT", frame, "TOPLEFT", Window.PADDING + (index - 1) * Window.TAB_WIDTH, -tabTop())
	button:SetScript("OnClick", function()
		Window.Select(key)
	end)
	return button
end

local function build()
	local frame = CreateFrame("Frame", nil, UIParent)
	frame:Hide()
	frame:SetSize(Window.WIDTH, Window.HEIGHT)
	frame:SetFrameStrata("DIALOG")
	frame:SetClampedToScreen(true)
	frame:SetMovable(true)
	frame:EnableMouse(true)
	frame:RegisterForDrag("LeftButton")
	frame:SetScript("OnDragStart", function(self)
		self:StartMoving()
	end)
	frame:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		savePosition()
	end)
	-- A list of choices left open would outlive the window it belongs to.
	frame:SetScript("OnHide", function()
		Menu.Close()
	end)
	Widgets.Fill(frame, "BACKGROUND", "background")
	Widgets.Border(frame, "border")

	ui = { frame = frame, buttons = {} }

	-- The title bar: a band of its own, so the window reads as title, tabs, content.
	local bar = frame:CreateTexture(nil, "BORDER")
	bar:SetPoint("TOPLEFT", frame, "TOPLEFT", 1, -1)
	bar:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -1, -1)
	bar:SetHeight(Window.TITLE_HEIGHT - 1)
	Window.PaintTexture(bar, "header")

	ui.title = Window.FontString(frame, "GameFontNormal")
	ui.title:SetPoint("LEFT", frame, "TOPLEFT", Window.PADDING, -Window.TITLE_HEIGHT / 2)
	ui.title:SetText(Window.TITLE)

	ui.subtitle = Window.FontString(frame, "GameFontHighlightSmall")
	ui.subtitle:SetPoint("LEFT", ui.title, "RIGHT", Window.GAP, 0)
	Window.PaintText(ui.subtitle, "muted")

	ui.scope = scopeSwitch(frame)

	ui.status = Window.FontString(frame, "GameFontHighlightSmall")
	ui.status:SetPoint(
		"RIGHT",
		frame,
		"TOPRIGHT",
		-(Window.CLOSE_WIDTH + ui.scope.width + 2 * Window.GAP),
		-Window.TITLE_HEIGHT / 2
	)
	Window.PaintText(ui.status, "accent")

	ui.close = closeButton(frame)

	for index, key in ipairs(Window.TABS) do
		ui.buttons[key] = tabButton(frame, key, index)
	end
	-- A line under the tab row, which the selected tab's underline sits on.
	ui.tabRule = frame:CreateTexture(nil, "ARTWORK")
	ui.tabRule:SetPoint("TOPLEFT", frame, "TOPLEFT", Window.PADDING, -(tabTop() + Window.TAB_HEIGHT))
	ui.tabRule:SetSize(Window.WIDTH - 2 * Window.PADDING, 1)
	Window.PaintTexture(ui.tabRule, "border")

	ui.filterArea = CreateFrame("Frame", nil, frame)
	ui.filterArea:SetPoint("TOPLEFT", frame, "TOPLEFT", Window.PADDING, -filterTop())
	ui.filterArea:SetSize(Window.WIDTH - 2 * Window.PADDING, Window.FILTER_HEIGHT)
	ui.filterArea:Hide()

	ui.content = CreateFrame("Frame", nil, frame)
	layout()

	ui.message = Window.FontString(ui.content, "GameFontHighlightLarge")
	ui.message:SetPoint("CENTER", ui.content, "CENTER", 0, 0)
	ui.message:SetWidth(Window.WIDTH - 6 * Window.PADDING)
	Window.PaintText(ui.message, "muted")
end

-- Showing ------------------------------------------------------------------------------

local function currentTab()
	if selected == nil then
		local window = settings()
		selected = window and window.tab or Window.TABS[1]
	end
	return selected
end

local function updateButtons(state)
	if state == "error" then
		ui.scope:Hide()
		ui.tabRule:Hide()
	else
		ui.scope:Show()
		ui.tabRule:Show()
	end
	ui.scope:Select(scope)
	for key, button in pairs(ui.buttons) do
		if state == "error" then
			button:Hide()
		else
			button:Show()
		end
		button:SetActive(key == currentTab())
	end
end

-- Runs a tab or filter-bar part: build once, then refresh. False when either raised.
local function run(part, frame, ctx)
	if not part.built then
		part.built = true
		if part.build ~= nil then
			local ok, err = pcall(part.build, frame, ctx)
			if not ok then
				report(err)
				return false
			end
		end
	end
	if part.refresh ~= nil then
		local ok, err = pcall(part.refresh, frame, ctx)
		if not ok then
			report(err)
			return false
		end
	end
	return true
end

local function context()
	local char = currentChar()
	local width, height = Window.ContentSize()
	local matches, keyOf = scoped()
	local turnins, turninKeyOf = scopedTurnIns()
	local now
	if type(time) == "function" then
		now = time()
	end
	return {
		matches = matches,
		open = char and type(char.open) == "table" and char.open or nil,
		settings = type(ns.db) == "table" and ns.db.settings or nil,
		now = now,
		width = width,
		height = height,
		scope = scope,
		keyOf = keyOf,
		turnins = turnins,
		turninKeyOf = turninKeyOf,
		tab = currentTab(),
		tabFilters = Window.TabFilters(currentTab()),
	}
end

-- Window.Refresh is re-entrant safe: a call made while a refresh runs (a filter bar that
-- calls SetMatchFilter from its refresh, a tab that calls Select) does not recurse. A call
-- made while the filter bar runs is absorbed, since the filtered matches are computed
-- after it; a call made later in the refresh runs once more when it ends.
local refreshing, pending = false, false

local function render()
	local ctx = context()
	ui.subtitle:SetText(ns.dbError == nil and Window.ScopeText(scope, ns.CurrentCharKey(), characterCount()) or "")
	ui.status:SetText(Window.StatusText(ctx.open) or "")

	local state = Window.State(ns.dbError, #ctx.matches, 1)
	if state == "tab" and filterBar ~= nil then
		filterBar.frame = filterBar.frame or ui.filterArea
		ui.filterArea:Show()
		run(filterBar, ui.filterArea, ctx)
	else
		ui.filterArea:Hide()
	end
	pending = false
	if state == "tab" then
		local ok, result = pcall(filtered, ctx.matches)
		if not ok then
			report(result)
			result = ctx.matches
		end
		ctx.filtered = result
		state = Window.State(ns.dbError, #ctx.matches, #result)
		-- A tab that picks its own matches decides itself what an empty selection shows.
		local tab = tabs[currentTab()]
		if state == "noMatch" and tab ~= nil and tab.ownMatches then
			state = "tab"
		end
	else
		ctx.filtered = {}
	end

	updateButtons(state)
	local message = Window.Message(state, ns.dbError)
	ui.message:SetText(message or "")
	if message ~= nil then
		ui.message:Show()
	else
		ui.message:Hide()
	end

	local key = currentTab()
	for tabKey, tab in pairs(tabs) do
		if tab.frame ~= nil and (state ~= "tab" or tabKey ~= key) then
			tab.frame:Hide()
		end
	end
	if state == "tab" and tabs[key] ~= nil then
		local frame = tabFrame(key)
		frame:Show()
		run(tabs[key], frame, ctx)
	end

	for _, fn in ipairs(refreshListeners) do
		local ok, err = pcall(fn, ctx)
		if not ok then
			report(err)
		end
	end
end

function Window.Refresh()
	if refreshing then
		pending = true
		return
	end
	if ui == nil or not ui.frame:IsShown() then
		return
	end
	refreshing = true
	pending = false
	local ok, err = pcall(render)
	-- One more pass at most for a call made while the tabs ran: a part that refreshes the
	-- window from its own refresh cannot loop.
	if ok and pending then
		pending = false
		ok, err = pcall(render)
	end
	refreshing, pending = false, false
	if not ok then
		report(err)
	end
end

function Window.Show()
	if ui == nil then
		build()
	end
	restorePosition()
	selected = nil
	ui.frame:Show()
	Window.Refresh()
end

function Window.Hide()
	if ui ~= nil then
		ui.frame:Hide()
	end
end

function Window.IsShown()
	return ui ~= nil and ui.frame:IsShown() == true
end

function Window.Toggle()
	if Window.IsShown() then
		Window.Hide()
	else
		Window.Show()
	end
end

-- Selects a tab and remembers it in settings.window.tab. Returns false for an unknown key.
function Window.Select(key)
	if not knownTab(key) then
		return false
	end
	selected = key
	local window = settings()
	if window ~= nil then
		window.tab = key
	end
	Menu.Close()
	Window.Refresh()
	return true
end

function Window.Selected()
	return currentTab()
end

function Window.Scope()
	return scope
end

-- Shows a scope (one of Account.SCOPES) in every tab, as the title-bar switch does. In memory only: not saved, so a
-- /reload goes back to "character". Returns false for an unknown scope.
function Window.SetScope(value)
	if not knownScope(value) then
		return false
	end
	scope = value
	Window.Refresh()
	return true
end

-- Puts the window back in the middle of the screen and saves that position: the way back
-- for a window saved on a larger screen or at another UI scale that opens off-screen.
function Window.ResetPosition()
	local window = settings()
	if window ~= nil then
		window.point, window.relativePoint, window.x, window.y = "CENTER", "CENTER", 0, 0
	end
	if ui ~= nil then
		restorePosition()
	end
end

ns.Listen("matchesChanged", function()
	Window.Refresh()
end)

ns.Listen("turninsChanged", function()
	Window.Refresh()
end)

-- Exempt from the unusable-saved-data check: the window shows the reason itself.
-- "/bgl show reset" also puts the window back in the middle of the screen and opens it.
ns.Slash.Register("show", function(args)
	if string.lower(args or "") == "reset" then
		Window.ResetPosition()
		Window.Show()
		return
	end
	Window.Toggle()
end, true)
