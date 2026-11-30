-- Views/ExportDialog.lua — the export dialog (issue #92): the matches the window shows, as
-- CSV or JSON text in a read-only box, to copy with Ctrl+C. An addon cannot write files,
-- so copying is the way out of the game.
--
-- Views layer: every string of the box comes from Logic/Export.lua; this file only picks
-- the inputs (the window's scope and filters, the settings, the schema version, the time)
-- and shows the result. It computes no number.
--
--   An "Export" button at the right end of the window's tab row opens or closes it.
--   /bgl export [csv|json] opens the window and the dialog in that format (CSV by default).
--
-- The dialog lies over the window's content area, under the title, tab and filter rows, so
-- the scope and the filters stay usable while it is open: it follows them, and the data,
-- through Window.OnRefresh. It is a child of the window: closing the window hides it too.
--
-- What is exported is what the window shows: ctx.filtered (Window.GetFilteredMatches) with
-- the scope's ctx.keyOf; JSON also carries the scope's turn-ins (ctx.turnins, not filtered).
-- With nothing to export, or with unusable saved data, it shows one sentence instead of
-- the box. Every frame is unnamed (no global, no UISpecialFrames entry: Escape only takes
-- the focus off the box, the Close button closes the dialog). The format is kept in memory
-- only.
local _, ns = ...

local ExportDialog = {}
ns.ExportDialog = ExportDialog

local Export = assert(ns.Export, "Logic/Export.lua must be loaded before Views/ExportDialog.lua")
local Schema = assert(ns.Schema, "Logic/Schema.lua must be loaded before Views/ExportDialog.lua")
local Window = assert(ns.Window, "Views/Window.lua must be loaded before Views/ExportDialog.lua")
assert(ns.Slash, "Game/Slash.lua must be loaded before Views/ExportDialog.lua")

ExportDialog.FORMATS = { "csv", "json" }
ExportDialog.LABELS = { csv = "CSV", json = "JSON" }
ExportDialog.TITLE = "Export"
ExportDialog.CLOSE = "Close"
ExportDialog.EMPTY = "Nothing to export yet. Play a battleground: it will be recorded automatically."
ExportDialog.NO_MATCH = "No match to export for these filters."
ExportDialog.TIME_FORMAT = "%Y-%m-%d %H:%M:%S"

ExportDialog.BUTTON_WIDTH = 60
ExportDialog.EXPORT_WIDTH = 80
ExportDialog.ROW_HEIGHT = 22
ExportDialog.SCROLLBAR_WIDTH = 24

-- Pure helpers ------------------------------------------------------------------------

-- The format "/bgl export <args>" asks for: "csv" for no argument, "csv" or "json" in any
-- case, nil for anything else.
function ExportDialog.ParseFormat(args)
	local word = string.lower(string.match(args or "", "^%s*(.-)%s*$"))
	if word == "" then
		return "csv"
	end
	if ExportDialog.LABELS[word] ~= nil then
		return word
	end
	return nil
end

-- The one-line hint above the box: how to copy and how many matches the text holds.
function ExportDialog.Hint(count)
	count = type(count) == "number" and count == count and count or 0
	return string.format("Ctrl+C to copy. %d match%s exported.", count, count == 1 and "" or "es")
end

-- The sentence shown instead of the box, or nil when there is something to export. state
-- is Window.State's: "error" shows the window's own message for unusable saved data.
function ExportDialog.Message(state, dbError)
	if state == "error" then
		return Window.Message("error", dbError)
	elseif state == "empty" then
		return ExportDialog.EMPTY
	elseif state == "noMatch" then
		return ExportDialog.NO_MATCH
	end
	return nil
end

-- The text of the box: Export.Json or Export.Csv over what the window shows.
--   ctx            the window's refresh context (filtered, keyOf, turnins, turninKeyOf,
--                  settings, now)
--   schemaVersion  Schema.VERSION
--   formatTime     function(epochSeconds) -> string, for the CSV's ended column
function ExportDialog.Text(format, ctx, schemaVersion, formatTime)
	if format == "json" then
		return Export.Json(ctx.filtered, ctx.keyOf, ctx.turnins, ctx.turninKeyOf, {
			schemaVersion = schemaVersion,
			now = ctx.now,
		})
	end
	local settings = type(ctx.settings) == "table" and ctx.settings or {}
	return Export.Csv(ctx.filtered, ctx.keyOf, { formatTime = formatTime, marks = settings.marks })
end

-- Frames -------------------------------------------------------------------------------

local format = "csv"
local text = "" -- the generated text: the box always holds exactly this
local lastCtx -- the context of the last window refresh, for a format switch
local focusPending = false
local dialog -- the frames, nil until the dialog first opens
local exportButton

local function formatTime(at)
	if type(date) ~= "function" then
		return nil
	end
	return date(ExportDialog.TIME_FORMAT, at)
end

-- A flat button labelled text, in the window's button style.
local function button(parent, width, label)
	local b = CreateFrame("Button", nil, parent)
	b:SetSize(width, ExportDialog.ROW_HEIGHT)
	b.active = b:CreateTexture(nil, "BACKGROUND")
	b.active:SetAllPoints(b)
	Window.PaintTexture(b.active, "tabActive")
	local highlight = b:CreateTexture(nil, "HIGHLIGHT")
	highlight:SetAllPoints(b)
	Window.PaintTexture(highlight, "highlight")
	b.label = Window.FontString(b)
	b.label:SetPoint("CENTER", b, "CENTER", 0, 0)
	b.label:SetText(label)
	Window.PaintText(b.label, "text")
	return b
end

-- Focuses the box (when focus is true) and selects all its text, so Ctrl+C copies
-- everything. The cursor goes to the start, so the box shows the first lines. A box
-- without the focus is left alone: OnEditFocusGained selects everything when the player
-- clicks back into it, and a sub-range the player selected is not lost on a refresh.
local function selectAll(focus)
	local box = dialog.box
	if focus and type(box.SetFocus) == "function" then
		box:SetFocus()
	end
	if type(box.HasFocus) == "function" and not box:HasFocus() then
		return
	end
	if type(box.SetCursorPosition) == "function" then
		box:SetCursorPosition(0)
	end
	box:HighlightText()
end

local function paintFormats()
	for key, b in pairs(dialog.formats) do
		if key == format then
			b.active:Show()
			Window.PaintText(b.label, "text")
		else
			b.active:Hide()
			Window.PaintText(b.label, "muted")
		end
	end
end

-- Fills the dialog from a window refresh context.
local function update(ctx)
	lastCtx = ctx
	paintFormats()
	local state = Window.State(ns.dbError, #(ctx.matches or {}), #(ctx.filtered or {}))
	local message = ExportDialog.Message(state, ns.dbError)
	if message ~= nil then
		text = ""
		dialog.box:SetText("")
		dialog.fit()
		dialog.scroll:Hide()
		dialog.hint:SetText("")
		dialog.message:SetText(message)
		dialog.message:Show()
		focusPending = false
		return
	end
	dialog.message:Hide()
	dialog.scroll:Show()
	dialog.hint:SetText(ExportDialog.Hint(#ctx.filtered))
	local newText = ExportDialog.Text(format, ctx, Schema.VERSION, formatTime)
	if newText ~= text or focusPending then
		text = newText
		dialog.box:SetText(text)
		dialog.fit()
		selectAll(focusPending)
	end
	focusPending = false
end

-- The box is read-only: any edit puts the generated text back, selected again.
local function revert(box)
	if box:GetText() ~= text then
		box:SetText(text)
		dialog.fit()
		box:HighlightText()
	end
end

local function scrollFrame(parent)
	local ok, scroll = pcall(CreateFrame, "ScrollFrame", nil, parent, "UIPanelScrollFrameTemplate")
	if ok and scroll ~= nil then
		return scroll
	end
	-- Without the template: no scroll bar, the mouse wheel scrolls.
	scroll = CreateFrame("ScrollFrame", nil, parent)
	scroll:EnableMouseWheel(true)
	scroll:SetScript("OnMouseWheel", function(self, delta)
		local range = self:GetVerticalScrollRange() or 0
		local value = (self:GetVerticalScroll() or 0) - delta * 3 * ExportDialog.ROW_HEIGHT
		self:SetVerticalScroll(math.max(0, math.min(range, value)))
	end)
	return scroll
end

local function build(content)
	local pad = Window.PADDING
	local frame = CreateFrame("Frame", nil, content)
	frame:SetAllPoints(content)
	frame:SetFrameLevel((content:GetFrameLevel() or 0) + 20)
	frame:EnableMouse(true)
	local background = frame:CreateTexture(nil, "BACKGROUND")
	background:SetAllPoints(frame)
	Window.PaintTexture(background, "background")

	dialog = { frame = frame, formats = {} }

	local title = Window.FontString(frame, "GameFontNormal")
	title:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -4)
	title:SetText(ExportDialog.TITLE)

	for index, key in ipairs(ExportDialog.FORMATS) do
		local b = button(frame, ExportDialog.BUTTON_WIDTH, ExportDialog.LABELS[key])
		b:SetPoint("TOPLEFT", frame, "TOPLEFT", 60 + (index - 1) * (ExportDialog.BUTTON_WIDTH + 4), 0)
		b:SetScript("OnClick", function()
			ExportDialog.SetFormat(key)
		end)
		dialog.formats[key] = b
	end

	local close = button(frame, ExportDialog.BUTTON_WIDTH, ExportDialog.CLOSE)
	close:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 0)
	close:SetScript("OnClick", function()
		ExportDialog.Close()
	end)
	dialog.close = close

	dialog.hint = Window.FontString(frame)
	dialog.hint:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -(ExportDialog.ROW_HEIGHT + pad))
	Window.PaintText(dialog.hint, "muted")

	local top = 2 * ExportDialog.ROW_HEIGHT + pad
	local scroll = scrollFrame(frame)
	scroll:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, -top)
	scroll:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -ExportDialog.SCROLLBAR_WIDTH, 0)
	dialog.scroll = scroll

	local width, height = Window.ContentSize()
	local box = CreateFrame("EditBox", nil, scroll)
	box:SetMultiLine(true)
	box:SetAutoFocus(false)
	if type(box.SetMaxLetters) == "function" then
		box:SetMaxLetters(0)
	end
	if type(box.SetMaxBytes) == "function" then
		box:SetMaxBytes(0)
	end
	pcall(box.SetFontObject, box, "ChatFontNormal")
	box:SetWidth(width - ExportDialog.SCROLLBAR_WIDTH)
	local minHeight = math.max(ExportDialog.ROW_HEIGHT, height - top)
	box:SetHeight(minHeight)
	box:SetTextColor(ns.ColorRGBA("text"))
	box:SetScript("OnTextChanged", revert)
	box:SetScript("OnEscapePressed", function(self)
		self:ClearFocus()
	end)
	box:SetScript("OnEditFocusGained", function(self)
		self:HighlightText()
	end)
	scroll:SetScrollChild(box)

	-- The scroll child must be as tall as its text, or the scroll frame has no range to
	-- scroll: an invisible font string of the box's font and width measures the text after
	-- every SetText. The box keeps at least the height of the visible area, so a click
	-- anywhere in it lands in the box.
	local measure = Window.FontString(frame)
	local fontObject = type(box.GetFontObject) == "function" and box:GetFontObject() or nil
	pcall(measure.SetFontObject, measure, fontObject or "ChatFontNormal")
	measure:SetWidth(width - ExportDialog.SCROLLBAR_WIDTH)
	if type(measure.SetWordWrap) == "function" then
		measure:SetWordWrap(true)
	end
	measure:SetAlpha(0)
	measure:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
	function dialog.fit()
		measure:SetText(box:GetText() or "")
		local textHeight = measure:GetStringHeight()
		if type(textHeight) ~= "number" or textHeight ~= textHeight then
			textHeight = 0
		end
		box:SetHeight(math.max(minHeight, textHeight + 4))
		if type(scroll.UpdateScrollChildRect) == "function" then
			scroll:UpdateScrollChildRect()
		end
	end
	-- A click anywhere in the text area focuses the box, even below the last line.
	scroll:EnableMouse(true)
	scroll:SetScript("OnMouseDown", function()
		box:SetFocus()
	end)
	dialog.box = box

	dialog.message = Window.FontString(frame)
	dialog.message:SetPoint("CENTER", frame, "CENTER", 0, 0)
	dialog.message:SetWidth(width - 2 * pad)
	Window.PaintText(dialog.message, "muted")
	dialog.message:Hide()

	frame:Hide()
end

function ExportDialog.IsShown()
	return dialog ~= nil and dialog.frame:IsShown() == true
end

-- Opens the window and the dialog in a format ("csv" when nil or unknown): the text is
-- focused and selected.
function ExportDialog.Open(value)
	format = ExportDialog.LABELS[value] ~= nil and value or "csv"
	if not Window.IsShown() then
		Window.Show()
	end
	local _, content = Window.Frames()
	if content == nil then
		return
	end
	if dialog == nil then
		build(content)
	end
	text = ""
	focusPending = true
	dialog.frame:Show()
	Window.Refresh()
end

function ExportDialog.Close()
	if dialog ~= nil then
		if type(dialog.box.ClearFocus) == "function" then
			dialog.box:ClearFocus()
		end
		dialog.frame:Hide()
	end
end

-- Switches the format of the open dialog; the new text is selected again.
function ExportDialog.SetFormat(value)
	if ExportDialog.LABELS[value] == nil then
		return false
	end
	format = value
	if ExportDialog.IsShown() then
		focusPending = true
		if lastCtx ~= nil then
			update(lastCtx)
		else
			Window.Refresh()
		end
	end
	return true
end

function ExportDialog.Format()
	return format
end

-- The text the box holds now ("" while a sentence is shown instead).
function ExportDialog.CurrentText()
	return text
end

-- The Export button, at the right end of the tab row, created with the window.
local function ensureButton()
	if exportButton ~= nil then
		return
	end
	local frame = Window.Frames()
	if frame == nil then
		return
	end
	exportButton = button(frame, ExportDialog.EXPORT_WIDTH, ExportDialog.TITLE)
	exportButton:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -Window.PADDING, -(Window.TITLE_HEIGHT + Window.PADDING))
	exportButton:SetScript("OnClick", function()
		if ExportDialog.IsShown() then
			ExportDialog.Close()
		else
			ExportDialog.Open("csv")
		end
	end)
end

Window.OnRefresh(function(ctx)
	ensureButton()
	if ExportDialog.IsShown() then
		update(ctx)
	end
end)

-- Exempt from the unusable-saved-data check: the dialog shows the window's error state.
ns.Slash.Register("export", function(args)
	local value = ExportDialog.ParseFormat(args)
	if value == nil then
		local word = string.gsub(string.match(args or "", "^%s*(.-)%s*$"), "|", "||")
		ns.Print("unknown export format '" .. word .. "'. Type /bgl export csv or /bgl export json.")
		return
	end
	ExportDialog.Open(value)
end, true)
