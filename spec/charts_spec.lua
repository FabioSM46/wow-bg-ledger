local helper = require("spec.helper")

-- Views/Charts.lua: the pure geometry, then the drawing against stubbed frames.
describe("Charts", function()
	local FILES = {
		"Core.lua",
		"Logic/Result.lua",
		"Logic/Stats.lua",
		"Logic/ChartData.lua",
		"Logic/Session.lua",
		"Logic/Schema.lua",
		"Game/Slash.lua",
		"Views/Colors.lua",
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

		it("creates no global", function()
			local before = {}
			for k in pairs(_G) do
				before[k] = true
			end
			Charts.Stacked(parent, {}, nil)
			for k in pairs(_G) do
				assert.is_true(before[k] == true, tostring(k))
			end
		end)
	end)
end)
