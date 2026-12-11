local helper = require("spec.helper")

-- Views/TrendsTab.lua: the pure Source and Data against Logic/Trends.lua, Logic/Form.lua and
-- Logic/ChartData.lua, then the tab in the window against stubbed frames.
describe("TrendsTab", function()
	local FILES = {
		"Core.lua",
		"Logic/Result.lua",
		"Logic/Stats.lua",
		"Logic/Trends.lua",
		"Logic/Form.lua",
		"Logic/Query.lua",
		"Logic/ChartData.lua",
		"Logic/Reputation.lua",
		"Logic/Rank.lua",
		"Logic/Session.lua",
		"Logic/Schema.lua",
		"Logic/Account.lua",
		"Game/Slash.lua",
		"Game/Debug.lua",
		"Views/Colors.lua",
		"Views/Widgets.lua",
		"Views/Menu.lua",
		"Views/Window.lua",
		"Views/Charts.lua",
		"Views/Filters.lua",
		"Views/ChartsTab.lua",
		"Views/TrendsTab.lua",
	}
	local KEY = "Tester-Realm"
	local DAY = 86400
	local game, ns, TrendsTab, Trends, Form, ChartData

	-- A fixed, DST-free clock: timestamps are read as UTC, so every day is 86400 seconds.
	local function dateOf(ts)
		return os.date("!*t", ts)
	end

	-- Days from 1970-01-01 to a civil date (proleptic Gregorian), for synthetic timestamps.
	local function daysFromCivil(y, m, d)
		if m <= 2 then
			y = y - 1
		end
		local era = math.floor(y / 400)
		local yoe = y - era * 400
		local mp = (m + 9) % 12
		local doy = math.floor((153 * mp + 2) / 5) + d - 1
		local doe = yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy
		return era * 146097 + doe - 719468
	end

	local function at(y, m, d, h)
		return daysFromCivil(y, m, d) * DAY + (h or 0) * 3600
	end

	-- Monday 2026-11-30, noon.
	local NOW = at(2026, 11, 30, 12)

	local function settings()
		return { marks = { win = 3, draw = 1, loss = 1, left = 0 }, winrateCountsDrawsAndLeaves = true }
	end

	local function match(endedAt, result, honor, map)
		return {
			map = map or "Warsong Gulch",
			startedAt = endedAt - 600,
			endedAt = endedAt,
			result = result,
			honorBefore = 100,
			honorAfter = 100 + (honor or 0),
		}
	end

	-- Two games today, one yesterday, one five days ago, one forty days ago.
	local function fixture()
		return {
			match(at(2026, 10, 21, 20), "win", 10, "Arathi Basin"),
			match(at(2026, 11, 25, 20), "loss", 20),
			match(at(2026, 11, 29, 20), "draw", 5, "Arathi Basin"),
			match(at(2026, 11, 30, 9), "win", 40),
			match(at(2026, 11, 30, 10), "win", 30),
		}
	end

	local function texts(row)
		local out = { row.label }
		for _, cell in ipairs(row.cells) do
			out[#out + 1] = cell.text
		end
		return out
	end

	before_each(function()
		game = helper.stubGame()
		game.setGlobal("UnitName", function()
			return "Tester"
		end)
		game.setGlobal("GetRealmName", function()
			return "Realm"
		end)
		game.setGlobal("time", function()
			return NOW
		end)
		game.setGlobal("date", function(_, ts)
			return os.date("!*t", ts)
		end)
	end)

	after_each(function()
		game.setGlobal("UnitName", nil)
		game.setGlobal("GetRealmName", nil)
		game.setGlobal("time", nil)
		game.setGlobal("date", nil)
		game.restore()
	end)

	local function start(db)
		game.setGlobal("BGLedgerDB", db)
		ns = helper.load(FILES)
		TrendsTab, Trends, Form, ChartData = ns.TrendsTab, ns.Trends, ns.Form, ns.ChartData
		game.fire("ADDON_LOADED", "BGLedger")
	end

	describe("load order", function()
		it("comes after every file it asserts on in BGLedger.toc", function()
			local position = {}
			local index = 0
			for entry in io.lines("BGLedger.toc") do
				if entry ~= "" and not entry:find("^#") then
					index = index + 1
					position[(entry:gsub("\\", "/"))] = index
				end
			end
			local own = assert(position["Views/TrendsTab.lua"])
			for _, dependency in ipairs({
				"Logic/Trends.lua",
				"Logic/Form.lua",
				"Logic/ChartData.lua",
				"Views/Window.lua",
				"Views/Charts.lua",
				"Views/Filters.lua",
				"Views/ChartsTab.lua",
			}) do
				assert.is_true((position[dependency] or math.huge) < own, dependency)
			end
		end)
	end)

	describe("Source", function()
		before_each(function()
			start(nil)
		end)

		it("applies the map and result filters and leaves the period out", function()
			local matches = fixture()
			local kept = TrendsTab.Source(matches, { map = "Arathi Basin", period = "today" })
			assert.are.same({ matches[1], matches[3] }, kept)
			kept = TrendsTab.Source(matches, { result = "win", period = "week" })
			assert.are.same({ matches[1], matches[4], matches[5] }, kept)
			assert.are.equal(5, #TrendsTab.Source(matches, nil))
		end)

		it("keeps every filter of the bar but the period, and leaves the state alone", function()
			local state = { map = "Arathi Basin", result = "draw", period = "today" }
			local kept = TrendsTab.Source(fixture(), state)
			assert.are.equal(1, #kept)
			assert.are.equal("draw", kept[1].result)
			assert.are.same({ map = "Arathi Basin", result = "draw", period = "today" }, state)
		end)
	end)

	describe("Data", function()
		before_each(function()
			start(nil)
		end)

		it("groups the last 7 days by day, the table newest first", function()
			local data = TrendsTab.Data(fixture(), settings(), "7days", NOW, dateOf)
			assert.is_false(data.empty)
			assert.are.equal("day", data.unit)
			assert.are.equal(7, #data.buckets)
			assert.are.equal("11-24", data.buckets[1].label)
			assert.are.equal("11-30", data.buckets[7].label)
			assert.are.same({ "Day", "Games", "W", "L", "D", "Left", "Winrate", "Honor", "Marks" }, texts(data.rows[1]))
			assert.are.same({ "11-30", "2", "2", "0", "0", "0", "100.0%", "70", "6" }, texts(data.rows[2]))
			assert.are.same({ "11-29", "1", "0", "0", "1", "0", "0.0%", "5", "1" }, texts(data.rows[3]))
			assert.are.same({ "11-25", "1", "0", "1", "0", "0", "0.0%", "20", "1" }, texts(data.rows[4]))
			assert.are.equal(4, #data.rows)
			assert.are.equal(0, data.more)
		end)

		it("takes every bucket from Trends.Buckets over Trends.PeriodRange", function()
			local matches = fixture()
			local data = TrendsTab.Data(matches, settings(), "30days", NOW, dateOf)
			local from, to, unit = Trends.PeriodRange("30days", NOW, dateOf(NOW), matches)
			assert.are.same(Trends.Buckets(matches, settings(), unit, from, to, dateOf), data.buckets)
			assert.are.equal(30, #data.buckets)
			assert.are.equal(from, data.from)
			assert.are.equal(to, data.to)
		end)

		it("falls back to the last 30 days for an unknown period", function()
			local data = TrendsTab.Data(fixture(), settings(), "year", NOW, dateOf)
			assert.are.equal("30days", data.period)
			assert.are.equal(30, #data.buckets)
		end)

		it("groups all time by week when it spans more than 60 days", function()
			local matches = fixture()
			matches[#matches + 1] = match(at(2026, 8, 3, 20), "loss", 15)
			local data = TrendsTab.Data(matches, settings(), "all", NOW, dateOf)
			assert.are.equal("week", data.unit)
			assert.are.equal("Week", data.rows[1].label)
			assert.are.equal("Week of 11-30", data.rows[2].label)
			assert.are.equal("Week of 11-23", data.rows[3].label)
			assert.are.equal("Week of 11-30", data.charts.games[#data.buckets].tooltip[1])
			assert.are.equal("11-30", data.charts.games[#data.buckets].label)
			assert.truthy(data.captions.games:find("per week", 1, true))
		end)

		it("groups all time by day when it spans 60 days or fewer", function()
			local data = TrendsTab.Data(fixture(), settings(), "all", NOW, dateOf)
			assert.are.equal("day", data.unit)
			assert.are.equal(41, #data.buckets)
			assert.are.equal("10-21", data.buckets[1].label)
		end)

		it("is empty when no match falls in the period", function()
			local data = TrendsTab.Data({ match(at(2026, 10, 1, 20), "win", 10) }, settings(), "7days", NOW, dateOf)
			assert.is_true(data.empty)
			assert.are.equal(1, #data.rows)
			assert.is_true(TrendsTab.Data({}, settings(), "7days", NOW, dateOf).empty)
		end)

		it("is empty without a readable clock", function()
			local data = TrendsTab.Data(fixture(), settings(), "7days", nil, dateOf)
			assert.is_true(data.empty)
			assert.are.same({}, data.rows)
		end)

		it("shows in the table the numbers the tooltips show", function()
			local data = TrendsTab.Data(fixture(), settings(), "7days", NOW, dateOf)
			local t = texts(data.rows[2])
			local own = data.charts.winrate[1].points[7]
			assert.are.same({
				t[1],
				"Games: " .. t[2],
				"W/L/D/Left: " .. t[3] .. "/" .. t[4] .. "/" .. t[5] .. "/" .. t[6],
				"Winrate: " .. t[7],
				"Honor: " .. t[8],
				"Marks: " .. t[9],
			}, own.tooltip)
			assert.are.same(own.tooltip, data.charts.games[7].tooltip)
			assert.are.same(own.tooltip, data.charts.honor.rows[7].tooltip)
		end)

		it("draws the per-day winrate and the rolling winrate at the end of each day", function()
			local matches = fixture()
			local data = TrendsTab.Data(matches, settings(), "7days", NOW, dateOf)
			local own, rolling = data.charts.winrate[1], data.charts.winrate[2]
			assert.are.equal("win", own.color)
			assert.are.equal("text", rolling.color)
			assert.are.equal(7, #own.points)
			assert.is_nil(own.points[1].y)
			assert.are.equal(0, own.points[2].y)
			assert.are.equal(1, own.points[7].y)

			-- The rolling winrate counts the match from before the period: the window ends
			-- on the last match of the day, and an empty day keeps the value of the day before.
			local all = Form.RollingWinrate(matches, TrendsTab.ROLLING, settings())
			assert.are.equal(all[1].winrate, rolling.points[1].y)
			assert.are.equal(all[2].winrate, rolling.points[2].y)
			assert.are.equal(all[2].winrate, rolling.points[5].y)
			assert.are.equal(all[3].winrate, rolling.points[6].y)
			assert.are.equal(all[5].winrate, rolling.points[7].y)
			assert.are.same(
				ChartData.PointTooltip("11-30", "Last 20 matches", all[5].winrate, true),
				rolling.points[7].tooltip
			)
		end)

		it("has no rolling winrate before the first match", function()
			local data = TrendsTab.Data({ match(at(2026, 11, 29, 20), "win", 10) }, settings(), "7days", NOW, dateOf)
			local rolling = data.charts.winrate[2].points
			assert.is_nil(rolling[5].y)
			assert.are.equal(1, rolling[6].y)
			assert.are.equal(1, rolling[7].y)
		end)

		it("stacks wins, losses and the rest per day", function()
			local data = TrendsTab.Data(fixture(), settings(), "7days", NOW, dateOf)
			assert.are.equal("11-30", data.charts.games[7].label)
			assert.are.same({
				{ key = "win", value = 2 },
				{ key = "loss", value = 0 },
				{ key = "neutral", value = 0 },
			}, data.charts.games[7].segments)
			assert.are.same({
				{ key = "win", value = 0 },
				{ key = "loss", value = 0 },
				{ key = "neutral", value = 1 },
			}, data.charts.games[6].segments)
		end)

		it("draws honor and marks per day with the running total over the period", function()
			local data = TrendsTab.Data(fixture(), settings(), "7days", NOW, dateOf)
			local honor = data.charts.honor
			assert.are.equal(70, honor.rows[7].value)
			assert.are.equal(0, honor.rows[1].value)
			local totals = Trends.Cumulative(data.buckets, "honor")
			for i, point in ipairs(honor.overlay.points) do
				assert.are.equal(i, point.x)
				assert.are.equal(totals[i], point.y)
			end
			assert.are.equal(95, honor.overlay.points[7].y)
			assert.are.same({ "11-30", "Honor in the period: 95" }, honor.overlay.points[7].tooltip)
			assert.are.equal(8, data.charts.marks.overlay.points[7].y)
		end)

		it("keeps at most maxRows days in the table and folds the earlier ones", function()
			local matches = {}
			for d = 1, 9 do
				matches[#matches + 1] = match(at(2026, 11, 21 + d, 20) - DAY, "win", 1)
			end
			local data = TrendsTab.Data(matches, settings(), "30days", NOW, dateOf)
			assert.are.equal(9 - TrendsTab.MAX_ROWS, data.more)
			assert.are.equal(TrendsTab.MAX_ROWS + 2, #data.rows)
			assert.are.equal("...and 2 earlier days", data.rows[#data.rows].label)
			assert.is_true(data.rows[#data.rows].fold)
			data = TrendsTab.Data(matches, settings(), "30days", NOW, dateOf, 8)
			assert.are.equal("...and 1 earlier day", data.rows[#data.rows].label)
		end)

		it("does not modify the matches", function()
			local matches = fixture()
			local before = helper.copy(matches)
			TrendsTab.Data(matches, settings(), "all", NOW, dateOf)
			assert.are.same(before, matches)
		end)
	end)

	describe("tab", function()
		local function visible(widget, out)
			out = out or {}
			for _, region in ipairs(widget.regions or {}) do
				if region.kind == "FontString" and region.text ~= nil and region.text ~= "" and region:IsVisible() then
					out[#out + 1] = region.text
				end
			end
			for _, child in ipairs(widget.children or {}) do
				visible(child, out)
			end
			return out
		end

		local function shown()
			return table.concat(visible(game.global("UIParent")), "\n")
		end

		local function store(matches)
			return { schemaVersion = 2, chars = { [KEY] = { matches = matches } } }
		end

		local function countHandles()
			local made = { line = 0, columns = 0 }
			local line, columns = ns.Charts.Line, ns.Charts.Columns
			ns.Charts.Line = function(...)
				made.line = made.line + 1
				return line(...)
			end
			ns.Charts.Columns = function(...)
				made.columns = made.columns + 1
				return columns(...)
			end
			return made
		end

		local function button(label)
			for _, frame in ipairs(game.frames) do
				if frame.kind == "Button" and frame.label ~= nil and frame.label.text == label then
					return frame
				end
			end
			return nil
		end

		local function open(matches)
			start(store(matches))
			ns.Window.Show()
			ns.Window.Select("trends")
		end

		it("registers the trends tab with the periods, the table and the winrate chart", function()
			open(fixture())
			local text = shown()
			-- Every period is offered at once, the shown one selected.
			assert.is_true(button("Last 30 days").isActive)
			assert.is_false(button("Last 7 days").isActive)
			assert.is_false(button("All time").isActive)
			assert.is_true(button("Winrate").isActive)
			assert.truthy(text:find("By day", 1, true))
			assert.truthy(text:find("Winrate over time", 1, true))
			-- The filter bar's period is not used here: the bar does not offer it.
			assert.falsy(text:find("Period:", 1, true))
			assert.truthy(text:find("Map: All", 1, true))
			assert.truthy(text:find("11-30", 1, true))
			assert.truthy(text:find("100.0%", 1, true))
			assert.truthy(text:find("Winrate per day", 1, true))
			assert.truthy(text:find("100%", 1, true))
			assert.are.same({}, game.errors)
		end)

		it("switches the period with its buttons", function()
			open(fixture())
			button("All time").scripts.OnClick()
			assert.is_true(button("All time").isActive)
			assert.is_false(button("Last 30 days").isActive)
			assert.truthy(shown():find("10-21", 1, true))
			button("Last 7 days").scripts.OnClick()
			assert.is_true(button("Last 7 days").isActive)
			assert.falsy(shown():find("10-21", 1, true))
			assert.are.same({}, game.errors)
		end)

		it("ignores the filter bar's period", function()
			open(fixture())
			ns.Window.filter.period = "today"
			ns.Window.Refresh()
			assert.truthy(shown():find("11-29", 1, true))
			assert.are.same({}, game.errors)
		end)

		it("is not hidden by the shell when the filter bar's period keeps no match", function()
			open({ match(at(2026, 11, 29, 20), "win", 10) })
			ns.Window.filter.period = "today"
			ns.Window.Refresh()
			local text = shown()
			assert.falsy(text:find(ns.Window.NO_MATCH, 1, true))
			assert.truthy(text:find("11-29", 1, true))
			assert.are.same({}, game.errors)
		end)

		it("keeps the chart shown across refreshes and when switching back to it", function()
			open(fixture())
			ns.Window.Refresh()
			ns.Window.Refresh()
			assert.truthy(shown():find("100%", 1, true))
			button("Games").scripts.OnClick()
			assert.falsy(shown():find("100%", 1, true))
			button("Winrate").scripts.OnClick()
			ns.Window.Refresh()
			assert.truthy(shown():find("100%", 1, true))
			assert.are.same({}, game.errors)
		end)

		it("says so when the period has no battleground and keeps the period buttons", function()
			open({ match(at(2026, 10, 1, 20), "win", 10) })
			local text = shown()
			assert.truthy(text:find(TrendsTab.NO_MATCH, 1, true))
			assert.truthy(text:find("Last 30 days", 1, true))
			assert.falsy(text:find("Winrate per day", 1, true))
			assert.is_false(button("Winrate"):IsVisible())
			button("All time").scripts.OnClick()
			text = shown()
			assert.falsy(text:find(TrendsTab.NO_MATCH, 1, true))
			assert.truthy(text:find("Week of 09-28", 1, true))
			assert.are.same({}, game.errors)
		end)

		it("switches chart with the buttons and reuses each handle", function()
			start(store(fixture()))
			local made = countHandles()
			ns.Window.Show()
			ns.Window.Select("trends")
			ns.Window.Refresh()
			ns.Notify("matchesChanged")
			assert.are.same({ line = 1, columns = 0 }, made)
			button("Games").scripts.OnClick()
			assert.truthy(shown():find("Games per day", 1, true))
			button("Honor").scripts.OnClick()
			button("Marks").scripts.OnClick()
			button("Winrate").scripts.OnClick()
			button("Honor").scripts.OnClick()
			assert.are.same({ line = 1, columns = 3 }, made)
			assert.truthy(shown():find("Honor per day", 1, true))
			assert.are.same({}, game.errors)
		end)

		it("hides the parts of an earlier build when the tab registers again", function()
			open(fixture())
			local before = shown()
			ns.Window.RegisterTab(
				"trends",
				TrendsTab.Build,
				TrendsTab.Refresh,
				{ ownMatches = true, filters = { "map", "result" } }
			)
			assert.are.equal(before, shown())
			assert.are.same({}, game.errors)
		end)

		it("fits the buttons, the table, the caption and the chart in the content frame", function()
			start(nil)
			local _, height = ns.Window.ContentSize()
			local tab = TrendsTab
			local used = tab.BUTTON_HEIGHT
				+ tab.GAP
				+ ns.Widgets.SECTION_HEIGHT
				+ (tab.MAX_ROWS + 2) * tab.LINE_HEIGHT
				+ tab.GAP
				+ ns.Widgets.SECTION_HEIGHT
				+ tab.LINE_HEIGHT
				+ ns.Charts.PLOT_HEIGHT
			assert.is_true(used <= height)
			local width = ns.Window.ContentSize()
			-- The two button rows share a line, the periods on the left and the charts on the right.
			assert.is_true(#tab.PERIODS * tab.PERIOD_WIDTH + #tab.VIEWS * tab.BUTTON_WIDTH + tab.GAP <= width)
			assert.is_true(tab.LABEL_WIDTH + #ns.ChartsTab.COLUMNS * tab.COLUMN_WIDTH <= width)
		end)
	end)
end)
