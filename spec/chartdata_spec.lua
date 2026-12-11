local helper = require("spec.helper")

describe("ChartData", function()
	local ChartData

	before_each(function()
		ChartData = helper.load("Logic/ChartData.lua").ChartData
	end)

	-- A Stats.ByMap row, with summary overrides.
	local function row(map, fields)
		local summary = { games = 0, wins = 0, losses = 0, draws = 0, left = 0, honor = 0, marks = 0 }
		for k, v in pairs(fields or {}) do
			summary[k] = v
		end
		return { map = map, summary = summary }
	end

	-- The fixture: Stats.ByMap order (games descending), one map with no winrate.
	local function byMap()
		return {
			row("Warsong Gulch", {
				games = 12,
				wins = 7,
				losses = 3,
				draws = 1,
				left = 1,
				winrate = 7 / 12,
				honor = 1234,
				marks = 25,
			}),
			row("Arathi Basin", { games = 3, wins = 1, losses = 2, winrate = 1 / 3, honor = 300, marks = 5 }),
			row("Alterac Valley"),
		}
	end

	describe("PerMap", function()
		it("returns winrate ratios in the byMap order", function()
			local bars = ChartData.PerMap(byMap(), "winrate")
			assert.are.equal(3, #bars)
			assert.are.equal("Warsong Gulch", bars[1].label)
			assert.are.equal(7 / 12, bars[1].value)
			assert.are.equal("Arathi Basin", bars[2].label)
			assert.are.equal(1 / 3, bars[2].value)
			assert.are.equal("Alterac Valley", bars[3].label)
		end)

		it("keeps a nil winrate nil", function()
			local bars = ChartData.PerMap(byMap(), "winrate")
			assert.is_nil(bars[3].value)
			assert.are.equal("Winrate: no data", bars[3].tooltip[4])
		end)

		it("returns honor per map", function()
			local bars = ChartData.PerMap(byMap(), "honor")
			assert.are.same({ 1234, 300, 0 }, { bars[1].value, bars[2].value, bars[3].value })
		end)

		it("returns marks per map", function()
			local bars = ChartData.PerMap(byMap(), "marks")
			assert.are.same({ 25, 5, 0 }, { bars[1].value, bars[2].value, bars[3].value })
		end)

		it("treats infinite values as not drawable", function()
			local data = {
				row(
					"Warsong Gulch",
					{ games = 1, wins = 1, winrate = math.huge, honor = math.huge, marks = -math.huge }
				),
			}
			assert.is_nil(ChartData.PerMap(data, "winrate")[1].value)
			assert.are.equal(0, ChartData.PerMap(data, "honor")[1].value)
			assert.are.equal(0, ChartData.PerMap(data, "marks")[1].value)
			local lines = ChartData.PerMap(data, "honor")[1].tooltip
			assert.are.equal("Winrate: no data", lines[4])
			assert.are.equal("Honor: 0", lines[5])
			assert.are.equal("Marks: 0", lines[6])
		end)

		it("returns an empty array for an unknown metric", function()
			assert.are.same({}, ChartData.PerMap(byMap(), "games"))
			assert.are.same({}, ChartData.PerMap(byMap(), nil))
		end)

		it("returns an empty array for no data", function()
			assert.are.same({}, ChartData.PerMap({}, "honor"))
			assert.are.same({}, ChartData.PerMap(nil, "honor"))
		end)

		it("skips malformed rows and stays dense", function()
			local bars = ChartData.PerMap({ "junk", row("Warsong Gulch", { honor = 5 }), { map = 1 } }, "honor")
			assert.are.equal(1, #bars)
			assert.are.equal("Warsong Gulch", bars[1].label)
		end)

		it("does not modify its input", function()
			local input = byMap()
			local before = helper.copy(input)
			ChartData.PerMap(input, "winrate")
			ChartData.StackedWL(input)
			assert.are.same(before, input)
		end)
	end)

	it("charts the honor Stats.MatchHonor gives each match (D11)", function()
		local ns = helper.load({ "Logic/Result.lua", "Logic/Stats.lua", "Logic/ChartData.lua" })
		local credited = { map = "Arathi Basin", result = "win", honorBefore = 0, honorAfter = 480 }
		credited.score = { killingBlows = 1, honorableKills = 2, deaths = 3, honorGained = 400 }
		local noCurrency = { map = "Arathi Basin", result = "loss" }
		noCurrency.score = { killingBlows = 1, honorableKills = 2, deaths = 3, honorGained = 300 }
		local bars = ns.ChartData.PerMap(ns.Stats.ByMap({ credited, noCurrency }, {}), "honor")
		assert.are.equal(780, bars[1].value)
		assert.are.equal("Honor: 780", bars[1].tooltip[5])
	end)

	describe("tooltip", function()
		it("carries the exact numbers as plain strings", function()
			local bars = ChartData.PerMap(byMap(), "honor")
			assert.are.same({
				"Warsong Gulch",
				"Games: 12",
				"W/L/D/Left: 7/3/1/1",
				"Winrate: 58.3%",
				"Honor: 1234",
				"Marks: 25",
			}, bars[1].tooltip)
			assert.are.equal("Winrate: 33.3%", bars[2].tooltip[4])
		end)

		it("shows whole and zero winrates with one decimal", function()
			local bars = ChartData.PerMap({
				row("A", { games = 1, wins = 1, winrate = 1 }),
				row("B", { games = 1, losses = 1, winrate = 0 }),
			}, "winrate")
			assert.are.equal("Winrate: 100.0%", bars[1].tooltip[4])
			assert.are.equal("Winrate: 0.0%", bars[2].tooltip[4])
		end)

		it("is the same for every chart of a map", function()
			local data = byMap()
			assert.are.same(ChartData.PerMap(data, "winrate")[1].tooltip, ChartData.StackedWL(data)[1].tooltip)
		end)
	end)

	describe("StackedWL", function()
		it("splits each map into win, loss and neutral segments", function()
			local bars = ChartData.StackedWL(byMap())
			assert.are.equal(3, #bars)
			assert.are.equal("Warsong Gulch", bars[1].label)
			assert.are.same({
				{ key = "win", value = 7 },
				{ key = "loss", value = 3 },
				{ key = "neutral", value = 2 },
			}, bars[1].segments)
			assert.are.equal("Games: 12", bars[1].tooltip[2])
		end)

		it("has segments that sum to the games of each map", function()
			local data = byMap()
			for i, bar in ipairs(ChartData.StackedWL(data)) do
				local sum = 0
				for _, segment in ipairs(bar.segments) do
					sum = sum + segment.value
				end
				assert.are.equal(data[i].summary.games, sum)
			end
		end)

		it("draws the counts the tooltip shows when they disagree with games", function()
			local bars = ChartData.StackedWL({
				row("Warsong Gulch", { games = 12, wins = 2, losses = 1, draws = "x", left = 0 / 0 }),
				{ map = "Arathi Basin", summary = { games = 4 } },
			})
			assert.are.same({
				{ key = "win", value = 2 },
				{ key = "loss", value = 1 },
				{ key = "neutral", value = 0 },
			}, bars[1].segments)
			assert.are.equal("W/L/D/Left: 2/1/0/0", bars[1].tooltip[3])
			assert.are.same({
				{ key = "win", value = 0 },
				{ key = "loss", value = 0 },
				{ key = "neutral", value = 0 },
			}, bars[2].segments)
			assert.are.equal("W/L/D/Left: 0/0/0/0", bars[2].tooltip[3])
		end)

		it("returns an empty array for no data", function()
			assert.are.same({}, ChartData.StackedWL({}))
			assert.are.same({}, ChartData.StackedWL(nil))
		end)
	end)

	describe("Scale", function()
		local function maxOf(values, opts)
			return ChartData.Scale(values, opts).max
		end

		it("rounds the largest value up to 1, 2 or 5 times a power of ten", function()
			assert.are.equal(1, maxOf({ 0 }))
			assert.are.equal(1, maxOf({ 1 }))
			assert.are.equal(10, maxOf({ 7 }))
			assert.are.equal(20, maxOf({ 13 }))
			assert.are.equal(100, maxOf({ 99 }))
			assert.are.equal(500, maxOf({ 250 }))
			assert.are.equal(2, maxOf({ 2 }))
			assert.are.equal(1000, maxOf({ 1000 }))
			assert.are.equal(2000, maxOf({ 1001 }))
		end)

		it("returns min 0 and mid half of max", function()
			assert.are.same({ min = 0, max = 20, mid = 10 }, ChartData.Scale({ 3, 13, 7 }))
		end)

		it("is at least 1 for small values", function()
			assert.are.same({ min = 0, max = 1, mid = 0.5 }, ChartData.Scale({ 0.25, 0 }))
			assert.are.same({ min = 0, max = 1, mid = 0.5 }, ChartData.Scale({ -5 }))
		end)

		it("fixes max at 1 for ratios", function()
			assert.are.same({ min = 0, max = 1, mid = 0.5 }, ChartData.Scale({ 0.4, 0.9 }, { ratio = true }))
			assert.are.same({ min = 0, max = 1, mid = 0.5 }, ChartData.Scale({ 250 }, { ratio = true }))
		end)

		it("ignores nil values, holes included", function()
			assert.are.equal(20, maxOf({ nil, 13, nil, 7 }))
			assert.are.equal(10, maxOf({ [1] = 3, [4] = 7 }))
		end)

		it("ignores values that are not finite numbers", function()
			assert.are.equal(10, maxOf({ 7, "99", 0 / 0, math.huge, -math.huge }))
		end)

		it("gives the unit axis for all-nil or no input", function()
			local unit = { min = 0, max = 1, mid = 0.5 }
			assert.are.same(unit, ChartData.Scale({ nil, nil }))
			assert.are.same(unit, ChartData.Scale({}))
			assert.are.same(unit, ChartData.Scale(nil))
		end)

		it("scales the winrate series of PerMap", function()
			local values = {}
			for i, bar in ipairs(ChartData.PerMap(byMap(), "winrate")) do
				values[i] = bar.value
			end
			assert.are.same({ min = 0, max = 1, mid = 0.5 }, ChartData.Scale(values, { ratio = true }))
		end)
	end)

	describe("PointTooltip", function()
		it("titles the point and shows its value", function()
			assert.are.same(
				{ "11-30", "Honor in the period: 1234" },
				ChartData.PointTooltip("11-30", "Honor in the period", 1234)
			)
			assert.are.same({ "11-30", "Marks: 2.5" }, ChartData.PointTooltip("11-30", "Marks", 2.5))
		end)

		it("shows a ratio as a percentage", function()
			assert.are.same({ "11-30", "Last 20: 55.0%" }, ChartData.PointTooltip("11-30", "Last 20", 0.55, true))
		end)

		it("reads no data for a value that is not a finite number", function()
			assert.are.same({ "11-30", "Last 20: no data" }, ChartData.PointTooltip("11-30", "Last 20", nil, true))
			assert.are.same({ "11-30", "Honor: no data" }, ChartData.PointTooltip("11-30", "Honor", 0 / 0))
			assert.are.same({ "11-30", "Honor: no data" }, ChartData.PointTooltip("11-30", "Honor", math.huge))
		end)
	end)

	describe("RankPerMap", function()
		local rows = {
			{ map = "Arathi Basin", matches = 3, capped = 1, counted = 2, points = 600, perMatch = 300, perHour = 900 },
			{ map = "Warsong Gulch", matches = 1, capped = 0, counted = 1, points = 50, perMatch = 50 },
		}

		it("draws one bar per map with the rank points per hour and the numbers on hover", function()
			local bars = ChartData.RankPerMap(rows)
			assert.are.equal(2, #bars)
			assert.are.same({
				label = "Arathi Basin",
				value = 900,
				tooltip = {
					"Arathi Basin",
					"Matches counted: 2 (1 at the week's cap left out)",
					"Rank points: 600",
					"Per match: 300",
					"Per hour: 900",
				},
			}, bars[1])
			assert.is_nil(bars[2].value)
			assert.are.equal("Per hour: -", bars[2].tooltip[5])
			assert.are.equal("Matches counted: 1", bars[2].tooltip[2])
			-- A row without the counts reads zero, never raises.
			assert.are.equal("Matches counted: 0", ChartData.RankPerMap({ { map = "x" } })[1].tooltip[2])
		end)

		it("skips malformed rows", function()
			assert.are.same({}, ChartData.RankPerMap({ "x", { map = 5 } }))
			assert.are.same({}, ChartData.RankPerMap(nil))
		end)
	end)

	describe("RankProgress", function()
		local progress = {
			{ at = 1000, map = "Arathi Basin", total = 8350, level = 6, cap = 16600, points = 190, levelUp = false },
			{ at = 2000, map = "Warsong Gulch", total = 8450, level = 7, points = 100, levelUp = true },
		}

		it("gives the total line and the week's cap line, labelled by date", function()
			local series = ChartData.RankProgress(progress, function(ts)
				return { year = 2026, month = 12, day = ts / 1000 }
			end)
			assert.are.equal("rankTotal", series[1].key)
			assert.are.equal("accent", series[1].color)
			assert.are.same({
				x = 1,
				y = 8350,
				label = "12-01",
				tooltip = {
					"12-01 Arathi Basin",
					"Total rank points: 8350",
					"This match: +190",
					"Rank 6",
					"Week's cap: 16600",
				},
			}, series[1].points[1])
			assert.are.equal("Rank 7 (rank up)", series[1].points[2].tooltip[4])
			assert.are.equal("rankCap", series[2].key)
			assert.are.equal(16600, series[2].points[1].y)
			assert.is_nil(series[2].points[2].y)
			assert.are.same({ "12-02 Warsong Gulch", "Week's cap: no data" }, series[2].points[2].tooltip)
		end)

		it("numbers the points without a calendar", function()
			local series = ChartData.RankProgress(progress)
			assert.are.equal("1", series[1].points[1].label)
			assert.are.equal("2 Warsong Gulch", series[1].points[2].tooltip[1])
			assert.are.same({}, ChartData.RankProgress(nil)[1].points)
		end)
	end)
end)
