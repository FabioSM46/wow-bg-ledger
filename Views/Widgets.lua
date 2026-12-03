-- Views/Widgets.lua — the building blocks every view shares, so a button, a choice, a
-- section title or a table looks and behaves the same in every tab.
--
-- Views layer, loaded right after the colours. It draws only what it is given and computes
-- no number. Plain frames and textures (AGENTS.md: no UI library): every frame is unnamed
-- and nothing is created when the file loads. Colours come from ns.Colors by key.
--
--   Widgets.PaintTexture(texture, colorKey)   colours a texture
--   Widgets.PaintText(fontString, colorKey)   colours a font string
--   Widgets.FontString(parent, template)      a font string, guarded against a missing template
--   Widgets.NoWrap(fontString)                keeps a font string on one line
--   Widgets.Fill(parent, layer, colorKey)     a texture covering parent
--   Widgets.Border(frame, colorKey)           a one-pixel edge around frame
--   Widgets.Caret(parent, direction)          a small triangle ("down" or "up") made of plain
--                                             textures, since no arrow glyph or texture is
--                                             known to exist on every client;
--                                             caret:SetDirection(direction)
--   Widgets.Button(parent, width, height, text, opts)
--       a bordered button with a hover highlight; button.label is its text and
--       button:SetActive(on) paints it as the selected one. opts: small (the small font),
--       flat (no background and no border: a tab), justify ("LEFT" for a left-aligned label)
--   Widgets.Dropdown(parent, width, height, opts)
--       a button with a left-aligned label and a caret on the right: it opens a list of
--       choices (Views/Menu.lua); dropdown.menuWidth is the width the list takes
--   Widgets.Segmented(parent, items, opts)
--       a row of joined buttons with exactly one selected, every choice visible at once.
--       items = { { key, label, width? } }; opts: width (of a button without its own),
--       height, small, onSelect(key). Returns a control: control.frame, control.buttons[key],
--       control.width, control.selected, control:Select(key) (paints, does not call onSelect)
--   Widgets.Section(parent, text)
--       a section title over a thin line, with an optional note on the right:
--       section:Place(x, y, width) (y grows downwards), :SetText, :SetNote, :Hide;
--       Widgets.SECTION_HEIGHT is the room it takes
--   Widgets.Table(parent, opts)
--       a label column and opts.columns right-aligned columns (opts.labelWidth,
--       opts.columnWidth or one width per column in opts.columnWidths, opts.lineHeight,
--       opts.template). table:Draw(rows, x, y) draws
--       rows = { { label, cells = { { text, color } }, header?, fold?, wide? } } and returns
--       the height they take; table:Hide(); table.width
--   Widgets.ShowTip(owner, title, lines, anchor) / Widgets.HideTip(owner)
--       the game tooltip with a title and lines, each a { label, value } pair or a sentence;
--       they do nothing on a client without GameTooltip
local _, ns = ...

local Widgets = {}
ns.Widgets = Widgets

assert(ns.Colors, "Views/Colors.lua must be loaded before Views/Widgets.lua")

Widgets.SECTION_HEIGHT = 20
Widgets.CARET_WIDTH = 7
Widgets.CARET_HEIGHT = 4

local WHITE = "Interface\\Buttons\\WHITE8X8"
local FALLBACK_FONT = "Fonts\\FRIZQT__.TTF"

-- Painting ------------------------------------------------------------------------------

function Widgets.PaintTexture(texture, key)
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

function Widgets.PaintText(fontString, key)
	fontString:SetTextColor(ns.ColorRGBA(key))
end

-- A font string from a font template the client ships ("GameFontHighlight" when nil);
-- when the template is missing, the plain font string gets a font of its own, since one
-- without a font cannot show text.
function Widgets.FontString(parent, template)
	local ok, fontString = pcall(parent.CreateFontString, parent, nil, "OVERLAY", template or "GameFontHighlight")
	if ok and fontString ~= nil then
		return fontString
	end
	fontString = parent:CreateFontString(nil, "OVERLAY")
	pcall(fontString.SetFont, fontString, FALLBACK_FONT, 12, "")
	return fontString
end

function Widgets.NoWrap(fontString)
	if type(fontString.SetWordWrap) == "function" then
		fontString:SetWordWrap(false)
	end
end

function Widgets.Fill(parent, layer, key)
	local texture = parent:CreateTexture(nil, layer)
	texture:SetAllPoints(parent)
	Widgets.PaintTexture(texture, key)
	return texture
end

-- A one-pixel edge inside frame's four sides. Returns the four textures.
function Widgets.Border(frame, key)
	local edges = {}
	local sides = {
		{ "TOPLEFT", "TOPRIGHT", "SetHeight" },
		{ "BOTTOMLEFT", "BOTTOMRIGHT", "SetHeight" },
		{ "TOPLEFT", "BOTTOMLEFT", "SetWidth" },
		{ "TOPRIGHT", "BOTTOMRIGHT", "SetWidth" },
	}
	for i, side in ipairs(sides) do
		local edge = frame:CreateTexture(nil, "ARTWORK")
		edge:SetPoint(side[1], frame, side[1], 0, 0)
		edge:SetPoint(side[2], frame, side[2], 0, 0)
		edge[side[3]](edge, 1)
		Widgets.PaintTexture(edge, key or "border")
		edges[i] = edge
	end
	return edges
end

-- Tooltip -------------------------------------------------------------------------------

local function tooltip()
	if type(GameTooltip) == "table" and type(GameTooltip.SetOwner) == "function" then
		return GameTooltip
	end
	return nil
end

function Widgets.ShowTip(owner, title, lines, anchor)
	local tip = tooltip()
	if tip == nil then
		return
	end
	tip:SetOwner(owner, anchor or "ANCHOR_RIGHT")
	tip:ClearLines()
	-- Only r, g, b: AddLine's fourth argument is the wrap flag, not an alpha.
	local lr, lg, lb = ns.ColorRGBA("muted")
	local vr, vg, vb = ns.ColorRGBA("text")
	if title ~= nil then
		tip:AddLine(title, vr, vg, vb, true)
	end
	for _, line in ipairs(lines or {}) do
		if type(line) ~= "table" then
			tip:AddLine(tostring(line), lr, lg, lb, true)
		elseif type(tip.AddDoubleLine) == "function" then
			tip:AddDoubleLine(line[1], line[2], lr, lg, lb, vr, vg, vb)
		else
			tip:AddLine(line[1] .. ": " .. line[2], vr, vg, vb)
		end
	end
	tip:Show()
end

function Widgets.HideTip(owner)
	local tip = tooltip()
	if tip == nil then
		return
	end
	if owner == nil or type(tip.IsOwned) ~= "function" or tip:IsOwned(owner) then
		tip:Hide()
	end
end

-- Caret ---------------------------------------------------------------------------------

local function setDirection(caret, direction)
	caret.direction = direction == "up" and "up" or "down"
	for i, row in ipairs(caret.rows) do
		local width = caret.direction == "up" and (2 * i - 1) or (Widgets.CARET_WIDTH + 2 - 2 * i)
		row:ClearAllPoints()
		row:SetPoint("TOP", caret, "TOP", 0, -(i - 1))
		row:SetSize(width, 1)
	end
end

function Widgets.Caret(parent, direction, key)
	local caret = CreateFrame("Frame", nil, parent)
	caret:SetSize(Widgets.CARET_WIDTH, Widgets.CARET_HEIGHT)
	caret.rows = {}
	for i = 1, Widgets.CARET_HEIGHT do
		caret.rows[i] = caret:CreateTexture(nil, "OVERLAY")
		Widgets.PaintTexture(caret.rows[i], key or "muted")
	end
	caret.SetDirection = setDirection
	setDirection(caret, direction)
	return caret
end

-- Buttons -------------------------------------------------------------------------------

local function setActive(button, on)
	button.isActive = on and true or false
	if button.isActive then
		button.active:Show()
		Widgets.PaintText(button.label, "text")
	else
		button.active:Hide()
		Widgets.PaintText(button.label, button.idleColor)
	end
end

function Widgets.Button(parent, width, height, text, opts)
	opts = opts or {}
	local button = CreateFrame("Button", nil, parent)
	button:SetSize(width, height)
	if not opts.flat then
		Widgets.Fill(button, "BACKGROUND", "button")
		Widgets.Border(button, "border")
	end
	button.active = button:CreateTexture(nil, "BORDER")
	if opts.flat then
		-- A tab: the selected one is underlined, not filled.
		button.active:SetPoint("BOTTOMLEFT", button, "BOTTOMLEFT", 0, 0)
		button.active:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", 0, 0)
		button.active:SetHeight(2)
		Widgets.PaintTexture(button.active, "accent")
	else
		button.active:SetAllPoints(button)
		Widgets.PaintTexture(button.active, "tabActive")
	end
	button.active:Hide()
	Widgets.Fill(button, "HIGHLIGHT", "highlight")
	button.label = Widgets.FontString(button, opts.small and "GameFontHighlightSmall" or nil)
	if opts.justify == "LEFT" then
		button.label:SetPoint("LEFT", button, "LEFT", 6, 0)
		button.label:SetJustifyH("LEFT")
	else
		button.label:SetPoint("CENTER", button, "CENTER", 0, 0)
	end
	button.label:SetText(text or "")
	button.idleColor = opts.idleColor or "text"
	Widgets.PaintText(button.label, button.idleColor)
	button.SetActive = setActive
	return button
end

function Widgets.Dropdown(parent, width, height, opts)
	opts = opts or {}
	local button = Widgets.Button(parent, width, height, "", { small = opts.small, justify = "LEFT" })
	button.label:SetWidth(width - Widgets.CARET_WIDTH - 18)
	Widgets.NoWrap(button.label)
	button.caret = Widgets.Caret(button, "down")
	button.caret:SetPoint("RIGHT", button, "RIGHT", -6, 0)
	button.menuWidth = width
	return button
end

local function selectSegment(control, key)
	control.selected = key
	for name, button in pairs(control.buttons) do
		button:SetActive(name == key)
	end
end

local function hideSegments(control)
	control.frame:Hide()
end

local function showSegments(control)
	control.frame:Show()
end

function Widgets.Segmented(parent, items, opts)
	opts = opts or {}
	local height = opts.height or 20
	local control = { buttons = {}, order = {}, Select = selectSegment, Hide = hideSegments, Show = showSegments }
	control.frame = CreateFrame("Frame", nil, parent)
	local x = 0
	for i, item in ipairs(items) do
		local width = item.width or opts.width or 70
		local button =
			Widgets.Button(control.frame, width, height, item.label, { small = opts.small, idleColor = "muted" })
		-- Neighbours share their edge, so the group reads as one control.
		button:SetPoint("TOPLEFT", control.frame, "TOPLEFT", x, 0)
		button:SetScript("OnClick", function()
			selectSegment(control, item.key)
			if type(opts.onSelect) == "function" then
				opts.onSelect(item.key)
			end
		end)
		control.buttons[item.key] = button
		control.order[i] = item.key
		x = x + width - 1
	end
	control.width = x + 1
	control.height = height
	control.frame:SetSize(control.width, height)
	return control
end

-- Section title -------------------------------------------------------------------------

local Section = {}
Section.__index = Section

function Section:Place(x, y, width)
	self.label:ClearAllPoints()
	self.label:SetPoint("TOPLEFT", self.parent, "TOPLEFT", x, -y)
	self.label:Show()
	self.rule:ClearAllPoints()
	self.rule:SetPoint("TOPLEFT", self.parent, "TOPLEFT", x, -(y + Widgets.SECTION_HEIGHT - 5))
	self.rule:SetSize(width, 1)
	self.rule:Show()
	self.note:ClearAllPoints()
	self.note:SetPoint("TOPRIGHT", self.parent, "TOPLEFT", x + width, -y)
	self.note:Show()
end

function Section:SetText(text)
	self.label:SetText(text)
end

function Section:SetNote(text)
	self.note:SetText(text or "")
end

function Section:Hide()
	self.label:Hide()
	self.rule:Hide()
	self.note:Hide()
end

function Widgets.Section(parent, text)
	local section = setmetatable({ parent = parent }, Section)
	section.label = Widgets.FontString(parent, "GameFontNormalSmall")
	section.label:SetJustifyH("LEFT")
	Widgets.PaintText(section.label, "accent")
	section.label:SetText(text or "")
	section.rule = parent:CreateTexture(nil, "ARTWORK")
	Widgets.PaintTexture(section.rule, "border")
	section.note = Widgets.FontString(parent, "GameFontHighlightSmall")
	section.note:SetJustifyH("RIGHT")
	Widgets.PaintText(section.note, "muted")
	section:Hide()
	return section
end

-- Table ---------------------------------------------------------------------------------

local Table = {}
Table.__index = Table

local function tableLine(self, index)
	local line = self.lines[index]
	if line ~= nil then
		return line
	end
	line = { cells = {} }
	line.label = Widgets.FontString(self.parent, self.template)
	line.label:SetJustifyH("LEFT")
	Widgets.NoWrap(line.label)
	for i = 1, self.columns do
		local cell = Widgets.FontString(self.parent, self.template)
		cell:SetWidth(self.widths[i])
		cell:SetJustifyH("RIGHT")
		Widgets.NoWrap(cell)
		line.cells[i] = cell
	end
	self.lines[index] = line
	return line
end

local function hideLine(line)
	line.label:Hide()
	for _, cell in ipairs(line.cells) do
		cell:Hide()
	end
end

function Table:Draw(rows, x, y)
	local parent = self.parent
	local underlined = false
	for index, data in ipairs(rows) do
		local line = tableLine(self, index)
		local top = y + (index - 1) * self.lineHeight
		line.label:ClearAllPoints()
		line.label:SetPoint("TOPLEFT", parent, "TOPLEFT", x, -top)
		line.label:SetWidth((data.fold or data.wide) and self.width or self.labelWidth)
		line.label:SetText(data.label or "")
		Widgets.PaintText(line.label, (data.header or data.fold) and "muted" or "text")
		line.label:Show()
		for i, cell in ipairs(line.cells) do
			local value = data.cells and data.cells[i]
			if value ~= nil then
				cell:ClearAllPoints()
				cell:SetPoint("TOPLEFT", parent, "TOPLEFT", x + self.offsets[i], -top)
				cell:SetText(value.text)
				Widgets.PaintText(cell, value.color or "text")
				cell:Show()
			else
				cell:SetText("")
				cell:Hide()
			end
		end
		if index == 1 and data.header then
			-- A hairline under the column titles.
			self.rule:ClearAllPoints()
			self.rule:SetPoint("TOPLEFT", parent, "TOPLEFT", x, -(top + self.lineHeight - 2))
			self.rule:SetSize(self.width, 1)
			self.rule:Show()
			underlined = true
		end
	end
	if not underlined then
		self.rule:Hide()
	end
	for index = #rows + 1, #self.lines do
		hideLine(self.lines[index])
	end
	return #rows * self.lineHeight
end

function Table:Hide()
	for _, line in ipairs(self.lines) do
		hideLine(line)
	end
	self.rule:Hide()
end

function Widgets.Table(parent, opts)
	opts = opts or {}
	local self = setmetatable({ parent = parent, lines = {} }, Table)
	self.labelWidth = opts.labelWidth or 150
	self.lineHeight = opts.lineHeight or 16
	self.template = opts.template
	-- Where each column starts and how wide it is.
	self.widths, self.offsets = {}, {}
	self.columns = type(opts.columnWidths) == "table" and #opts.columnWidths or opts.columns or 0
	self.width = self.labelWidth
	for i = 1, self.columns do
		self.widths[i] = type(opts.columnWidths) == "table" and opts.columnWidths[i] or opts.columnWidth or 52
		self.offsets[i] = self.width
		self.width = self.width + self.widths[i]
	end
	self.rule = parent:CreateTexture(nil, "ARTWORK")
	Widgets.PaintTexture(self.rule, "border")
	self.rule:Hide()
	return self
end
