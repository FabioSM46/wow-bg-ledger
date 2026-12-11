local helper = require("spec.helper")

-- Views/Charts.lua: the pure geometry, then the drawing against stubbed frames.
describe("Charts", function()
	local FILES = {
		"Core.lua",
		"Logic/Result.lua",
		"Logic/Stats.lua",
		"Logic/ChartData.lua",
		"Logic/Reputation.lua",
		"Logic/Rank.lua",
		"Logic/Session.lua",
		"Logic/Schema.lua",
		"Logic/Account.lua",
		"Game/Slash.lua",
		"Views/Colors.lua",
		"Views/Widgets.lua",
		"Views/Menu.lua",
		"Views/Window.lua",
		"Views/Charts.lua",
	}
	local OPTS = { labelWidth = 94, rowHeight = 10, rowGap = 2 }
	-- With width 300 the track starts at 94 + GAP (6) = 100 and is 200 long.
	local WIDTH = 300
	local game, ns, Charts, tooltip

	local function scale(max)
		return { min = 0, max = max, mid = max / 2 }
	end

	-- A GameTooltip stand-in that records what it was asked to show.
	local function stubTooltip()
		local tip = { lines = {}, shown = false }
		function tip:SetOwner(owner, anchor)
			self.owner, self.anchor, self.lines = owner, anchor, {}
		end
		function tip:SetText(text)
			self.lines = { text }
		end
		function tip:AddLine(text)
			self.lines[#self.lines + 1] = text
		end
		function tip:Show()
			self.shown = true
		end
		function tip:Hide()
			self.shown = false
		end
		return tip
	end

	before_each(function()
		game = helper.stubGame()
		tooltip = stubTooltip()
		game.setGlobal("GameTooltip", tooltip)
		ns = helper.load(FILES)
		Charts = ns.Charts
	end)

	after_each(function()
		game.setGlobal("GameTooltip", nil)
		game.restore()
	end)

	describe("Layout", function()
		it("sizes bars in proportion to value / scale.max", function()
			local layout = Charts.Layout({
				{ label = "A", value = 10 },
				{ label = "B", value = 5 },
				{ label = "C", value = 0 },
			}, scale(20), WIDTH, OPTS)
			assert.are.same({ x = 100, width = 200 }, layout.track)
			assert.are.equal(3, #layout.rows)
			assert.are.equal(100, layout.rows[1].segments[1].width)
			assert.are.equal(50, layout.rows[2].segments[1].width)
			assert.are.equal(0, layout.rows[3].segments[1].width)
			assert.are.equal(100, layout.rows[1].segments[1].x)
			assert.is_false(layout.rows[3].empty)
		end)

		it("stacks rows downwards and puts the axis under them", function()
			local layout = Charts.Layout({ { value = 1 }, { value = 2 } }, scale(2), WIDTH, OPTS)
			assert.are.equal(0, layout.rows[1].y)
			assert.are.equal(12, layout.rows[2].y)
			assert.are.equal(24, layout.axis.y)
			assert.are.equal(24 + Charts.AXIS_HEIGHT, layout.height)
		end)

		it("draws a nil value as an empty row with no segment", function()
			local layout = Charts.Layout({ { label = "A", value = nil, tooltip = { "A" } } }, scale(1), WIDTH, OPTS)
			assert.is_true(layout.rows[1].empty)
			assert.are.same({}, layout.rows[1].segments)
			assert.are.same({ "A" }, layout.rows[1].tooltip)
		end)

		it("treats NaN and infinities as no data", function()
			local layout = Charts.Layout({ { value = 0 / 0 }, { value = math.huge } }, scale(1), WIDTH, OPTS)
			assert.is_true(layout.rows[1].empty)
			assert.is_true(layout.rows[2].empty)
		end)

		it("clamps a value beyond the scale to the track and a negative one to zero", function()
			local layout = Charts.Layout({ { value = 50 }, { value = -3 } }, scale(10), WIDTH, OPTS)
			assert.are.equal(200, layout.rows[1].segments[1].width)
			assert.are.equal(0, layout.rows[2].segments[1].width)
		end)

		it("draws every bar at width 0 with a zero or missing max", function()
			for _, s in ipairs({ scale(0), { min = 0 }, "broken" }) do
				local layout = Charts.Layout({ { value = 3 } }, s, WIDTH, OPTS)
				assert.are.equal(0, layout.rows[1].segments[1].width)
				assert.are.equal("0", layout.axis.labels[3].text)
			end
		end)

		it("places stacked segments end to end, summing to the total", function()
			local layout = Charts.Layout({
				{
					label = "WSG",
					segments = {
						{ key = "win", value = 3 },
						{ key = "loss", value = 1 },
						{ key = "neutral", value = 1 },
					},
				},
			}, scale(10), WIDTH, OPTS)
			local segments = layout.rows[1].segments
			assert.are.same({ key = "win", x = 100, width = 60 }, segments[1])
			assert.are.same({ key = "loss", x = 160, width = 20 }, segments[2])
			assert.are.same({ key = "neutral", x = 180, width = 20 }, segments[3])
		end)

		it("never lets a stack run past the track", function()
			local layout = Charts.Layout({
				{ segments = { { key = "win", value = 8 }, { key = "loss", value = 8 } } },
			}, scale(10), WIDTH, OPTS)
			local segments = layout.rows[1].segments
			assert.are.equal(160, segments[1].width)
			assert.are.equal(40, segments[2].width)
		end)

		it("skips non-numeric segments and draws a row without any as empty", function()
			local layout = Charts.Layout({
				{ segments = { { key = "win", value = "x" }, { key = "loss", value = 2 } } },
				{ segments = { { key = "win" } } },
				{ segments = {} },
			}, scale(10), WIDTH, OPTS)
			assert.are.same({ { key = "loss", x = 100, width = 40 } }, layout.rows[1].segments)
			assert.is_true(layout.rows[2].empty)
			assert.is_true(layout.rows[3].empty)
		end)

		it("gives a plain bar the opts.color key, neutral by default", function()
			local layout = Charts.Layout({ { value = 1 } }, scale(1), WIDTH, { color = "win" })
			assert.are.equal("win", layout.rows[1].segments[1].key)
			layout = Charts.Layout({ { value = 1 } }, scale(1), WIDTH)
			assert.are.equal("neutral", layout.rows[1].segments[1].key)
		end)

		it("skips rows that are not tables, keeping the output dense", function()
			local layout = Charts.Layout({ "junk", { value = 1 }, 7 }, scale(1), WIDTH, OPTS)
			assert.are.equal(1, #layout.rows)
			assert.are.equal(0, layout.rows[1].y)
		end)

		it("labels the axis min, mid and max, at the start, middle and end of the track", function()
			local layout = Charts.Layout({}, scale(5), WIDTH, OPTS)
			assert.are.same({
				{ text = "0", x = 100 },
				{ text = "2.5", x = 200 },
				{ text = "5", x = 300 },
			}, layout.axis.labels)
		end)

		it("labels a ratio axis in percent", function()
			local layout = Charts.Layout({}, scale(1), WIDTH, { ratio = true })
			assert.are.equal("0%", layout.axis.labels[1].text)
			assert.are.equal("50%", layout.axis.labels[2].text)
			assert.are.equal("100%", layout.axis.labels[3].text)
		end)

		it("survives missing rows, a missing width and a track narrower than the labels", function()
			local layout = Charts.Layout(nil, nil, nil)
			assert.are.same({}, layout.rows)
			assert.are.equal(Charts.DEFAULT_WIDTH - Charts.LABEL_WIDTH - Charts.GAP, layout.track.width)
			layout = Charts.Layout({ { value = 1 } }, scale(1), 50, OPTS)
			assert.are.equal(0, layout.track.width)
			assert.are.equal(0, layout.rows[1].segments[1].width)
		end)
	end)

	-- With width 300, height 122 and labelWidth 34 the plot is x 40, y 4, 260 wide and 100 high:
	-- its base line is at y 104.
	local PLOT_OPTS = { labelWidth = 34 }
	local PLOT_HEIGHT = 122

	local function points(...)
		local out = {}
		for i, y in ipairs({ ... }) do
			out[i] = { x = i, y = y ~= false and y or nil, tooltip = { "p" .. i } }
		end
		return out
	end

	describe("LineLayout", function()
		it("places points across the plot and joins them with segments", function()
			local layout = Charts.LineLayout(
				{ { key = "a", color = "win", points = points(0, 5, 10) } },
				scale(10),
				WIDTH,
				PLOT_HEIGHT,
				PLOT_OPTS
			)
			assert.are.same({ x = 40, y = 4, width = 260, height = 100 }, layout.plot)
			local series = layout.series[1]
			assert.are.equal("a", series.key)
			assert.are.equal("win", series.color)
			assert.are.same({ x = 40, y = 104, tooltip = { "p1" } }, series.dots[1])
			assert.are.same({ x = 170, y = 54, tooltip = { "p2" } }, series.dots[2])
			assert.are.same({ x = 300, y = 4, tooltip = { "p3" } }, series.dots[3])
			assert.are.same({
				{ x1 = 40, y1 = 104, x2 = 170, y2 = 54 },
				{ x1 = 170, y1 = 54, x2 = 300, y2 = 4 },
			}, series.segments)
			assert.are.equal(104 + Charts.AXIS_HEIGHT, layout.height)
		end)

		it("breaks the line at a nil value", function()
			local layout =
				Charts.LineLayout({ { points = points(1, false, 3) } }, scale(4), WIDTH, PLOT_HEIGHT, PLOT_OPTS)
			assert.are.equal(2, #layout.series[1].dots)
			assert.are.same({}, layout.series[1].segments)
			layout =
				Charts.LineLayout({ { points = points(1, 2, false, 3, 4) } }, scale(4), WIDTH, PLOT_HEIGHT, PLOT_OPTS)
			assert.are.equal(4, #layout.series[1].dots)
			assert.are.equal(2, #layout.series[1].segments)
			assert.are.equal(layout.series[1].dots[3].x, layout.series[1].segments[2].x1)
		end)

		it("puts a single point in the middle, with no segment", function()
			local layout = Charts.LineLayout({ { points = points(2) } }, scale(4), WIDTH, PLOT_HEIGHT, PLOT_OPTS)
			assert.are.same({ x = 170, y = 54, tooltip = { "p1" } }, layout.series[1].dots[1])
			assert.are.same({}, layout.series[1].segments)
			assert.are.same({ { text = "", x = 170, index = 1 } }, layout.axis.x.labels)
		end)

		it("clamps values outside the scale to the plot", function()
			local layout = Charts.LineLayout({ { points = points(20, -5) } }, scale(10), WIDTH, PLOT_HEIGHT, PLOT_OPTS)
			assert.are.equal(4, layout.series[1].dots[1].y)
			assert.are.equal(104, layout.series[1].dots[2].y)
		end)

		it("uses each point's x, or its place in the list when x is missing", function()
			local layout = Charts.LineLayout(
				{ { points = { { x = 1, y = 1 }, { x = 3, y = 1 } } }, { points = { { y = 1 }, { y = 1 } } } },
				scale(1),
				WIDTH,
				PLOT_HEIGHT,
				PLOT_OPTS
			)
			assert.are.equal(300, layout.series[1].dots[2].x)
			assert.are.equal(170, layout.series[2].dots[2].x)
		end)

		it("labels the x axis at the first, middle and last position only", function()
			local labels = { "d1", "d2", "d3", "d4", "d5" }
			local layout = Charts.LineLayout(
				{ { points = points(1, 2, 3, 4, 5) } },
				scale(5),
				WIDTH,
				PLOT_HEIGHT,
				{ labelWidth = 34, labels = labels }
			)
			assert.are.same({
				{ text = "d1", x = 40, index = 1 },
				{ text = "d3", x = 170, index = 3 },
				{ text = "d5", x = 300, index = 5 },
			}, layout.axis.x.labels)
			assert.are.equal(104, layout.axis.x.y)
			layout = Charts.LineLayout(
				{ { points = { { y = 1, label = "mon" }, { y = 2, label = "tue" } } } },
				scale(2),
				WIDTH,
				PLOT_HEIGHT,
				PLOT_OPTS
			)
			assert.are.same(
				{ { text = "mon", x = 40, index = 1 }, { text = "tue", x = 300, index = 2 } },
				layout.axis.x.labels
			)
		end)

		it("labels the y axis min, mid and max, in percent for ratios", function()
			local layout = Charts.LineLayout({}, scale(1), WIDTH, PLOT_HEIGHT, { labelWidth = 34, ratio = true })
			assert.are.same({
				{ text = "0%", y = 104 },
				{ text = "50%", y = 54 },
				{ text = "100%", y = 4 },
			}, layout.axis.y)
		end)

		it("labels only the base of a collapsed axis", function()
			for _, s in ipairs({ { min = 0, max = 0 }, { min = 3, max = 1 }, "broken" }) do
				local layout = Charts.LineLayout({ { points = points(2) } }, s, WIDTH, PLOT_HEIGHT, PLOT_OPTS)
				local low = type(s) == "table" and s.min or 0
				assert.are.same({
					{ text = Charts.AxisText(low), y = 104 },
					{ text = "", y = 104 },
					{ text = "", y = 4 },
				}, layout.axis.y)
				assert.are.equal(104, layout.series[1].dots[1].y)
			end
			local columns = Charts.ColumnLayout({ { value = 1 } }, { min = 0, max = 0 }, WIDTH, PLOT_HEIGHT, {
				labelWidth = 34,
				overlay = { points = { { y = 1 } }, scale = { min = 0, max = 0 } },
			})
			assert.are.equal("", columns.axis.y[3].text)
			assert.are.equal("", columns.axis.right[2].text)
		end)

		it("paints an unknown series colour neutral and survives broken input", function()
			local layout = Charts.LineLayout({ "junk", { color = "bogus", points = points(1) } }, "broken", nil, nil)
			assert.are.equal(1, #layout.series)
			assert.are.equal("neutral", layout.series[1].color)
			-- No usable scale: every value on the base line.
			assert.are.equal(layout.plot.y + layout.plot.height, layout.series[1].dots[1].y)
			layout = Charts.LineLayout(nil, nil, nil, nil)
			assert.are.same({}, layout.series)
			assert.are.same({}, layout.axis.x.labels)
		end)
	end)

	describe("ColumnLayout", function()
		it("stacks segments from the base line up, one column per row", function()
			local layout = Charts.ColumnLayout({
				{
					label = "d1",
					segments = { { key = "win", value = 3 }, { key = "loss", value = 2 } },
					tooltip = { "d1" },
				},
				{ label = "d2", segments = { { key = "win", value = 8 }, { key = "loss", value = 8 } } },
				{ label = "d3", value = nil },
				{ label = "d4", value = 5 },
			}, scale(10), WIDTH, PLOT_HEIGHT, { labelWidth = 34, color = "win" })
			assert.are.equal(4, #layout.columns)
			local first = layout.columns[1]
			assert.are.equal(41, first.x)
			assert.are.equal(63, first.width)
			assert.are.same({ x = 40, width = 65 }, first.slot)
			assert.are.same({ "d1" }, first.tooltip)
			assert.are.same(
				{ { key = "win", y = 74, height = 30 }, { key = "loss", y = 54, height = 20 } },
				first.segments
			)
			-- A stack never runs past the plot's top.
			assert.are.same(
				{ { key = "win", y = 24, height = 80 }, { key = "loss", y = 4, height = 20 } },
				layout.columns[2].segments
			)
			assert.is_true(layout.columns[3].empty)
			assert.are.same({}, layout.columns[3].segments)
			assert.are.same({ { key = "win", y = 54, height = 50 } }, layout.columns[4].segments)
			assert.are.equal(106, layout.columns[2].x)
		end)

		it("labels the x axis with the first, middle and last column", function()
			local rows = {}
			for i = 1, 4 do
				rows[i] = { label = "d" .. i, value = i }
			end
			local layout = Charts.ColumnLayout(rows, scale(4), WIDTH, PLOT_HEIGHT, PLOT_OPTS)
			assert.are.same({
				{ text = "d1", x = 72.5, index = 1 },
				{ text = "d2", x = 137.5, index = 2 },
				{ text = "d4", x = 267.5, index = 4 },
			}, layout.axis.x.labels)
			assert.is_nil(layout.axis.right)
			assert.is_nil(layout.overlay)
		end)

		it("draws an overlay line through the column centres on its own axis", function()
			local layout = Charts.ColumnLayout({ { value = 1 }, { value = 2 } }, scale(2), WIDTH, PLOT_HEIGHT, {
				labelWidth = 34,
				overlay = { key = "honor", points = { { x = 1, y = 100 }, { x = 2, y = 200, tooltip = { "200" } } } },
			})
			-- Room for the right axis: 300 - 40 - (40 + 6) = 214, two slots of 107.
			assert.are.equal(214, layout.plot.width)
			local overlay = layout.overlay
			assert.are.equal("honor", overlay.key)
			assert.are.equal(Charts.OVERLAY_COLOR, overlay.color)
			assert.are.same({ x = 93.5, y = 54, tooltip = nil }, overlay.dots[1])
			assert.are.same({ x = 200.5, y = 4, tooltip = { "200" } }, overlay.dots[2])
			assert.are.equal(1, #overlay.segments)
			assert.are.same({ "0", "100", "200" }, {
				layout.axis.right[1].text,
				layout.axis.right[2].text,
				layout.axis.right[3].text,
			})
		end)

		it("survives no rows and broken input", function()
			local layout = Charts.ColumnLayout(nil, nil, nil, nil)
			assert.are.same({}, layout.columns)
			assert.are.same({}, layout.axis.x.labels)
			layout = Charts.ColumnLayout({ "junk", { value = 3 } }, { min = 0 }, WIDTH, PLOT_HEIGHT, PLOT_OPTS)
			assert.are.equal(1, #layout.columns)
			assert.are.equal(0, layout.columns[1].segments[1].height)
		end)
	end)

	describe("drawing", function()
		local parent

		before_each(function()
			parent = game.global("CreateFrame")("Frame", nil, game.global("UIParent"))
		end)

		-- Every shown texture of a chart frame painted with a colour key's numbers.
		local function painted(frame, key)
			local r, g, b, a = ns.ColorRGBA(key)
			local out = {}
			for _, region in ipairs(frame.regions) do
				local c = region.color
				if
					region.kind == "Texture"
					and region.shown
					and c ~= nil
					and c[1] == r
					and c[2] == g
					and c[3] == b
					and c[4] == a
				then
					out[#out + 1] = region
				end
			end
			return out
		end

		local function shownTexts(frame)
			local out = {}
			for _, region in ipairs(frame.regions) do
				if region.kind == "FontString" and region.shown and region.text ~= nil and region.text ~= "" then
					out[#out + 1] = region.text
				end
			end
			return out
		end

		local function contains(list, value)
			for _, v in ipairs(list) do
				if v == value then
					return true
				end
			end
			return false
		end

		local BARS = {
			{ label = "Warsong Gulch", value = 0.5, tooltip = { "Warsong Gulch", "Games: 4" } },
			{ label = "Arathi Basin", value = nil, tooltip = { "Arathi Basin", "Games: 0" } },
		}

		it("draws bars, labels, no data and a percent axis", function()
			local chart = Charts.Bars(parent, BARS, { width = WIDTH, ratio = true, color = "win" })
			assert.are.equal(parent, chart.frame.parent)
			assert.is_true(chart.frame.shown)
			local bars = painted(chart.frame, "win")
			assert.are.equal(1, #bars)
			assert.are.equal(chart.layout.track.width / 2, bars[1].width)
			local texts = shownTexts(chart.frame)
			for _, text in ipairs({ "Warsong Gulch", "Arathi Basin", Charts.NO_DATA, "0%", "50%", "100%" }) do
				assert.is_true(contains(texts, text), text)
			end
			-- One track per row.
			assert.are.equal(2, #painted(chart.frame, "track"))
		end)

		it("computes the axis with ChartData.Scale unless opts.scale is given", function()
			local chart = Charts.Bars(parent, { { label = "A", value = 7 } }, { width = WIDTH })
			assert.is_true(contains(shownTexts(chart.frame), "10"))
			chart:Update({ { label = "A", value = 7 } }, { width = WIDTH, scale = scale(70) })
			assert.is_true(contains(shownTexts(chart.frame), "70"))
		end)

		it("scales a stacked chart to the largest total and colours segments by key", function()
			local chart = Charts.Stacked(parent, {
				{
					label = "WSG",
					segments = {
						{ key = "win", value = 3 },
						{ key = "loss", value = 2 },
						{ key = "neutral", value = 1 },
					},
				},
				{ label = "AB", segments = { { key = "win", value = 1 }, { key = "loss", value = 0 } } },
			}, { width = WIDTH })
			-- Largest total 6 -> readable max 10.
			assert.is_true(contains(shownTexts(chart.frame), "10"))
			assert.are.equal(2, #painted(chart.frame, "win"))
			assert.are.equal(1, #painted(chart.frame, "loss"))
			assert.are.equal(1, #painted(chart.frame, "neutral"))
		end)

		it("paints an unknown segment key with the neutral colour", function()
			local chart = Charts.Stacked(parent, { { segments = { { key = "bogus", value = 1 } } } }, { width = WIDTH })
			assert.are.equal(1, #painted(chart.frame, "neutral"))
		end)

		it("shows the row's tooltip on hover and hides it on leave", function()
			local chart = Charts.Bars(parent, BARS, { width = WIDTH })
			local hit = chart.rows[1].hit
			hit.scripts.OnEnter(hit)
			assert.is_true(tooltip.shown)
			assert.are.equal(hit, tooltip.owner)
			assert.are.same({ "Warsong Gulch", "Games: 4" }, tooltip.lines)
			hit.scripts.OnLeave(hit)
			assert.is_false(tooltip.shown)
			-- The empty row has its tooltip too.
			local empty = chart.rows[2].hit
			empty.scripts.OnEnter(empty)
			assert.are.same({ "Arathi Basin", "Games: 0" }, tooltip.lines)
		end)

		it("escapes pipes in labels and tooltip lines", function()
			local chart = Charts.Bars(
				parent,
				{ { label = "A|cffB", value = 1, tooltip = { "A|r" } } },
				{ width = WIDTH }
			)
			assert.are.equal("A||cffB", chart.rows[1].label.text)
			local hit = chart.rows[1].hit
			hit.scripts.OnEnter(hit)
			assert.are.same({ "A||r" }, tooltip.lines)
		end)

		it("shows nothing on hover without a GameTooltip", function()
			game.setGlobal("GameTooltip", nil)
			local chart = Charts.Bars(parent, BARS, { width = WIDTH })
			local hit = chart.rows[1].hit
			assert.has_no.errors(function()
				hit.scripts.OnEnter(hit)
				hit.scripts.OnLeave(hit)
			end)
		end)

		it("reuses its frames and textures on Update", function()
			local chart = Charts.Bars(parent, BARS, { width = WIDTH })
			local frames, regions = #game.frames, #chart.frame.regions
			chart:Update(BARS)
			chart:Update({ BARS[1] })
			assert.are.equal(frames, #game.frames)
			assert.are.equal(regions, #chart.frame.regions)
			-- The second row is hidden, not destroyed.
			assert.is_false(chart.rows[2].hit.shown)
			assert.is_false(contains(shownTexts(chart.frame), "Arathi Basin"))
			chart:Update(BARS)
			assert.are.equal(regions, #chart.frame.regions)
			assert.is_true(contains(shownTexts(chart.frame), "Arathi Basin"))
		end)

		it("keeps the previous opts when Update gets none", function()
			local chart = Charts.Bars(parent, BARS, { width = WIDTH, ratio = true, color = "loss" })
			chart:Update({ { label = "A", value = 1 } })
			assert.are.equal(1, #painted(chart.frame, "loss"))
			assert.is_true(contains(shownTexts(chart.frame), "100%"))
		end)

		it("hides a bar whose width rounds to zero", function()
			local chart = Charts.Bars(parent, { { label = "A", value = 0 } }, { width = WIDTH, color = "win" })
			assert.are.equal(0, #painted(chart.frame, "win"))
		end)

		it("hides the track, the hover area and the axis line when the track has no width", function()
			local chart = Charts.Bars(parent, { { label = "A", value = 1 } }, { width = 50, color = "win" })
			assert.are.equal(0, #painted(chart.frame, "track"))
			assert.are.equal(0, #painted(chart.frame, "win"))
			assert.is_false(chart.rows[1].hit.shown)
			assert.is_false(chart.axis.line.shown)
			chart:Update({ { label = "A", value = 1 } }, { width = WIDTH, color = "win" })
			assert.are.equal(1, #painted(chart.frame, "track"))
			assert.are.equal(1, #painted(chart.frame, "win"))
			assert.is_true(chart.rows[1].hit.shown)
			assert.is_true(chart.axis.line.shown)
		end)

		it("hides the chart and its tooltip, and shows it again on Update", function()
			local chart = Charts.Bars(parent, BARS, { width = WIDTH })
			local hit = chart.rows[1].hit
			hit.scripts.OnEnter(hit)
			chart:Hide()
			assert.is_false(chart.frame.shown)
			assert.is_false(tooltip.shown)
			chart:Update(BARS)
			assert.is_true(chart.frame.shown)
			chart:Hide()
			chart:Show()
			assert.is_true(chart.frame.shown)
		end)

		-- Gives every frame made from here on a CreateLine, as the WoW Forever client does; the
		-- lines are regions of kind "Line" that record their end points and colour.
		local function withLines()
			local create = game.global("CreateFrame")
			game.setGlobal("CreateFrame", function(...)
				local frame = create(...)
				function frame:CreateLine()
					local line = self:CreateTexture()
					line.kind = "Line"
					line.SetStartPoint = function(region, _, _, x, y)
						region.start = { x, y }
					end
					line.SetEndPoint = function(region, _, _, x, y)
						region.finish = { x, y }
					end
					return line
				end
				return frame
			end)
		end

		local function shownLines(frame, key)
			local r, g, b = ns.ColorRGBA(key)
			local out = {}
			for _, region in ipairs(frame.regions) do
				local c = region.color
				if region.kind == "Line" and region.shown and c[1] == r and c[2] == g and c[3] == b then
					out[#out + 1] = region
				end
			end
			return out
		end

		local function shownHits(chart)
			local out = {}
			for _, hit in ipairs(chart.pools.hits) do
				if hit.shown then
					out[#out + 1] = hit
				end
			end
			return out
		end

		local SERIES = {
			{ key = "rate", color = "win", points = points(1, 2, false, 3, 4) },
		}

		it("draws a line with CreateLine segments, a dot per value and the axes", function()
			withLines()
			local chart = Charts.Line(
				parent,
				SERIES,
				{ width = WIDTH, height = PLOT_HEIGHT, labels = { "a", "b", "c", "d", "e" } }
			)
			assert.is_true(chart.frame.shown)
			local lines = shownLines(chart.frame, "win")
			assert.are.equal(2, #lines)
			assert.are.same(
				{ chart.layout.series[1].segments[1].x1, -chart.layout.series[1].segments[1].y1 },
				lines[1].start
			)
			-- Four dots, one per number.
			assert.are.equal(4, #painted(chart.frame, "win"))
			assert.are.equal(4, #shownHits(chart))
			local texts = shownTexts(chart.frame)
			for _, text in ipairs({ "0", "2.5", "5", "a", "c", "e" }) do
				assert.is_true(contains(texts, text), text)
			end
			assert.is_false(contains(texts, "b"))
		end)

		it("draws only the dots without CreateLine", function()
			local chart
			assert.has_no.errors(function()
				chart = Charts.Line(parent, SERIES, { width = WIDTH, height = PLOT_HEIGHT })
			end)
			assert.are.equal(0, #chart.pools.lines)
			assert.are.equal(4, #painted(chart.frame, "win"))
		end)

		it("shows a point's tooltip on hover and hides it on leave", function()
			local chart = Charts.Line(parent, SERIES, { width = WIDTH, height = PLOT_HEIGHT })
			local hit = shownHits(chart)[2]
			hit.scripts.OnEnter(hit)
			assert.is_true(tooltip.shown)
			assert.are.equal(hit, tooltip.owner)
			assert.are.same({ "p2" }, tooltip.lines)
			hit.scripts.OnLeave(hit)
			assert.is_false(tooltip.shown)
		end)

		it("reuses lines, dots and hover areas on Update and hides the extra ones", function()
			withLines()
			local chart = Charts.Line(parent, SERIES, { width = WIDTH, height = PLOT_HEIGHT })
			local frames, regions = #game.frames, #chart.frame.regions
			chart:Update({ { color = "win", points = points(1, 2) } })
			assert.are.equal(frames, #game.frames)
			assert.are.equal(regions, #chart.frame.regions)
			assert.are.equal(1, #shownLines(chart.frame, "win"))
			assert.are.equal(2, #painted(chart.frame, "win"))
			assert.are.equal(2, #shownHits(chart))
			assert.is_nil(chart.pools.hits[3].lines)
			chart:Update(SERIES)
			assert.are.equal(frames, #game.frames)
			assert.are.equal(regions, #chart.frame.regions)
			assert.are.equal(2, #shownLines(chart.frame, "win"))
		end)

		it("draws stacked columns coloured by key, with a tooltip per column", function()
			local chart = Charts.Columns(parent, {
				{
					label = "d1",
					segments = { { key = "win", value = 3 }, { key = "loss", value = 1 } },
					tooltip = { "d1", "3-1" },
				},
				{ label = "d2", segments = { { key = "neutral", value = 2 } }, tooltip = { "d2" } },
			}, { width = WIDTH, height = PLOT_HEIGHT })
			assert.are.equal(1, #painted(chart.frame, "win"))
			assert.are.equal(1, #painted(chart.frame, "loss"))
			assert.are.equal(1, #painted(chart.frame, "neutral"))
			-- Largest total 4 -> axis max 5.
			assert.is_true(contains(shownTexts(chart.frame), "5"))
			local hit = shownHits(chart)[1]
			hit.scripts.OnEnter(hit)
			assert.are.same({ "d1", "3-1" }, tooltip.lines)
			hit.scripts.OnLeave(hit)
			assert.is_false(tooltip.shown)
		end)

		it("draws single-value columns and an overlay line through the same line code", function()
			withLines()
			local chart = Charts.Columns(parent, { { label = "d1", value = 2 }, { label = "d2", value = 3 } }, {
				width = WIDTH,
				height = PLOT_HEIGHT,
				color = "neutral",
				overlay = { color = "win", points = { { x = 1, y = 10 }, { x = 2, y = 30, tooltip = { "30" } } } },
			})
			assert.are.equal(2, #painted(chart.frame, "neutral"))
			assert.are.equal(1, #shownLines(chart.frame, "win"))
			-- Two column areas and two dot areas.
			assert.are.equal(4, #shownHits(chart))
			local texts = shownTexts(chart.frame)
			assert.is_true(contains(texts, "50"))
			chart:Update({ { label = "d1", value = 2 } }, { width = WIDTH, height = PLOT_HEIGHT })
			assert.are.equal(0, #shownLines(chart.frame, "win"))
			assert.is_false(contains(shownTexts(chart.frame), "50"))
		end)

		it("hides a line chart and its tooltip, and shows it again", function()
			local chart = Charts.Line(parent, SERIES, { width = WIDTH, height = PLOT_HEIGHT })
			local hit = shownHits(chart)[1]
			hit.scripts.OnEnter(hit)
			chart:Hide()
			assert.is_false(chart.frame.shown)
			assert.is_false(tooltip.shown)
			chart:Show()
			assert.is_true(chart.frame.shown)
		end)

		it("creates no global", function()
			local before = {}
			for k in pairs(_G) do
				before[k] = true
			end
			Charts.Stacked(parent, {}, nil)
			Charts.Line(parent, SERIES, nil)
			Charts.Columns(parent, {}, { overlay = { points = {} } })
			for k in pairs(_G) do
				assert.is_true(before[k] == true, tostring(k))
			end
		end)
	end)
end)
