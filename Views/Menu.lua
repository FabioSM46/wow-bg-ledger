-- Views/Menu.lua — the list of choices a dropdown opens: one line per choice, the current
-- one marked, a click picks it and closes the list.
--
-- Views layer. Our own list and not the game's dropdown menu: UIDropDownMenu is deprecated in
-- modern clients and unverified on interface 16001, while this needs only plain frames,
-- textures and font strings. One list is shared by every dropdown, and only one is open at a
-- time. Every frame is unnamed and nothing is created until the first list opens.
--
--   Menu.Open(anchor, items, onPick, width)
--       opens the list under anchor (a frame). items = { { value, text, color?, checked? } }:
--       text is shown as it is (the caller escapes it), color is an ns.Colors key, checked
--       marks the current choice. A click on a line closes the list, then calls
--       onPick(value). width is the list's width (Menu.MIN_WIDTH at least).
--   Menu.Toggle(anchor, items, onPick, width)
--       the same, but closes the list when it is already open for anchor: what a dropdown's
--       click does
--   Menu.Close() / Menu.IsOpen() / Menu.Owner()
--
-- A click anywhere outside the list closes it: an invisible frame covers the screen under
-- the list while it is open and takes that click. The window closes the list when it hides
-- or changes tab.
local _, ns = ...

local Menu = {}
ns.Menu = Menu

local Widgets = assert(ns.Widgets, "Views/Widgets.lua must be loaded before Views/Menu.lua")

Menu.ITEM_HEIGHT = 20
Menu.PADDING = 4
Menu.MIN_WIDTH = 120

local ui -- { catcher, popup, items = { button } }, nil until the first list opens
local owner

local function build()
	local catcher = CreateFrame("Frame", nil, UIParent)
	catcher:SetAllPoints(UIParent)
	catcher:SetFrameStrata("FULLSCREEN_DIALOG")
	catcher:EnableMouse(true)
	catcher:SetScript("OnMouseDown", function()
		Menu.Close()
	end)
	catcher:Hide()

	-- A child of the catcher: it is drawn above it and hidden with it.
	local popup = CreateFrame("Frame", nil, catcher)
	popup:SetClampedToScreen(true)
	popup:EnableMouse(true)
	Widgets.Fill(popup, "BACKGROUND", "header")
	Widgets.Border(popup, "border")

	ui = { catcher = catcher, popup = popup, items = {} }
end

local function item(index)
	local button = ui.items[index]
	if button ~= nil then
		return button
	end
	button = CreateFrame("Button", nil, ui.popup)
	button:SetPoint("TOPLEFT", ui.popup, "TOPLEFT", 1, -(Menu.PADDING + (index - 1) * Menu.ITEM_HEIGHT))
	Widgets.Fill(button, "HIGHLIGHT", "highlight")
	button.mark = button:CreateTexture(nil, "ARTWORK")
	button.mark:SetPoint("LEFT", button, "LEFT", 4, 0)
	button.mark:SetSize(3, Menu.ITEM_HEIGHT - 8)
	Widgets.PaintTexture(button.mark, "accent")
	button.label = Widgets.FontString(button)
	button.label:SetPoint("LEFT", button, "LEFT", 12, 0)
	button.label:SetJustifyH("LEFT")
	Widgets.NoWrap(button.label)
	button:SetScript("OnClick", function(self)
		local pick, value = self.onPick, self.value
		Menu.Close()
		if type(pick) == "function" then
			pick(value)
		end
	end)
	ui.items[index] = button
	return button
end

function Menu.Open(anchor, items, onPick, width)
	if ui == nil then
		build()
	end
	items = type(items) == "table" and items or {}
	width = math.max(Menu.MIN_WIDTH, type(width) == "number" and width or 0)
	for index, entry in ipairs(items) do
		local button = item(index)
		button:SetSize(width - 2, Menu.ITEM_HEIGHT)
		button.label:SetWidth(width - 20)
		button.label:SetText(entry.text)
		Widgets.PaintText(button.label, entry.color or "text")
		if entry.checked then
			button.mark:Show()
		else
			button.mark:Hide()
		end
		button.value, button.onPick = entry.value, onPick
		button:Show()
	end
	for index = #items + 1, #ui.items do
		ui.items[index]:Hide()
	end
	ui.popup:ClearAllPoints()
	ui.popup:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -2)
	ui.popup:SetSize(width, #items * Menu.ITEM_HEIGHT + 2 * Menu.PADDING)
	owner = anchor
	ui.catcher:Show()
end

function Menu.Close()
	owner = nil
	if ui ~= nil then
		ui.catcher:Hide()
	end
end

function Menu.IsOpen()
	return ui ~= nil and ui.catcher:IsShown() == true
end

-- The frame the open list belongs to, or nil while none is open.
function Menu.Owner()
	if Menu.IsOpen() then
		return owner
	end
	return nil
end

function Menu.Toggle(anchor, items, onPick, width)
	if Menu.IsOpen() and owner == anchor then
		Menu.Close()
		return
	end
	Menu.Open(anchor, items, onPick, width)
end
