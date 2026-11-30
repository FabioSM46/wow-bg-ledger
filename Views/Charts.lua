-- Views/Charts.lua — the chart toolkit: horizontal bars, stacked horizontal bars, line charts
-- and time-axis columns.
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
--
-- Line charts and time-axis columns (x grows with time, left to right):
--
--   Charts.Line(parent, series, opts)   one line per series, series = { { key, color,
--                                       points = { { x = <index>, y = <number|nil>, tooltip,
--                                       label }, ... } }, ... }; x is the point's 1-based
--                                       position on the time axis (missing: its place in the
--                                       list), color an ns.Colors key (default "neutral").
--                                       A CreateLine segment joins consecutive points holding
--                                       a number, a nil y breaks the line, and every number
--                                       gets a small dot. Without CreateLine only the dots
--                                       are drawn.
--   Charts.Columns(parent, data, opts)  one vertical column per row, left to right, rows
--                                       { label, value | segments = { { key, value } },
--                                       tooltip } as for Bars and Stacked
--
--   Both return a handle with the same frame, Update(data, opts), Hide and Show as above;
--   Update reuses every line, dot, column texture and hover area already made.
--
--   opts (every field optional), besides width, x, y, ratio, scale and color as above:
--     height       the chart's height, axis labels included (default Charts.PLOT_HEIGHT)
--     labelWidth   width of the y labels on the left (default Charts.Y_LABEL_WIDTH)
--     labels       Line only: { [x] = text }, the x labels (default: the points' label)
--     thickness    line thickness (default Charts.LINE_THICKNESS)
--     overlay      Columns only: { key, color, points = { { x = <column>, y, tooltip } },
--                  scale, ratio }, one line through the column centres on its own axis,
--                  labelled on the right; color defaults to Charts.OVERLAY_COLOR and scale to
--                  ChartData.Scale over its values
--
--   The y axis is labelled min, mid and max of the scale (percent with ratio), the x axis at
--   the first, middle and last position only. Hovering a dot or a column shows GameTooltip
--   with its tooltip lines; leaving it hides it.
--
--   Charts.LineLayout(series, scale, width, height, opts) and
--   Charts.ColumnLayout(rows, scale, width, height, opts) are the pure geometry they draw.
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

-- Line charts and time-axis columns -----------------------------------------------------
--
-- Both draw inside a plot rectangle: the y axis labels (min, mid, max) on its left, the x
-- labels (first, middle, last point) under its base line. The geometry is pure and works in
-- pixels from the chart's top left corner, y growing downwards.

Charts.PLOT_HEIGHT = 140
Charts.Y_LABEL_WIDTH = 40
Charts.X_LABEL_WIDTH = 80
Charts.TOP_PAD = 4
Charts.DOT_SIZE = 4
Charts.HIT_SIZE = 10
Charts.LINE_THICKNESS = 2
Charts.COLUMN_GAP = 2
Charts.OVERLAY_COLOR = "text"

-- The plot rectangle of a chart of width x height; rightWidth is room kept on the right for
-- a second axis (the overlay of Columns).
local function plotRect(width, height, opts, rightWidth)
	width = isNumber(width) and width > 0 and width or Charts.DEFAULT_WIDTH
	height = isNumber(height) and height > 0 and height or Charts.PLOT_HEIGHT
	local labelWidth = option(opts, "labelWidth", Charts.Y_LABEL_WIDTH)
	local x = labelWidth + Charts.GAP
	return {
		x = x,
		y = Charts.TOP_PAD,
		width = math.max(0, width - x - rightWidth),
		height = math.max(0, height - Charts.TOP_PAD - Charts.AXIS_HEIGHT),
	}
end

-- The low and high ends of an axis: { min, max } with a max that is not above min drawing
-- every value on the base line.
local function axisRange(scale)
	scale = type(scale) == "table" and scale or {}
	local low = isNumber(scale.min) and scale.min or 0
	local high = isNumber(scale.max) and scale.max or low
	local mid = low
	if high > low then
		mid = isNumber(scale.mid) and scale.mid or (low + high) / 2
	else
		high = low
	end
	return low, mid, high
end

-- The pixel row of a value on an axis, clamped to the plot.
local function yOf(value, low, high, plot)
	local share = 0
	if high > low then
		share = math.max(0, math.min(1, (value - low) / (high - low)))
	end
	return plot.y + plot.height - share * plot.height
end

-- The three labels of a vertical axis, at the plot's base, middle and top.
-- A collapsed axis (max not above min) labels only its base: the mid and max entries keep their
-- place with an empty text, so no label repeats the min or sits at the top with its value.
local function yLabels(scale, plot, ratio)
	local low, mid, high = axisRange(scale)
	if high <= low then
		local base = plot.y + plot.height
		return {
			{ text = Charts.AxisText(low, ratio), y = base },
			{ text = "", y = base },
			{ text = "", y = plot.y },
		}
	end
	return {
		{ text = Charts.AxisText(low, ratio), y = plot.y + plot.height },
		{ text = Charts.AxisText(mid, ratio), y = yOf(mid, low, high, plot) },
		{ text = Charts.AxisText(high, ratio), y = plot.y },
	}
end

-- The x labels: first, middle and last of count positions, each once (one position gives one
-- label, two give two). labelOf(i) is the text, xOf(i) the pixel column.
local function xLabels(count, labelOf, xOf)
	local out = {}
	if count < 1 then
		return out
	end
	local seen = {}
	for _, i in ipairs({ 1, math.floor((count + 1) / 2), count }) do
		if not seen[i] then
			seen[i] = true
			local text = labelOf(i)
			out[#out + 1] = { text = text ~= nil and tostring(text) or "", x = xOf(i), index = i }
		end
	end
	return out
end

-- The x of a point: its x field when it is a positive number, otherwise its place in the list.
local function pointIndex(point, position)
	if isNumber(point.x) and point.x >= 1 then
		return point.x
	end
	return position
end

-- One series traced on the plot: segments between consecutive points that both hold a
-- number (a nil y, or a point that is not a table, breaks the line) and one dot per number.
-- This is the line code shared by Line and the overlay of Columns.
local function trace(series, low, high, plot, xOf)
	local key = series.color
	if type(key) ~= "string" or ns.Colors[key] == nil then
		key = Charts.DEFAULT_COLOR
	end
	local out = { key = series.key, color = key, segments = {}, dots = {} }
	local previous
	for position, point in ipairs(type(series.points) == "table" and series.points or {}) do
		local dot
		if type(point) == "table" and isNumber(point.y) then
			dot = {
				x = xOf(pointIndex(point, position)),
				y = yOf(point.y, low, high, plot),
				tooltip = point.tooltip,
			}
			out.dots[#out.dots + 1] = dot
			if previous ~= nil then
				out.segments[#out.segments + 1] = { x1 = previous.x, y1 = previous.y, x2 = dot.x, y2 = dot.y }
			end
		end
		previous = dot
	end
	return out
end

-- The number of x positions of a set of series: the largest point index, at least 0.
local function pointCount(list)
	local count = 0
	for _, series in ipairs(list) do
		for position, point in ipairs(type(series.points) == "table" and series.points or {}) do
			if type(point) == "table" then
				count = math.max(count, math.floor(pointIndex(point, position)))
			end
		end
	end
	return count
end

-- The label of x position i: opts.labels[i], otherwise the label field of the first point at i.
local function labelFinder(list, labels)
	return function(i)
		if type(labels) == "table" and labels[i] ~= nil then
			return labels[i]
		end
		for _, series in ipairs(list) do
			for position, point in ipairs(type(series.points) == "table" and series.points or {}) do
				if type(point) == "table" and pointIndex(point, position) == i and point.label ~= nil then
					return point.label
				end
			end
		end
		return nil
	end
end

local function seriesList(series)
	local list = {}
	for _, one in ipairs(type(series) == "table" and series or {}) do
		if type(one) == "table" then
			list[#list + 1] = one
		end
	end
	return list
end

-- The geometry of a line chart.
--
-- series is a list of { key, color, points = { { x, y, tooltip, label }, ... } } (x is the
-- point's index on the time axis, 1-based; a missing x is the point's place in the list),
-- scale an axis { min, max, mid } (ChartData.Scale), width and height the chart's size.
-- opts (optional): labels = { [x] = text } for the x axis, ratio for percent y labels,
-- labelWidth for the y labels' column. Returns
--
--   { plot = { x, y, width, height },
--     series = { { key, color, segments = { { x1, y1, x2, y2 } }, dots = { { x, y, tooltip } } } },
--     axis = { y = { { text, y } x3 (min, mid, max) }, x = { y, labels = { { text, x, index } } } },
--     height }
--
-- With n positions, position i sits at (i - 1) / (n - 1) of the plot's width; a single
-- position sits in the middle. A value outside the scale is clamped to the plot's edge.
function Charts.LineLayout(series, scale, width, height, opts)
	opts = type(opts) == "table" and opts or {}
	local plot = plotRect(width, height, opts, 0)
	local list = seriesList(series)
	local count = pointCount(list)
	local function xOf(i)
		if count <= 1 then
			return plot.x + plot.width / 2
		end
		return plot.x + (i - 1) / (count - 1) * plot.width
	end
	local low, _, high = axisRange(scale)
	local layout = { plot = plot, series = {} }
	for _, one in ipairs(list) do
		layout.series[#layout.series + 1] = trace(one, low, high, plot, xOf)
	end
	layout.axis = {
		y = yLabels(scale, plot, opts.ratio == true),
		x = { y = plot.y + plot.height, labels = xLabels(count, labelFinder(list, opts.labels), xOf) },
	}
	layout.height = plot.y + plot.height + Charts.AXIS_HEIGHT
	return layout
end

-- The geometry of a time-axis column chart.
--
-- rows is a list of { label, value | segments = { { key, value } }, tooltip } (the rows of
-- Bars and Stacked), one column per row from left to right; scale the axis of the columns.
-- opts (optional): color (the key of single-value columns, default "neutral"), ratio,
-- labelWidth, and overlay = { points, color, scale, ratio }: one line through the column
-- centres (point x = column index) on its own axis, labelled on the right (scale defaults
-- to ChartData.Scale over its values). Returns
--
--   { plot, columns = { { label, tooltip, x, width, slot = { x, width }, empty,
--                         segments = { { key, y, height } } } },
--     overlay = <a series as in LineLayout, or nil>,
--     axis = { y, right = <labels or nil>, x },
--     height }
--
-- Segments are stacked from the base line up and never run past the plot's top; an empty
-- column (no numeric value or segment) has no segments but keeps its slot and tooltip.
function Charts.ColumnLayout(rows, scale, width, height, opts)
	opts = type(opts) == "table" and opts or {}
	local overlay = type(opts.overlay) == "table" and opts.overlay or nil
	local plot = plotRect(width, height, opts, overlay and (Charts.Y_LABEL_WIDTH + Charts.GAP) or 0)
	local color = opts.color or Charts.DEFAULT_COLOR

	local list = {}
	for _, row in ipairs(type(rows) == "table" and rows or {}) do
		if type(row) == "table" then
			list[#list + 1] = row
		end
	end
	local count = #list
	local slot = count > 0 and plot.width / count or 0
	local gap = math.min(Charts.COLUMN_GAP, slot / 2)
	local function xOf(i)
		return plot.x + (i - 0.5) * slot
	end

	local low, _, high = axisRange(scale)
	local base = plot.y + plot.height
	local layout = { plot = plot, columns = {} }
	for i, row in ipairs(list) do
		local segments = segmentsOf(row, { color = color })
		local column = {
			label = row.label,
			tooltip = row.tooltip,
			x = plot.x + (i - 1) * slot + gap / 2,
			width = math.max(0, slot - gap),
			slot = { x = plot.x + (i - 1) * slot, width = slot },
			empty = segments == nil,
			segments = {},
		}
		local used = 0
		for _, segment in ipairs(segments or {}) do
			local length = 0
			if high > low and segment.value > 0 then
				length = math.min(segment.value / (high - low), 1) * plot.height
			end
			length = math.min(length, plot.height - used)
			used = used + length
			column.segments[#column.segments + 1] = { key = segment.key, y = base - used, height = length }
		end
		layout.columns[#layout.columns + 1] = column
	end

	layout.axis = {
		y = yLabels(scale, plot, opts.ratio == true),
		x = {
			y = base,
			labels = xLabels(count, function(i)
				return list[i].label
			end, xOf),
		},
	}
	if overlay ~= nil then
		local overlayScale = overlay.scale
		if type(overlayScale) ~= "table" then
			local values = {}
			for _, point in ipairs(type(overlay.points) == "table" and overlay.points or {}) do
				values[#values + 1] = type(point) == "table" and isNumber(point.y) and point.y or false
			end
			overlayScale = ChartData.Scale(values, { ratio = overlay.ratio == true })
		end
		local overlayLow, _, overlayHigh = axisRange(overlayScale)
		layout.overlay = trace({
			key = overlay.key,
			color = overlay.color or Charts.OVERLAY_COLOR,
			points = overlay.points,
		}, overlayLow, overlayHigh, plot, xOf)
		layout.axis.right = yLabels(overlayScale, plot, overlay.ratio == true)
	end
	layout.height = base + Charts.AXIS_HEIGHT
	return layout
end

-- Drawing of Line and Columns -----------------------------------------------------------

-- A hover area with its highlight, shown over a dot or a column; made once and reused.
local function newHit(chart)
	local hit = CreateFrame("Frame", nil, chart.frame)
	hit:EnableMouse(true)
	hit.highlight = texture(hit, "OVERLAY")
	hit.highlight:SetAllPoints(hit)
	Window.PaintTexture(hit.highlight, "highlight")
	hit.highlight:Hide()
	hit:SetScript("OnEnter", function(self)
		chart.hovered = self
		self.highlight:Show()
		showTooltip(self)
	end)
	hit:SetScript("OnLeave", function(self)
		if chart.hovered == self then
			chart.hovered = nil
		end
		self.highlight:Hide()
		hideTooltip()
	end)
	return hit
end

-- The next widget of a pool, made by make() the first time the pool runs that deep.
local function take(chart, pool, make)
	local list = chart.pools[pool]
	local used = (chart.used[pool] or 0) + 1
	chart.used[pool] = used
	if list[used] == nil then
		list[used] = make()
	end
	return list[used]
end

local function canDrawLines(frame)
	return type(frame.CreateLine) == "function"
end

-- One line segment, or nothing on a client without CreateLine (the dots still show).
local function drawSegment(chart, segment, key)
	local frame = chart.frame
	if not canDrawLines(frame) then
		return
	end
	local line = take(chart, "lines", function()
		return frame:CreateLine(nil, "ARTWORK")
	end)
	line:ClearAllPoints()
	line:SetStartPoint("TOPLEFT", frame, segment.x1, -segment.y1)
	line:SetEndPoint("TOPLEFT", frame, segment.x2, -segment.y2)
	line:SetThickness(option(chart.opts, "thickness", Charts.LINE_THICKNESS))
	Window.PaintTexture(line, key)
	line:Show()
end

-- above lifts a hover area over the column ones, so a point on a column gets its own tooltip.
local function drawHit(chart, x, y, width, height, lines, above)
	local hit = take(chart, "hits", function()
		return newHit(chart)
	end)
	hit.lines = lines
	local ok, level = pcall(chart.frame.GetFrameLevel, chart.frame)
	if ok and isNumber(level) then
		hit:SetFrameLevel(level + (above and 2 or 1))
	end
	hit.highlight:Hide()
	placeVisible(hit, chart.frame, x, y, width, height)
end

local function drawTrace(chart, traced)
	for _, segment in ipairs(traced.segments) do
		drawSegment(chart, segment, traced.color)
	end
	local half = Charts.DOT_SIZE / 2
	local hitHalf = Charts.HIT_SIZE / 2
	for _, dot in ipairs(traced.dots) do
		local tex = take(chart, "dots", function()
			return texture(chart.frame, "OVERLAY")
		end)
		Window.PaintTexture(tex, traced.color)
		place(tex, chart.frame, dot.x - half, dot.y - half, Charts.DOT_SIZE, Charts.DOT_SIZE)
		tex:Show()
		drawHit(chart, dot.x - hitHalf, dot.y - hitHalf, Charts.HIT_SIZE, Charts.HIT_SIZE, dot.tooltip, true)
	end
end

local function drawColumn(chart, column)
	for _, segment in ipairs(column.segments) do
		local tex = take(chart, "bars", function()
			return texture(chart.frame, "ARTWORK")
		end)
		local key = segment.key
		if type(key) ~= "string" or ns.Colors[key] == nil then
			key = Charts.DEFAULT_COLOR
		end
		Window.PaintTexture(tex, key)
		placeVisible(tex, chart.frame, column.x, segment.y, column.width, segment.height)
	end
end

-- The axis widgets of a plot: two lines (left and base), three labels per side and three x
-- labels, made once per chart.
local function newPlotAxis(chart)
	local frame = chart.frame
	local axis = { left = texture(frame, "ARTWORK"), base = texture(frame, "ARTWORK"), y = {}, right = {}, x = {} }
	Window.PaintTexture(axis.left, "muted")
	Window.PaintTexture(axis.base, "muted")
	for i = 1, 3 do
		for _, side in ipairs({ "y", "right", "x" }) do
			axis[side][i] = Window.FontString(frame, "GameFontDisableSmall")
			Window.PaintText(axis[side][i], "muted")
		end
		axis.y[i]:SetJustifyH("RIGHT")
		axis.right[i]:SetJustifyH("LEFT")
	end
	return axis
end

local function drawPlotAxis(chart, layout)
	local axis = chart.axis
	local frame = chart.frame
	local plot = layout.plot
	local textHeight = Charts.AXIS_HEIGHT - Charts.TICK_HEIGHT
	placeVisible(axis.left, frame, plot.x - Charts.AXIS_LINE, plot.y, Charts.AXIS_LINE, plot.height)
	placeVisible(axis.base, frame, plot.x, plot.y + plot.height, plot.width, Charts.AXIS_LINE)
	for i = 1, 3 do
		local label = layout.axis.y[i]
		axis.y[i]:SetText(label.text)
		place(axis.y[i], frame, 0, label.y - textHeight / 2, plot.x - Charts.GAP, textHeight)
		axis.y[i]:Show()
		local right = layout.axis.right and layout.axis.right[i]
		if right ~= nil then
			axis.right[i]:SetText(right.text)
			place(
				axis.right[i],
				frame,
				plot.x + plot.width + Charts.GAP,
				right.y - textHeight / 2,
				Charts.Y_LABEL_WIDTH,
				textHeight
			)
			axis.right[i]:Show()
		else
			axis.right[i]:Hide()
		end
		local xLabel = layout.axis.x.labels[i]
		local fontString = axis.x[i]
		if xLabel ~= nil then
			-- The first label starts at its point, the last ends at it, any other is centred.
			local labelX, justify = xLabel.x - Charts.X_LABEL_WIDTH / 2, "CENTER"
			local last = layout.axis.x.labels[#layout.axis.x.labels]
			if #layout.axis.x.labels > 1 and i == 1 then
				labelX, justify = xLabel.x, "LEFT"
			elseif #layout.axis.x.labels > 1 and xLabel == last then
				labelX, justify = xLabel.x - Charts.X_LABEL_WIDTH, "RIGHT"
			end
			fontString:SetJustifyH(justify)
			fontString:SetText(escape(xLabel.text))
			place(fontString, frame, labelX, layout.axis.x.y + Charts.TICK_HEIGHT, Charts.X_LABEL_WIDTH, textHeight)
			fontString:Show()
		else
			fontString:Hide()
		end
	end
end

-- The axis of a line chart or of columns: opts.scale, otherwise ChartData.Scale over every
-- point (Line) or every column total (Columns).
local function plotScaleFor(kind, data, opts)
	if type(opts.scale) == "table" then
		return opts.scale
	end
	if kind == "columns" then
		-- A single-value column counts as a one-segment stack.
		local rows = {}
		for _, row in ipairs(type(data) == "table" and data or {}) do
			if type(row) == "table" then
				if type(row.segments) == "table" then
					rows[#rows + 1] = row
				else
					rows[#rows + 1] = { segments = { { value = row.value } } }
				end
			end
		end
		return scaleFor("stacked", rows, opts)
	end
	local values = {}
	for _, one in ipairs(seriesList(data)) do
		for _, point in ipairs(type(one.points) == "table" and one.points or {}) do
			values[#values + 1] = type(point) == "table" and isNumber(point.y) and point.y or false
		end
	end
	return ChartData.Scale(values, { ratio = opts.ratio == true })
end

local PlotHandle = { Hide = Handle.Hide, Show = Handle.Show }
PlotHandle.__index = PlotHandle

function PlotHandle:Update(data, opts)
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
	local height = isNumber(opts.height) and opts.height > 0 and opts.height or Charts.PLOT_HEIGHT
	local scale = plotScaleFor(self.kind, data, opts)
	local layout
	if self.kind == "columns" then
		layout = Charts.ColumnLayout(data, scale, width, height, opts)
	else
		layout = Charts.LineLayout(data, scale, width, height, opts)
	end

	frame:ClearAllPoints()
	frame:SetPoint("TOPLEFT", self.parent, "TOPLEFT", option(opts, "x", 0), -option(opts, "y", 0))
	frame:SetSize(width, height)

	if self.hovered ~= nil then
		self.hovered = nil
		hideTooltip()
	end
	self.used = {}
	if self.kind == "columns" then
		for _, column in ipairs(layout.columns) do
			drawColumn(self, column)
			drawHit(self, column.slot.x, layout.plot.y, column.slot.width, layout.plot.height, column.tooltip)
		end
		if layout.overlay ~= nil then
			drawTrace(self, layout.overlay)
		end
	else
		for _, traced in ipairs(layout.series) do
			drawTrace(self, traced)
		end
	end
	-- Whatever this draw did not use stays made and hidden, ready for the next one.
	for pool, list in pairs(self.pools) do
		for i = (self.used[pool] or 0) + 1, #list do
			list[i]:Hide()
		end
	end
	for i = (self.used.hits or 0) + 1, #self.pools.hits do
		self.pools.hits[i].lines = nil
	end
	drawPlotAxis(self, layout)
	self.layout = layout
	frame:Show()
	return self
end

local function newPlot(kind, parent, data, opts)
	local chart = setmetatable({
		kind = kind,
		parent = parent,
		frame = CreateFrame("Frame", nil, parent),
		pools = { lines = {}, dots = {}, bars = {}, hits = {} },
		used = {},
		opts = type(opts) == "table" and opts or {},
	}, PlotHandle)
	chart.axis = newPlotAxis(chart)
	return chart:Update(data)
end

function Charts.Line(parent, series, opts)
	return newPlot("line", parent, series, opts)
end

function Charts.Columns(parent, data, opts)
	return newPlot("columns", parent, data, opts)
end
