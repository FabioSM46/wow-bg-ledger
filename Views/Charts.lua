-- Views/Charts.lua — the chart toolkit: horizontal bars and stacked horizontal bars.
--
-- Views layer. It draws only what it is given: rows built by Logic/ChartData.lua and the
-- axis of ChartData.Scale. It knows nothing about matches and computes no number that is
-- shown: the bar lengths and label positions it works out are geometry, and every number on
-- screen (axis labels, tooltip lines) comes from Logic/ChartData.lua. Colours come from
-- ns.Colors through Window.PaintTexture and Window.PaintText; no colour is written here.
-- Our own toolkit and not LibGraph: docs/decisions.md D7 and D10.
--
-- Every frame is created unnamed (no global) and nothing is created when the file loads.
-- Nothing runs in OnUpdate; nothing here is protected, so a chart can be drawn in combat.
--
-- API:
--
--   Charts.Bars(parent, data, opts)     one bar per row of data, rows { label, value, tooltip }
--                                       (ChartData.PerMap); a nil value draws the empty track
--                                       and "no data"
--   Charts.Stacked(parent, data, opts)  one stacked bar per row, rows { label, segments =
--                                       { { key, value }, ... }, tooltip } (ChartData.StackedWL);
--                                       each segment is coloured by its key (win, loss, neutral)
--
--   Both return a handle:
--     handle.frame                 the chart's frame, a child of parent
--     handle:Update(data, opts)    redraws with new rows (opts nil keeps the previous ones),
--                                  reusing every texture and font string already made, and
--                                  shows the chart
--     handle:Hide() / handle:Show()
--
--   opts (every field optional):
--     width, height      the chart's size (default: the parent's width, the rows' height)
--     x, y               offset of the chart's top left corner from the parent's (default 0, 0)
--     color              Bars only: the ns.Colors key of the bars (default "neutral")
--     ratio              the values are ratios in [0, 1]: axis 0-100%, labelled in percent
--     scale              an axis { min, max, mid } to use in place of ChartData.Scale
--     labelWidth         width of the row labels on the left (default 120)
--     rowHeight, rowGap  height of a row and space between rows (default 16 and 4)
--
--   Charts.Layout(rows, scale, width, opts)  the pure geometry the handle draws, see below.
--
-- Hovering a row's bar (any segment, or the empty track) shows GameTooltip with the row's
-- tooltip lines; leaving the bar hides it.
local _, ns = ...

local Charts = {}
ns.Charts = Charts

local ChartData = assert(ns.ChartData, "Logic/ChartData.lua must be loaded before Views/Charts.lua")
local Window = assert(ns.Window, "Views/Window.lua must be loaded before Views/Charts.lua")

Charts.NO_DATA = "no data"
Charts.DEFAULT_COLOR = "neutral"
Charts.LABEL_WIDTH = 120
Charts.ROW_HEIGHT = 16
Charts.ROW_GAP = 4
Charts.AXIS_HEIGHT = 18
Charts.AXIS_LINE = 1
Charts.TICK_HEIGHT = 4
Charts.GAP = 6
Charts.DEFAULT_WIDTH = 300

-- A drawable number: not nil, not a string, not NaN, not infinite.
local function isNumber(value)
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function escape(text)
	return (string.gsub(tostring(text), "|", "||"))
end

local function option(opts, key, default)
	local value = opts[key]
	if isNumber(value) and value >= 0 then
		return value
	end
	return default
end

-- Pure geometry -------------------------------------------------------------------------

-- An axis value as text: a percentage for ratios, otherwise the number itself (whole
-- numbers without a decimal point, others with one decimal).
function Charts.AxisText(value, ratio)
	if not isNumber(value) then
		return ""
	end
	if ratio then
		return string.format("%d%%", math.floor(value * 100 + 0.5))
	end
	if value == math.floor(value) then
		return string.format("%d", value)
	end
	return string.format("%.1f", value)
end

-- The segments of a row as a dense list of { key, value }: a Bars row ({ value }) is one
-- segment of opts.color, a Stacked row keeps its own. Nil when the row has nothing to draw
-- (a nil value, or no segment holding a number): the row then shows "no data".
local function segmentsOf(row, opts)
	if type(row.segments) == "table" then
		local out = {}
		for _, segment in ipairs(row.segments) do
			if type(segment) == "table" and isNumber(segment.value) then
				out[#out + 1] = { key = segment.key, value = segment.value }
			end
		end
		if #out == 0 then
			return nil
		end
		return out
	end
	if isNumber(row.value) then
		return { { key = opts.color, value = row.value } }
	end
	return nil
end

-- The geometry of a chart, in pixels from its top left corner (y grows downwards).
--
-- rows is a list of Bars or Stacked rows (non-table entries are skipped), scale is
-- { min, max, mid } (ChartData.Scale), width the chart's width. Returns
--
--   { track = { x, width },          where the bars start and how long a full bar is
--     rows = { { label, tooltip, y, height, empty, segments = { { key, x, width } } } },
--     axis = { y, labels = { { text, x } x3 (min, mid, max) } },
--     height }                       the height the rows and the axis take
--
-- A segment's width is value / scale.max of the track, clamped to [0, track]; segments sit
-- end to end and a stack never runs past the track. An empty row (nil value, no numeric
-- segment) has no segments. A scale.max that is not a positive number draws every bar at
-- width 0 and labels the whole axis with scale.min.
function Charts.Layout(rows, scale, width, opts)
	opts = type(opts) == "table" and opts or {}
	scale = type(scale) == "table" and scale or {}
	local labelWidth = option(opts, "labelWidth", Charts.LABEL_WIDTH)
	local rowHeight = option(opts, "rowHeight", Charts.ROW_HEIGHT)
	local rowGap = option(opts, "rowGap", Charts.ROW_GAP)
	local color = opts.color or Charts.DEFAULT_COLOR
	width = isNumber(width) and width > 0 and width or Charts.DEFAULT_WIDTH

	local trackX = labelWidth + Charts.GAP
	local trackWidth = math.max(0, width - trackX)
	local max = scale.max
	local positive = isNumber(max) and max > 0

	local layout = { track = { x = trackX, width = trackWidth }, rows = {} }
	local y = 0
	for _, row in ipairs(type(rows) == "table" and rows or {}) do
		if type(row) == "table" then
			local segments = segmentsOf(row, { color = color })
			local out = {
				label = row.label,
				tooltip = row.tooltip,
				y = y,
				height = rowHeight,
				empty = segments == nil,
				segments = {},
			}
			local x = trackX
			local used = 0
			for _, segment in ipairs(segments or {}) do
				local length = 0
				if positive and segment.value > 0 then
					length = math.min(segment.value / max, 1) * trackWidth
				end
				length = math.min(length, trackWidth - used)
				out.segments[#out.segments + 1] = { key = segment.key, x = x, width = length }
				x = x + length
				used = used + length
			end
			layout.rows[#layout.rows + 1] = out
			y = y + rowHeight + rowGap
		end
	end

	local axisY = y
	local ratio = opts.ratio == true
	local low = isNumber(scale.min) and scale.min or 0
	local mid, high = low, low
	if positive then
		mid = isNumber(scale.mid) and scale.mid or max / 2
		high = max
	end
	layout.axis = {
		y = axisY,
		labels = {
			{ text = Charts.AxisText(low, ratio), x = trackX },
			{ text = Charts.AxisText(mid, ratio), x = trackX + trackWidth / 2 },
			{ text = Charts.AxisText(high, ratio), x = trackX + trackWidth },
		},
	}
	layout.height = axisY + Charts.AXIS_HEIGHT
	return layout
end

-- The axis for a chart's rows: opts.scale when given, otherwise ChartData.Scale over the
-- values (Bars) or the stacked totals (Stacked).
local function scaleFor(kind, data, opts)
	if type(opts.scale) == "table" then
		return opts.scale
	end
	local values = {}
	for _, row in ipairs(type(data) == "table" and data or {}) do
		if type(row) == "table" then
			if kind == "stacked" then
				local total
				for _, segment in ipairs(type(row.segments) == "table" and row.segments or {}) do
					if type(segment) == "table" and isNumber(segment.value) then
						total = (total or 0) + segment.value
					end
				end
				values[#values + 1] = total or false
			else
				values[#values + 1] = isNumber(row.value) and row.value or false
			end
		end
	end
	return ChartData.Scale(values, { ratio = opts.ratio == true })
end

-- Drawing -------------------------------------------------------------------------------

local function tooltipWidget()
	local tip = GameTooltip
	if type(tip) == "table" and type(tip.SetOwner) == "function" and type(tip.AddLine) == "function" then
		return tip
	end
	return nil
end

local function showTooltip(hit)
	local tip = tooltipWidget()
	local lines = hit.lines
	if tip == nil or type(lines) ~= "table" or lines[1] == nil then
		return
	end
	tip:SetOwner(hit, "ANCHOR_RIGHT")
	local r, g, b = ns.ColorRGBA("text")
	tip:SetText(escape(lines[1]), r, g, b)
	local mr, mg, mb = ns.ColorRGBA("muted")
	for i = 2, #lines do
		tip:AddLine(escape(lines[i]), mr, mg, mb)
	end
	tip:Show()
end

local function hideTooltip()
	local tip = tooltipWidget()
	if tip ~= nil and type(tip.Hide) == "function" then
		tip:Hide()
	end
end

local function place(region, parent, x, y, width, height)
	region:ClearAllPoints()
	region:SetPoint("TOPLEFT", parent, "TOPLEFT", x, -y)
	region:SetSize(width, height)
end

-- Places and shows a region, or hides it when it would be less than half a pixel wide or
-- high: the game draws a zero-size region unsized (stretched), not invisible.
local function placeVisible(region, parent, x, y, width, height)
	if width >= 0.5 and height >= 0.5 then
		place(region, parent, x, y, width, height)
		region:Show()
	else
		region:Hide()
	end
end

-- Textures are made once per chart (or per row) and reused by every Update.
local function texture(frame, layer)
	return frame:CreateTexture(nil, layer)
end

-- The widgets of one row, made the first time a chart has that many rows.
local function newRow(chart)
	local frame = chart.frame
	local row = { segments = {} }
	row.label = Window.FontString(frame, "GameFontHighlightSmall")
	row.label:SetJustifyH("LEFT")
	Window.PaintText(row.label, "text")
	row.track = texture(frame, "BACKGROUND")
	Window.PaintTexture(row.track, "track")
	row.noData = Window.FontString(frame, "GameFontDisableSmall")
	row.noData:SetJustifyH("LEFT")
	Window.PaintText(row.noData, "muted")
	row.noData:SetText(Charts.NO_DATA)

	local hit = CreateFrame("Frame", nil, frame)
	hit:EnableMouse(true)
	row.highlight = texture(hit, "OVERLAY")
	row.highlight:SetAllPoints(hit)
	Window.PaintTexture(row.highlight, "highlight")
	row.highlight:Hide()
	hit:SetScript("OnEnter", function(self)
		chart.hovered = self
		row.highlight:Show()
		showTooltip(self)
	end)
	hit:SetScript("OnLeave", function(self)
		if chart.hovered == self then
			chart.hovered = nil
		end
		row.highlight:Hide()
		hideTooltip()
	end)
	row.hit = hit
	return row
end

local function drawRow(chart, row, laid, track)
	local frame = chart.frame
	row.label:SetText(laid.label ~= nil and escape(laid.label) or "")
	place(row.label, frame, 0, laid.y, track.x - Charts.GAP, laid.height)
	row.label:Show()
	placeVisible(row.track, frame, track.x, laid.y, track.width, laid.height)
	placeVisible(row.hit, frame, track.x, laid.y, track.width, laid.height)
	row.hit.lines = laid.tooltip

	for i, segment in ipairs(laid.segments) do
		local tex = row.segments[i]
		if tex == nil then
			tex = texture(frame, "ARTWORK")
			row.segments[i] = tex
		end
		local key = segment.key
		if type(key) ~= "string" or ns.Colors[key] == nil then
			key = Charts.DEFAULT_COLOR
		end
		Window.PaintTexture(tex, key)
		placeVisible(tex, frame, segment.x, laid.y, segment.width, laid.height)
	end
	for i = #laid.segments + 1, #row.segments do
		row.segments[i]:Hide()
	end

	if laid.empty then
		place(row.noData, frame, track.x + Charts.GAP, laid.y, math.max(0, track.width - Charts.GAP), laid.height)
		row.noData:Show()
	else
		row.noData:Hide()
	end
end

local function hideRow(row)
	row.label:Hide()
	row.track:Hide()
	row.noData:Hide()
	row.hit:Hide()
	row.hit.lines = nil
	row.highlight:Hide()
	for _, tex in ipairs(row.segments) do
		tex:Hide()
	end
end

-- The axis line, three ticks and three labels, made once per chart.
local function newAxis(chart)
	local frame = chart.frame
	local axis = { line = texture(frame, "ARTWORK"), ticks = {}, labels = {} }
	Window.PaintTexture(axis.line, "muted")
	for i = 1, 3 do
		axis.ticks[i] = texture(frame, "ARTWORK")
		Window.PaintTexture(axis.ticks[i], "muted")
		axis.labels[i] = Window.FontString(frame, "GameFontDisableSmall")
		Window.PaintText(axis.labels[i], "muted")
	end
	axis.labels[1]:SetJustifyH("LEFT")
	axis.labels[2]:SetJustifyH("CENTER")
	axis.labels[3]:SetJustifyH("RIGHT")
	return axis
end

local AXIS_LABEL_WIDTH = 60

local function drawAxis(chart, layout)
	local axis = chart.axis
	local frame = chart.frame
	local y = layout.axis.y
	placeVisible(axis.line, frame, layout.track.x, y, layout.track.width, Charts.AXIS_LINE)
	for i, label in ipairs(layout.axis.labels) do
		place(
			axis.ticks[i],
			frame,
			math.max(layout.track.x, label.x - Charts.AXIS_LINE),
			y,
			Charts.AXIS_LINE,
			Charts.TICK_HEIGHT
		)
		local labelX = label.x
		if i == 2 then
			labelX = label.x - AXIS_LABEL_WIDTH / 2
		elseif i == 3 then
			labelX = label.x - AXIS_LABEL_WIDTH
		end
		axis.labels[i]:SetText(label.text)
		place(
			axis.labels[i],
			frame,
			labelX,
			y + Charts.TICK_HEIGHT,
			AXIS_LABEL_WIDTH,
			Charts.AXIS_HEIGHT - Charts.TICK_HEIGHT
		)
	end
end

local Handle = {}
Handle.__index = Handle

function Handle:Update(data, opts)
	if type(opts) == "table" then
		self.opts = opts
	end
	opts = self.opts
	local frame = self.frame
	local width = opts.width
	if not (isNumber(width) and width > 0) then
		local ok, parentWidth = pcall(self.parent.GetWidth, self.parent)
		width = ok and isNumber(parentWidth) and parentWidth > 0 and parentWidth or Charts.DEFAULT_WIDTH
	end
	local layout = Charts.Layout(data, scaleFor(self.kind, data, opts), width, opts)

	frame:ClearAllPoints()
	frame:SetPoint("TOPLEFT", self.parent, "TOPLEFT", option(opts, "x", 0), -option(opts, "y", 0))
	frame:SetSize(width, isNumber(opts.height) and opts.height > 0 and opts.height or layout.height)

	-- A row that changes under the mouse loses its tooltip rather than showing stale lines.
	if self.hovered ~= nil then
		self.hovered = nil
		hideTooltip()
	end
	for i, laid in ipairs(layout.rows) do
		local row = self.rows[i]
		if row == nil then
			row = newRow(self)
			self.rows[i] = row
		end
		drawRow(self, row, laid, layout.track)
	end
	for i = #layout.rows + 1, #self.rows do
		hideRow(self.rows[i])
	end
	drawAxis(self, layout)
	self.layout = layout
	frame:Show()
	return self
end

function Handle:Hide()
	if self.hovered ~= nil then
		self.hovered = nil
		hideTooltip()
	end
	self.frame:Hide()
end

function Handle:Show()
	self.frame:Show()
end

local function newChart(kind, parent, data, opts)
	local chart = setmetatable({
		kind = kind,
		parent = parent,
		frame = CreateFrame("Frame", nil, parent),
		rows = {},
		opts = type(opts) == "table" and opts or {},
	}, Handle)
	chart.axis = newAxis(chart)
	return chart:Update(data)
end

function Charts.Bars(parent, data, opts)
	return newChart("bars", parent, data, opts)
end

function Charts.Stacked(parent, data, opts)
	return newChart("stacked", parent, data, opts)
end
