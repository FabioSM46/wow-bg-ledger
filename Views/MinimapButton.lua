-- Views/MinimapButton.lua — a small round button on the minimap edge that opens and closes
-- the window (D12: our own button, no LibDBIcon).
--
-- Views layer: it reads settings.minimap and the match being recorded, and calls
-- ns.Window.Toggle. The placement math (angle to offset, cursor to angle) is
-- Logic/MinimapPosition.lua; this file only reads the minimap's size, shape and centre
-- and the cursor from the game and hands them over.
--
--   left click   opens or closes the window
--   drag         moves the button around the minimap edge; the angle is saved on release
--   hover        "BG Ledger", "Recording: <map>" while a match is open, and the hints
--   /bgl minimap hides or shows the button (settings.minimap.hidden)
--
-- The button is the frame BGLedgerMinimapButton (D13: the one global frame name, so that
-- minimap button collectors such as EllesmereUIMinimap, which gather only named Buttons on
-- Minimap, find it). It is created when this file loads, before any collector scans at
-- login; the saved angle and hidden flag are applied on this addon's ADDON_LOADED. It is
-- placed again on PLAYER_ENTERING_WORLD and when the minimap changes size, but only while
-- its parent is Minimap: once a collector reparents it, the collector places it and the
-- button neither moves itself nor lets a drag move it or save an angle. Click, tooltip
-- and /bgl minimap work either way. It is not a secure frame and calls no protected API.
-- The only OnUpdate script runs while the button is being dragged and is removed when the
-- drag stops.
local addonName, ns = ...

local MinimapButton = {}
ns.MinimapButton = MinimapButton

local Schema = assert(ns.Schema, "Logic/Schema.lua must be loaded before Views/MinimapButton.lua")
local MinimapPosition =
	assert(ns.MinimapPosition, "Logic/MinimapPosition.lua must be loaded before Views/MinimapButton.lua")
local Window = assert(ns.Window, "Views/Window.lua must be loaded before Views/MinimapButton.lua")

MinimapButton.SIZE = 31
-- How far outside the minimap's edge the button's centre sits.
MinimapButton.EDGE_OFFSET = 5

MinimapButton.TITLE = "BG Ledger"
MinimapButton.HINT_CLICK = "Click: open or close the window"
MinimapButton.HINT_DRAG = "Drag: move this button"
MinimapButton.HINT_HIDE = "/bgl minimap: hide this button"

-- The icon, tried in order: a PvP texture of the game's own, a crossed-swords icon, then a
-- plain round background tinted with the neutral colour. A missing file never raises.
-- Most clients' SetTexture reports nothing for a missing file, so the order above moves on
-- only on a client that reports false or raises. What always holds is the disc: the same
-- round background, tinted neutral, sits under the icon on its own layer, so a missing
-- icon file shows a plain neutral disc inside the ring, never an empty hole.
MinimapButton.ICONS = {
	"Interface\\PvPRankBadges\\PvPRank06",
	"Interface\\Icons\\Ability_DualWield",
}
MinimapButton.ROUND_FALLBACK = "Interface\\Minimap\\UI-Minimap-Background"

local BORDER = "Interface\\Minimap\\MiniMap-TrackingBorder"
local HIGHLIGHT = "Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight"

-- D13: the frame's global name. Collectors skip names that end in digits.
MinimapButton.FRAME_NAME = "BGLedgerMinimapButton"

local button -- nil until the file loads with a Minimap, or for good without one

-- Pure helpers ------------------------------------------------------------------------

-- The tooltip lines for the match being recorded (or nil): a list of { text, colorKey }.
function MinimapButton.TooltipLines(open)
	local lines = { { MinimapButton.TITLE, "text" } }
	local status = Window.StatusText(open)
	if status ~= nil then
		lines[#lines + 1] = { status, "text" }
	end
	lines[#lines + 1] = { MinimapButton.HINT_CLICK, "muted" }
	lines[#lines + 1] = { MinimapButton.HINT_DRAG, "muted" }
	lines[#lines + 1] = { MinimapButton.HINT_HIDE, "muted" }
	return lines
end

-- Sets a texture's file; true unless the client reports false or raises. A client that
-- reports nothing (the usual case) is taken at its word: the disc under the icon covers a
-- file that turns out to be missing.
local function trySetTexture(texture, path)
	local ok, loaded = pcall(texture.SetTexture, texture, path)
	return ok and loaded ~= false
end

-- Gives the icon texture the first file of MinimapButton.ICONS the client has, or the
-- round fallback tinted with the neutral colour, or at last a plain neutral fill. Returns
-- the path used, or "colour" for the plain fill.
function MinimapButton.ApplyIcon(texture)
	for _, path in ipairs(MinimapButton.ICONS) do
		if trySetTexture(texture, path) then
			-- Icons carry a thin frame of their own: crop it inside the round border.
			pcall(texture.SetTexCoord, texture, 0.05, 0.95, 0.05, 0.95)
			return path
		end
	end
	if trySetTexture(texture, MinimapButton.ROUND_FALLBACK) then
		local r, g, b = ns.ColorRGBA("neutral")
		pcall(texture.SetVertexColor, texture, r, g, b)
		return MinimapButton.ROUND_FALLBACK
	end
	Window.PaintTexture(texture, "neutral")
	return "colour"
end

-- Paints the disc under the icon: the round minimap background tinted neutral, or a plain
-- neutral fill when even that file is refused. Returns the path used, or "colour".
function MinimapButton.ApplyDisc(texture)
	if trySetTexture(texture, MinimapButton.ROUND_FALLBACK) then
		local r, g, b = ns.ColorRGBA("neutral")
		pcall(texture.SetVertexColor, texture, r, g, b)
		return MinimapButton.ROUND_FALLBACK
	end
	Window.PaintTexture(texture, "neutral")
	return "colour"
end

-- Game reads ---------------------------------------------------------------------------

-- The minimap frame, or nil on a client (or UI) without one.
local function minimapFrame()
	if type(Minimap) == "table" then
		return Minimap
	end
	return nil
end

-- The shape a minimap-reshaping UI addon reports, or nil (round).
local function minimapShape()
	if type(GetMinimapShape) ~= "function" then
		return nil
	end
	local ok, shape = pcall(GetMinimapShape)
	if ok and type(shape) == "string" then
		return shape
	end
	return nil
end

-- The saved settings, or defaults that are not saved while the data is unusable.
local unsaved
local function settings()
	if ns.dbError == nil and type(ns.db) == "table" then
		return Schema.MinimapSettings(ns.db)
	end
	if unsaved == nil then
		unsaved = { angle = Schema.MINIMAP_DEFAULT_ANGLE, hidden = false }
	end
	return unsaved
end

local function currentOpen()
	local db = ns.db
	if ns.dbError ~= nil or type(db) ~= "table" or type(db.chars) ~= "table" then
		return nil
	end
	local key = ns.CurrentCharKey()
	local char = key and db.chars[key]
	if type(char) ~= "table" then
		return nil
	end
	return char.open
end

-- Placement ----------------------------------------------------------------------------

-- True while the button sits on the minimap itself, false once a minimap button collector
-- has reparented it: then the collector owns its position.
function MinimapButton.OnMinimap()
	local map = minimapFrame()
	return button ~= nil and map ~= nil and button:GetParent() == map
end

local function place(angle)
	local map = minimapFrame()
	if not MinimapButton.OnMinimap() then
		return
	end
	local width = type(map.GetWidth) == "function" and map:GetWidth() or nil
	if type(width) ~= "number" then
		width = 140
	end
	local x, y = MinimapPosition.Offset(angle, width / 2 + MinimapButton.EDGE_OFFSET, minimapShape())
	button:ClearAllPoints()
	button:SetPoint("CENTER", map, "CENTER", x, y)
end

-- The angle from the minimap's centre to the cursor, in the minimap's coordinates, or nil.
local function cursorAngle()
	local map = minimapFrame()
	if map == nil or type(GetCursorPosition) ~= "function" or type(map.GetCenter) ~= "function" then
		return nil
	end
	local centerX, centerY = map:GetCenter()
	local cursorX, cursorY = GetCursorPosition()
	local scale = type(map.GetEffectiveScale) == "function" and map:GetEffectiveScale() or 1
	if type(scale) ~= "number" or scale <= 0 or type(cursorX) ~= "number" or type(cursorY) ~= "number" then
		return nil
	end
	return MinimapPosition.AngleFromCursor(cursorX / scale, cursorY / scale, centerX, centerY)
end

-- Shows or hides the button as settings.minimap.hidden says, and puts it at its angle
-- while it sits on the minimap (a collector places it otherwise).
function MinimapButton.Update()
	if button == nil then
		return
	end
	local current = settings()
	if current.hidden then
		button:Hide()
		return
	end
	place(current.angle)
	button:Show()
end

-- Re-places the button after the minimap may have changed (a loading screen, a resize).
-- It never shows or hides the button: only ADDON_LOADED (the saved flag) and /bgl minimap
-- do, so a button another addon hid stays hidden, whatever its parent. It moves the button
-- only while its parent is Minimap: a collector that reparented it owns its position. A
-- collector that keeps Minimap as the parent and only re-anchors the button cannot be told
-- apart from the button's own placement, so the button would be moved back after a
-- loading screen; the collectors this targets (EllesmereUIMinimap, MinimapButtonBag-style
-- addons) reparent.
local function replace()
	if MinimapButton.OnMinimap() then
		place(settings().angle)
	end
end

-- Frame --------------------------------------------------------------------------------

local function tooltip()
	if type(GameTooltip) == "table" and type(GameTooltip.SetOwner) == "function" then
		return GameTooltip
	end
	return nil
end

local function showTooltip(self)
	local tip = tooltip()
	if tip == nil then
		return
	end
	tip:SetOwner(self, "ANCHOR_LEFT")
	if type(tip.ClearLines) == "function" then
		tip:ClearLines()
	end
	for _, line in ipairs(MinimapButton.TooltipLines(currentOpen())) do
		-- Only r, g, b: AddLine's fourth argument is the wrap flag, not an alpha.
		local r, g, b = ns.ColorRGBA(line[2])
		tip:AddLine(line[1], r, g, b)
	end
	tip:Show()
end

local function hideTooltip()
	local tip = tooltip()
	if tip ~= nil and type(tip.Hide) == "function" then
		tip:Hide()
	end
end

local function onDragUpdate()
	local angle = cursorAngle()
	if angle ~= nil then
		place(angle)
	end
end

local function onDragStart(self)
	hideTooltip()
	if not MinimapButton.OnMinimap() then
		return
	end
	self:SetScript("OnUpdate", onDragUpdate)
end

local function onDragStop(self)
	self:SetScript("OnUpdate", nil)
	if not MinimapButton.OnMinimap() then
		return
	end
	local angle = cursorAngle()
	if angle ~= nil then
		settings().angle = angle
	end
	MinimapButton.Update()
end

local function build()
	local map = minimapFrame()
	if map == nil or type(CreateFrame) ~= "function" then
		return
	end
	button = CreateFrame("Button", MinimapButton.FRAME_NAME, map)
	button:SetSize(MinimapButton.SIZE, MinimapButton.SIZE)
	button:SetFrameStrata("MEDIUM")
	button:SetFrameLevel(8)
	button:RegisterForClicks("LeftButtonUp")
	button:RegisterForDrag("LeftButton")
	pcall(button.SetHighlightTexture, button, HIGHLIGHT)

	local background = button:CreateTexture(nil, "BACKGROUND")
	background:SetSize(20, 20)
	background:SetPoint("CENTER", button, "CENTER", 0, 0)
	MinimapButton.ApplyDisc(background)
	button.disc = background

	local icon = button:CreateTexture(nil, "ARTWORK")
	icon:SetSize(17, 17)
	icon:SetPoint("CENTER", button, "CENTER", 0, 1)
	MinimapButton.ApplyIcon(icon)
	button.icon = icon

	-- The usual round minimap-button ring; it is drawn from its top left corner.
	local border = button:CreateTexture(nil, "OVERLAY")
	border:SetSize(53, 53)
	border:SetPoint("TOPLEFT", button, "TOPLEFT", 0, 0)
	pcall(border.SetTexture, border, BORDER)

	button:SetScript("OnClick", function(_, mouseButton)
		if mouseButton == nil or mouseButton == "LeftButton" then
			Window.Toggle()
		end
	end)
	button:SetScript("OnEnter", showTooltip)
	button:SetScript("OnLeave", hideTooltip)
	button:SetScript("OnDragStart", onDragStart)
	button:SetScript("OnDragStop", onDragStop)

	-- A UI addon can resize the minimap after login: follow its new edge.
	if type(map.HookScript) == "function" then
		pcall(map.HookScript, map, "OnSizeChanged", replace)
	end

	MinimapButton.Update()
end

-- The button, or nil without a Minimap: for the specs and /bgl debug.
function MinimapButton.Frame()
	return button
end

-- Created now, while the addons load, so a collector that scans Minimap's children at
-- login finds it; the saved settings are not loaded yet, so it starts at the defaults.
build()

-- The saved angle and hidden flag, as soon as this addon's saved data is loaded (Core.lua's
-- handler, registered first, has set ns.db). A client whose Minimap appears later gets the
-- button here or at PLAYER_LOGIN.
ns.On("ADDON_LOADED", function(_, loaded)
	if loaded ~= addonName then
		return
	end
	if button == nil then
		build()
	end
	MinimapButton.Update()
end)

ns.On("PLAYER_LOGIN", function()
	if button == nil then
		build()
	end
end)

-- Placed once more after every loading screen: an addon that reshapes the minimap (a new
-- GetMinimapShape answer or size) may have done so after PLAYER_LOGIN, and addon load order
-- is not guaranteed. It only re-reads the shape and size: it saves nothing, never changes
-- whether the button is shown, and does not move a button a collector reparented.
ns.On("PLAYER_ENTERING_WORLD", replace)

ns.Slash.Register("minimap", function()
	local current = settings()
	current.hidden = not current.hidden
	MinimapButton.Update()
	if current.hidden then
		ns.Print("minimap button hidden. Type /bgl minimap to show it again.")
	else
		ns.Print("minimap button shown.")
	end
end)
