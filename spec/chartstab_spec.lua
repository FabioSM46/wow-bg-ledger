local helper = require("spec.helper")

-- Views/ChartsTab.lua: the pure Data against Stats.ByMap and Logic/ChartData.lua, then the
-- tab in the window against stubbed frames.
describe("ChartsTab", function()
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
		"Game/Debug.lua",
		"Views/Colors.lua",
		"Views/Widgets.lua",
		"Views/Menu.lua",
		"Views/Window.lua",
		"Views/Charts.lua",
		"Views/ChartsTab.lua",
	}
	local KEY = "Tester-Realm"
	local NOW = 1000000
	local game, ns, ChartsTab, Stats, ChartData

	local function settings()
		return { marks = { win = 3, draw = 1, loss = 1, left = 0 }, winrateCountsDrawsAndLeaves = true }
	end

	local function match(map, result, honor)
		return {
			map = map,
			startedAt = NOW - 600,
			endedAt = NOW,
			result = result,
			honorBefore = 100,
			honorAfter = 100 + (honor or 0),
		}
	end

	local function fixture()
		return {
			match("Warsong Gulch", "win", 50),
			match("Warsong Gulch", "loss", 20),
			match("Arathi Basin", "draw", 0),
			match("Arathi Basin", "left", 0),
			match("Warsong Gulch", "win", 30),
		}
	end

	-- n maps, map i with n - i + 1 games, so Stats.ByMap keeps them in the order 1..n.
	local function manyMaps(n)
		local matches = {}
		for i = 1, n do
			for _ = 1, n - i + 1 do
				matches[#matches + 1] = match(string.format("Map %02d", i), "win", 10)
			end
		end
		return matches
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
	end)

	after_each(function()
		game.setGlobal("UnitName", nil)
		game.setGlobal("GetRealmName", nil)
		game.setGlobal("time", nil)
		game.restore()
	end)

	local function start(db)
		game.setGlobal("BGLedgerDB", db)
		ns = helper.load(FILES)
		ChartsTab, Stats, ChartData = ns.ChartsTab, ns.Stats, ns.ChartData
		game.fire("ADDON_LOADED", "BGLedger")
	end

	describe("Data", function()
		before_each(function()
			start(nil)
		end)

		it("draws the table from Stats.ByMap", function()
			local data = ChartsTab.Data(Stats.ByMap(fixture(), settings()))
			assert.is_false(data.empty)
			assert.are.equal(0, data.more)
			assert.are.equal(3, #data.rows)
			assert.are.same({ "Map", "Games", "W", "L", "D", "Left", "Winrate", "Honor", "Marks" }, texts(data.rows[1]))
			assert.is_true(data.rows[1].header)
			assert.are.same({ "Warsong Gulch", "3", "2", "1", "0", "0", "66.7%", "100", "7" }, texts(data.rows[2]))
			assert.are.same({ "Arathi Basin", "2", "0", "0", "1", "1", "0.0%", "0", "1" }, texts(data.rows[3]))
		end)

		it("colours only the result counts", function()
			local data = ChartsTab.Data(Stats.ByMap(fixture(), settings()))
			local colors = {}
			for i, cell in ipairs(data.rows[2].cells) do
				colors[i] = cell.color
			end
			assert.are.same({ "text", "win", "loss", "neutral", "neutral", "text", "text", "text" }, colors)
		end)

		it("takes every chart row from Logic/ChartData.lua", function()
			local byMap = Stats.ByMap(fixture(), settings())
			local data = ChartsTab.Data(byMap)
			assert.are.same(ChartData.PerMap(byMap, "winrate"), data.charts.winrate)
			assert.are.same(ChartData.StackedWL(byMap), data.charts.wl)
			assert.are.same(ChartData.PerMap(byMap, "honor"), data.charts.honor)
			assert.are.same(ChartData.PerMap(byMap, "marks"), data.charts.marks)
		end)

		it("shows in the table the numbers the tooltips show", function()
			local data = ChartsTab.Data(Stats.ByMap(fixture(), settings()))
			for i, bar in ipairs(data.charts.winrate) do
				local t = texts(data.rows[i + 1])
				assert.are.same({
					t[1],
					"Games: " .. t[2],
					"W/L/D/Left: " .. t[3] .. "/" .. t[4] .. "/" .. t[5] .. "/" .. t[6],
					"Winrate: " .. t[7],
					"Honor: " .. t[8],
					"Marks: " .. t[9],
				}, bar.tooltip)
			end
		end)

		it("charts at most MAX_MAPS maps in the ByMap order and folds the rest", function()
			local byMap = Stats.ByMap(manyMaps(10), settings())
			local data = ChartsTab.Data(byMap)
			assert.are.equal(8, #data.maps)
			assert.are.equal(2, data.more)
			for i = 1, 8 do
				assert.are.equal(byMap[i].map, data.maps[i].map)
				assert.are.equal(byMap[i].map, data.charts.winrate[i].label)
				assert.are.equal(byMap[i].map, data.charts.wl[i].label)
			end
			assert.are.equal(8, #data.charts.honor)
			assert.are.equal(8, #data.charts.marks)
			assert.are.equal(10, #data.rows)
			assert.are.equal("...and 2 more maps", data.rows[10].label)
			assert.is_true(data.rows[10].fold)

			data = ChartsTab.Data(Stats.ByMap(manyMaps(9), settings()))
			assert.are.equal("...and 1 more map", data.rows[10].label)

			data = ChartsTab.Data(Stats.ByMap(manyMaps(8), settings()))
			assert.are.equal(0, data.more)
			assert.are.equal(9, #data.rows)
			assert.is_nil(data.rows[9].fold)
		end)

		it("is empty when no match has a map and a result", function()
			local data = ChartsTab.Data(Stats.ByMap({ { result = "win" }, { map = "Warsong Gulch" } }, settings()))
			assert.is_true(data.empty)
			assert.are.same({}, data.charts.winrate)
			assert.are.equal(1, #data.rows)
			assert.is_true(ChartsTab.Data(nil).empty)
		end)

		it("shows - for a winrate that cannot be computed", function()
			local rules = settings()
			rules.winrateCountsDrawsAndLeaves = false
			local data = ChartsTab.Data(Stats.ByMap({ match("Arathi Basin", "draw", 0) }, rules))
			assert.are.equal("-", data.rows[2].cells[6].text)
			assert.is_nil(data.charts.winrate[1].value)
		end)

		it("escapes a pipe in a map name", function()
			local data = ChartsTab.Data(Stats.ByMap({ match("A|cffB", "win", 0) }, settings()))
			assert.are.equal("A||cffB", data.rows[2].label)
		end)

		it("does not modify byMap", function()
			local byMap = Stats.ByMap(manyMaps(10), settings())
			local before = helper.copy(byMap)
			ChartsTab.Data(byMap)
			assert.are.same(before, byMap)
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

		-- Counts the handles the toolkit makes, without changing what it draws.
		local function countHandles()
			local made = { bars = 0, stacked = 0 }
			local bars, stacked = ns.Charts.Bars, ns.Charts.Stacked
			ns.Charts.Bars = function(...)
				made.bars = made.bars + 1
				return bars(...)
			end
			ns.Charts.Stacked = function(...)
				made.stacked = made.stacked + 1
				return stacked(...)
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
			ns.Window.Select("charts")
		end

		it("registers the charts tab and draws the table and the winrate chart", function()
			open(fixture())
			local text = shown()
			assert.truthy(text:find("Warsong Gulch", 1, true))
			assert.truthy(text:find("66.7%", 1, true))
			assert.truthy(text:find("Winrate", 1, true))
			-- The ratio axis of the winrate chart.
			assert.truthy(text:find("100%", 1, true))
			assert.are.same({}, game.errors)
		end)

		it("reuses the chart handle on every refresh", function()
			start(store(fixture()))
			local made = countHandles()
			ns.Window.Show()
			ns.Window.Select("charts")
			ns.Window.Refresh()
			ns.Notify("matchesChanged")
			assert.are.same({ bars = 1, stacked = 0 }, made)
			assert.are.same({}, game.errors)
		end)

		it("switches chart with the buttons, one chart shown at a time", function()
			start(store(fixture()))
			local made = countHandles()
			ns.Window.Show()
			ns.Window.Select("charts")
			button("Wins / Losses").scripts.OnClick()
			assert.are.same({ bars = 1, stacked = 1 }, made)
			local text = shown()
			-- The W/L axis tops at 5 (3 games, rounded to a readable step); no percent axis.
			assert.falsy(text:find("100%", 1, true))
			button("Winrate").scripts.OnClick()
			button("Wins / Losses").scripts.OnClick()
			assert.are.same({ bars = 1, stacked = 1 }, made)
			button("Honor").scripts.OnClick()
			button("Marks").scripts.OnClick()
			assert.are.same({ bars = 3, stacked = 1 }, made)
			assert.are.same({}, game.errors)
		end)

		it("hides the parts of an earlier build when the tab registers again", function()
			open(fixture())
			local before = shown()
			ns.Window.RegisterTab("charts", ns.ChartsTab.Build, ns.ChartsTab.Refresh)
			assert.are.equal(before, shown())
			assert.are.same({}, game.errors)
		end)

		it("redraws with fewer maps after a filter and hides the lines left over", function()
			open(manyMaps(10))
			local text = shown()
			assert.truthy(text:find("Map 08", 1, true))
			assert.falsy(text:find("Map 09", 1, true))
			assert.truthy(text:find("...and 2 more maps", 1, true))
			ns.Window.SetMatchFilter(function(list)
				return { list[#list] }
			end)
			text = shown()
			assert.truthy(text:find("Map 10", 1, true))
			assert.falsy(text:find("Map 01", 1, true))
			assert.falsy(text:find("more map", 1, true))
			assert.are.same({}, game.errors)
		end)

		it("shows the sentence when no filtered match has a map and a result", function()
			open({ { result = "win", startedAt = NOW, endedAt = NOW } })
			local text = shown()
			assert.truthy(text:find(ns.ChartsTab.NO_MAP, 1, true))
			assert.falsy(text:find("Winrate", 1, true))
			assert.are.same({}, game.errors)
		end)

		it("fits the table, the buttons and the chart in the content frame", function()
			start(nil)
			-- Views/Filters.lua is not loaded here: leave room for its bar as the game does.
			local _, height = ns.Window.ContentSize()
			height = height - ns.Window.FILTER_HEIGHT
			local tab = ns.ChartsTab
			local tableHeight = (tab.MAX_MAPS + 2) * tab.LINE_HEIGHT
			local chartHeight = tab.MAX_MAPS * (tab.CHART_ROW_HEIGHT + tab.CHART_ROW_GAP) + ns.Charts.AXIS_HEIGHT
			assert.is_true(tableHeight + 2 * tab.GAP + tab.BUTTON_HEIGHT + chartHeight <= height)
		end)
	end)
end)
