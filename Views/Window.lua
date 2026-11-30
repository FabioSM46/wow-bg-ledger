-- Views/Window.lua — the /bgl show window: a movable frame with a title, a close button,
-- one button per tab, an optional filter bar under the tabs and one content frame per tab.
--
-- Views layer: it reads ns.db (the current character's matches and the window settings)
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
--       key is one of Window.TABS ("history", "summary", "charts", "trends"). build(frame, ctx) runs
--       once, the first time the tab is shown with data; refresh(frame, ctx) runs every
--       time the window refreshes while that tab is shown with data. frame is the tab's
--       content frame (Window.ContentSize() wide and high), shown only while the tab is
--       selected and there is something to show. Either function may be nil. A second
--       registration of the same key replaces the first. Returns false for an unknown key.
--       opts (optional): { ownMatches = true } for a tab that picks its own matches from
--       ctx.matches (the Trends tab, with its own period): the shell does not replace it
--       with "No match for these filters." and leaves that state to the tab.
--
--   Window.RegisterFilterBar(build, refresh)
--       The bar under the tab buttons, Window.FILTER_HEIGHT high and as wide as the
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
--   Window.GetMatches()          the current character's matches (a list, may be empty)
--   Window.GetFilteredMatches()  the same through the match filter (all of them without one)
--   Window.Refresh()             re-renders the shown tab; does nothing while the window is closed
--   Window.Show() / Hide() / Toggle() / IsShown() / Select(key) / Selected()
--   Window.ResetPosition()       back to the middle of the screen (also "/bgl show reset")
--   Window.ContentSize()         width, height of a tab's content frame
--   Window.FontString(parent, template)  a font string, guarded against a missing font template
--   Window.PaintTexture(texture, colorKey)  colours a texture from ns.Colors
--   Window.PaintText(fontString, colorKey)  colours a font string from ns.Colors
--
-- ctx, the table build and refresh receive (fresh on every refresh, read-only):
--   ctx.matches    the current character's matches      ctx.filtered  GetFilteredMatches()
--   ctx.open       the match being recorded, or nil     ctx.settings  BGLedgerDB.settings
--   ctx.now        time()                               ctx.width, ctx.height  ContentSize()
--
-- The window refreshes on open, on tab change and on ns.Notify("matchesChanged").
local _, ns = ...

local Window = {}
ns.Window = Window

local Schema = assert(ns.Schema, "Logic/Schema.lua must be loaded before Views/Window.lua")
assert(ns.Colors, "Views/Colors.lua must be loaded before Views/Window.lua")
assert(ns.Slash, "Game/Slash.lua must be loaded before Views/Window.lua")

Window.TABS = Schema.VALID_TABS
Window.LABELS = { history = "History", summary = "Summary", charts = "Charts", trends = "Trends" }

Window.WIDTH = 600
Window.HEIGHT = 420
Window.TITLE_HEIGHT = 24
Window.TAB_HEIGHT = 22
Window.TAB_WIDTH = 90
Window.FILTER_HEIGHT = 24
Window.PADDING = 8

Window.TITLE = "BG Ledger"
Window.EMPTY = "Play a battleground: it will be recorded automatically."
Window.NO_MATCH = "No match for these filters."

-- Free for the filter bar file (issue #22) to keep the current filter in.
Window.filter = {}

local WHITE = "Interface\\Buttons\\WHITE8X8"
local FALLBACK_FONT = "Fonts\\FRIZQT__.TTF"

local tabs = {} -- key -> { build, refresh, frame, built }
local filterBar -- { build, refresh, frame, built }
local matchFilter
local ui -- the frames, nil until the window first opens
local selected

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

function Window.ContentSize()
	local width = Window.WIDTH - 2 * Window.PADDING
	local height = Window.HEIGHT - Window.TITLE_HEIGHT - Window.TAB_HEIGHT - 3 * Window.PADDING
	if filterBar ~= nil then
		height = height - Window.FILTER_HEIGHT
	end
	return width, height
end

-- Drawing helpers, shared with the tab files -----------------------------------------

function Window.PaintTexture(texture, key)
	local r, g, b, a = ns.ColorRGBA(key)
	if type(texture.SetColorTexture) == "function" then
		texture:SetColorTexture(r, g, b, a)
	else
		-- Older clients' SetVertexColor ignores a fourth argument: the alpha goes through
		-- SetAlpha, so a translucent colour (the hover highlight) stays translucent.
		texture:SetTexture(WHITE)
		texture:SetVertexColor(r, g, b)
		texture:SetAlpha(a)
	end
end

function Window.PaintText(fontString, key)
	fontString:SetTextColor(ns.ColorRGBA(key))
end

-- A font string from a font template the client ships ("GameFontHighlight" when nil);
-- when the template is missing, the plain font string gets a font of its own, since one
-- without a font cannot show text.
function Window.FontString(parent, template)
	local ok, fontString = pcall(parent.CreateFontString, parent, nil, "OVERLAY", template or "GameFontHighlight")
	if ok and fontString ~= nil then
		return fontString
	end
	fontString = parent:CreateFontString(nil, "OVERLAY")
	pcall(fontString.SetFont, fontString, FALLBACK_FONT, 12, "")
	return fontString
end

local function fill(parent, layer, key)
	local texture = parent:CreateTexture(nil, layer)
	texture:SetAllPoints(parent)
	Window.PaintTexture(texture, key)
	return texture
end

-- Data ---------------------------------------------------------------------------------

-- Nil while the saved data is unusable, like settings(): the window then shows only the
-- reason, and a tab file asking for matches gets none.
local function currentChar()
	if ns.dbError ~= nil then
		return nil
	end
	local db = ns.db
	if type(db) ~= "table" or type(db.chars) ~= "table" then
		return nil
	end
	local key = ns.CurrentCharKey()
	local char = key and db.chars[key]
	if type(char) ~= "table" then
		return nil
	end
	return char
end

function Window.GetMatches()
	local char = currentChar()
	if char ~= nil and type(char.matches) == "table" then
		return char.matches
	end
	return {}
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
local function layout()
	if ui == nil then
		return
	end
	local top = Window.TITLE_HEIGHT + Window.TAB_HEIGHT + 2 * Window.PADDING
	if filterBar ~= nil then
		top = top + Window.FILTER_HEIGHT
	end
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

local function closeButton(frame)
	local ok, button = pcall(CreateFrame, "Button", nil, frame, "UIPanelCloseButton")
	if ok and button ~= nil then
		button:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 2, 2)
	else
		button = CreateFrame("Button", nil, frame)
		button:SetSize(Window.TITLE_HEIGHT, Window.TITLE_HEIGHT)
		button:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 0)
		local label = Window.FontString(button)
		label:SetPoint("CENTER", button, "CENTER", 0, 0)
		label:SetText("x")
		fill(button, "HIGHLIGHT", "highlight")
	end
	button:SetScript("OnClick", function()
		Window.Hide()
	end)
	return button
end

local function tabButton(frame, key, index)
	local button = CreateFrame("Button", nil, frame)
	button:SetSize(Window.TAB_WIDTH, Window.TAB_HEIGHT)
	button:SetPoint(
		"TOPLEFT",
		frame,
		"TOPLEFT",
		Window.PADDING + (index - 1) * (Window.TAB_WIDTH + 4),
		-(Window.TITLE_HEIGHT + Window.PADDING)
	)
	button.active = fill(button, "BACKGROUND", "tabActive")
	fill(button, "HIGHLIGHT", "highlight")
	button.label = Window.FontString(button)
	button.label:SetPoint("CENTER", button, "CENTER", 0, 0)
	button.label:SetText(Window.LABELS[key] or key)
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
	fill(frame, "BACKGROUND", "background")

	ui = { frame = frame, buttons = {} }

	ui.title = Window.FontString(frame, "GameFontNormal")
	ui.title:SetPoint("TOPLEFT", frame, "TOPLEFT", Window.PADDING, -Window.PADDING)
	ui.title:SetText(Window.TITLE)

	ui.status = Window.FontString(frame)
	ui.status:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -(Window.TITLE_HEIGHT + Window.PADDING), -Window.PADDING)
	Window.PaintText(ui.status, "muted")

	ui.close = closeButton(frame)

	for index, key in ipairs(Window.TABS) do
		ui.buttons[key] = tabButton(frame, key, index)
	end

	ui.filterArea = CreateFrame("Frame", nil, frame)
	ui.filterArea:SetPoint(
		"TOPLEFT",
		frame,
		"TOPLEFT",
		Window.PADDING,
		-(Window.TITLE_HEIGHT + Window.TAB_HEIGHT + 2 * Window.PADDING)
	)
	ui.filterArea:SetSize(Window.WIDTH - 2 * Window.PADDING, Window.FILTER_HEIGHT)
	ui.filterArea:Hide()

	ui.content = CreateFrame("Frame", nil, frame)
	layout()

	ui.message = Window.FontString(ui.content)
	ui.message:SetPoint("CENTER", ui.content, "CENTER", 0, 0)
	ui.message:SetWidth(Window.WIDTH - 4 * Window.PADDING)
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
	for key, button in pairs(ui.buttons) do
		if state == "error" then
			button:Hide()
		else
			button:Show()
		end
		if key == currentTab() then
			button.active:Show()
			Window.PaintText(button.label, "text")
		else
			button.active:Hide()
			Window.PaintText(button.label, "muted")
		end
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
	local matches = Window.GetMatches()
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
	}
end

-- Window.Refresh is re-entrant safe: a call made while a refresh runs (a filter bar that
-- calls SetMatchFilter from its refresh, a tab that calls Select) does not recurse. A call
-- made while the filter bar runs is absorbed, since the filtered matches are computed
-- after it; a call made later in the refresh runs once more when it ends.
local refreshing, pending = false, false

local function render()
	local ctx = context()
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
	Window.Refresh()
	return true
end

function Window.Selected()
	return currentTab()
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
