local helper = require("spec.helper")

-- Views/Filters.lua: the pure cycling and query helpers, then the bar against stubbed frames.
describe("Filters", function()
	local FILES = {
		"Core.lua",
		"Logic/Result.lua",
		"Logic/Stats.lua",
		"Logic/TurnInStats.lua",
		"Logic/Query.lua",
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
		"Views/Filters.lua",
		"Views/Chat.lua",
	}
	local KEY = "Tester-Realm"
	local DAY = 86400
	-- Wednesday 2026-11-25 12:00 UTC (the stubbed date() reports this as the local time).
	local NOW = 1795608000
	local NOW_TABLE = { year = 2026, month = 11, day = 25, hour = 12, min = 0, sec = 0, wday = 4 }
	local game, ns, Window, Filters

	local function match(map, result, endedAt)
		return {
			map = map,
			result = result,
			startedAt = endedAt - 600,
			endedAt = endedAt,
			honorBefore = 0,
			honorAfter = 10,
		}
	end

	local function start(matches)
		-- The History tab is the saved one: it follows every filter.
		game.setGlobal("BGLedgerDB", {
			schemaVersion = 2,
			chars = { [KEY] = { matches = matches or {} } },
			settings = { window = { point = "CENTER", relativePoint = "CENTER", x = 0, y = 0, tab = "history" } },
		})
		ns = helper.load(FILES)
		Window, Filters = ns.Window, ns.Filters
		game.fire("ADDON_LOADED", "BGLedger")
	end

	local function maps(list)
		local out = {}
		for i, m in ipairs(list) do
			out[i] = m.map .. "/" .. m.result
		end
		return out
	end

	local function click(kind)
		local button = kind == "reset" and Filters.ui.reset or Filters.ui.buttons[kind]
		button.scripts.OnClick(button, "LeftButton")
	end

	-- The visible lines of the open list of choices, in order: { text = line }.
	local function menuLines()
		local lines = {}
		for _, frame in ipairs(game.frames) do
			if frame.kind == "Button" and frame.mark ~= nil and frame:IsVisible() then
				lines[#lines + 1] = frame
			end
		end
		return lines
	end

	-- Opens a filter's list and clicks the line that reads text.
	local function pick(kind, text)
		click(kind)
		for _, line in ipairs(menuLines()) do
			if line.label.text == text then
				line.scripts.OnClick(line, "LeftButton")
				return
			end
		end
		error("no choice " .. text .. " in the " .. kind .. " list")
	end

	local function label(kind)
		return Filters.ui.buttons[kind].label.text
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
		game.setGlobal("date", function(format)
			assert.are.equal("*t", format)
			return helper.copy(NOW_TABLE)
		end)
	end)

	after_each(function()
		game.setGlobal("UnitName", nil)
		game.setGlobal("GetRealmName", nil)
		game.setGlobal("time", nil)
		game.setGlobal("date", nil)
		game.restore()
	end)

	describe("pure helpers", function()
		before_each(function()
			start({})
		end)

		it("lists the lines of a filter's list, the current choice checked", function()
			local list = { match("A|B", "win", NOW), match("Arathi Basin", "loss", NOW) }
			assert.are.same({
				{ value = Filters.ALL, text = "All", color = "text", checked = false },
				{ value = "Arathi Basin", text = "Arathi Basin", color = "text", checked = false },
				{ value = "A|B", text = "A||B", color = "text", checked = true },
			}, Filters.Items("map", list, { map = "A|B" }))
			local results = Filters.Items("result", list, {})
			assert.are.same({ value = Filters.ALL, text = "All", color = "text", checked = true }, results[1])
			assert.are.same({ value = "win", text = "Win", color = "win", checked = false }, results[2])
			assert.are.same({ value = "loss", text = "Loss", color = "loss", checked = false }, results[3])
			local periods = Filters.Items("period", list, { period = "week" })
			assert.are.same({ value = "all", text = "All time", color = "text", checked = false }, periods[1])
			assert.are.same({ value = "week", text = "This week", color = "text", checked = true }, periods[3])
		end)

		it("tells a filter that keeps only some matches from one on All", function()
			assert.is_false(Filters.Active({ period = "all" }))
			assert.is_false(Filters.Active(nil))
			assert.is_true(Filters.Active({ map = "A", period = "all" }))
			assert.is_true(Filters.Active({ map = "A", period = "all" }, "map"))
			assert.is_false(Filters.Active({ map = "A", period = "all" }, "result"))
			assert.is_true(Filters.Active({ period = "today" }, "period"))
			assert.is_true(Filters.Active({ result = "win" }))
		end)

		it("counts the matches shown out of those recorded", function()
			assert.are.equal("40 matches", Filters.CountText(40, 40))
			assert.are.equal("1 match", Filters.CountText(1, 1))
			assert.are.equal("12 of 40 matches", Filters.CountText(12, 40))
			assert.are.equal("0 of 1 matches", Filters.CountText(0, 1))
			assert.are.equal("0 matches", Filters.CountText(nil, nil))
		end)

		it("lists the choices of each filter, All first", function()
			local list = { match("Warsong Gulch", "win", NOW), match("Arathi Basin", "loss", NOW) }
			assert.are.same({ Filters.ALL, "Arathi Basin", "Warsong Gulch" }, Filters.Options("map", list))
			assert.are.same({ Filters.ALL, "win", "loss", "draw", "left" }, Filters.Options("result", list))
			assert.are.same({ "all", "today", "week", "30days" }, Filters.Options("period", list))
			assert.are.same({ Filters.ALL }, Filters.Options("map", {}))
		end)

		it("offers exactly the period presets of Logic/Query.lua", function()
			local mine, theirs = {}, {}
			for _, p in ipairs(Filters.PERIODS) do
				mine[p] = true
			end
			for _, p in ipairs(ns.Query.PERIODS) do
				theirs[p] = true
			end
			assert.are.same(theirs, mine)
		end)

		it("labels each choice, colouring the result by its state", function()
			assert.are.same({ "Map: All", "text" }, { Filters.Label("map", Filters.ALL) })
			assert.are.same({ "Map: A||B", "text" }, { Filters.Label("map", "A|B") })
			assert.are.same({ "Result: Win", "win" }, { Filters.Label("result", "win") })
			assert.are.same({ "Result: Loss", "loss" }, { Filters.Label("result", "loss") })
			assert.are.same({ "Result: Draw", "neutral" }, { Filters.Label("result", "draw") })
			assert.are.same({ "Result: Left", "neutral" }, { Filters.Label("result", "left") })
			assert.are.same({ "Period: All time", "text" }, { Filters.Label("period", "all") })
			assert.are.equal("Period: Today", (Filters.Label("period", "today")))
			assert.are.equal("Period: This week", (Filters.Label("period", "week")))
			assert.are.equal("Period: Last 30 days", (Filters.Label("period", "30days")))
		end)

		it("turns the state into a Query.Apply filter with the period bounds", function()
			assert.are.same({}, Filters.QueryFilter({ period = "all" }, NOW, NOW_TABLE))
			assert.are.same({}, Filters.QueryFilter(nil, NOW, NOW_TABLE))
			local from = ns.Query.PeriodRange("30days", NOW, NOW_TABLE)
			assert.are.same(
				{ map = "Warsong Gulch", result = "win", from = from },
				Filters.QueryFilter({ map = "Warsong Gulch", result = "win", period = "30days" }, NOW, NOW_TABLE)
			)
			local today = ns.Query.PeriodRange("today", NOW, NOW_TABLE)
			assert.are.equal(today, Filters.QueryFilter({ period = "today" }, NOW, NOW_TABLE).from)
			-- Without a clock a period has no bound.
			assert.is_nil(Filters.QueryFilter({ period = "today" }, nil, nil).from)
		end)

		it("puts a vanished map, an unknown result or period back to All", function()
			local list = { match("Warsong Gulch", "win", NOW) }
			local state = { map = "Warsong Gulch", result = "win", period = "week" }
			assert.is_false(Filters.Validate(state, list))
			assert.are.same({ map = "Warsong Gulch", result = "win", period = "week" }, state)

			state = { map = "Gone", result = "bogus", period = "year" }
			assert.is_true(Filters.Validate(state, list))
			assert.are.same({ period = "all" }, state)
		end)

		it("resets every filter", function()
			local state = { map = "A", result = "loss", period = "today" }
			Filters.Reset(state)
			assert.are.same({ period = "all" }, state)
		end)
	end)

	describe("bar", function()
		local list

		before_each(function()
			list = {
				match("Warsong Gulch", "win", NOW - 100),
				match("Arathi Basin", "loss", NOW - 2 * DAY),
				match("Warsong Gulch", "loss", NOW - 40 * DAY),
				match("Alterac Valley", "draw", NOW - 200),
			}
		end)

		it("starts at All, in memory only", function()
			start(list)
			assert.are.same({ period = "all" }, Window.filter)
			assert.are.equal(4, #Window.GetFilteredMatches())
			assert.is_nil(game.global("BGLedgerDB").settings and game.global("BGLedgerDB").settings.filter)
		end)

		it("opens the list of a filter, picks a choice and filters every tab", function()
			start(list)
			local seen
			Window.RegisterTab("history", nil, function(_, ctx)
				seen = ctx.filtered
			end)
			Window.Show()
			assert.are.equal("Map: All", label("map"))
			assert.are.equal("Result: All", label("result"))
			assert.are.equal("Period: All time", label("period"))
			assert.are.equal(4, #seen)
			assert.are.equal(0, #menuLines())

			-- A click opens the list, every choice visible at once and the current one marked.
			click("map")
			local lines = menuLines()
			assert.are.equal(4, #lines)
			assert.are.equal("All", lines[1].label.text)
			assert.is_true(lines[1].mark:IsShown())
			assert.is_false(lines[2].mark:IsShown())
			assert.are.equal(Filters.ui.buttons.map, ns.Menu.Owner())
			-- A second click on the same filter closes it without changing anything.
			click("map")
			assert.are.equal(0, #menuLines())
			assert.are.equal("Map: All", label("map"))

			pick("map", "Alterac Valley")
			assert.are.equal(0, #menuLines())
			assert.are.equal("Map: Alterac Valley", label("map"))
			assert.are.same({ "Alterac Valley/draw" }, maps(seen))
			pick("map", "Warsong Gulch")
			assert.are.same({ "Warsong Gulch/win", "Warsong Gulch/loss" }, maps(seen))
			click("map")
			assert.is_true(menuLines()[4].mark:IsShown())
			click("map")

			pick("result", "Loss")
			assert.are.equal("Result: Loss", label("result"))
			assert.are.same({ "Warsong Gulch/loss" }, maps(seen))
			pick("result", "Win")
			assert.are.same({ "Warsong Gulch/win" }, maps(seen))

			pick("map", "All")
			pick("result", "All")
			assert.are.equal("Result: All", label("result"))
			pick("period", "Today")
			assert.are.equal("Period: Today", label("period"))
			assert.are.same({ "Warsong Gulch/win", "Alterac Valley/draw" }, maps(seen))
			pick("period", "Last 30 days")
			assert.are.same({ "Warsong Gulch/win", "Arathi Basin/loss", "Alterac Valley/draw" }, maps(seen))
			assert.are.same(maps(seen), maps(Window.GetFilteredMatches()))
			assert.are.equal(0, #game.errors)
		end)

		it("marks an active filter, offers Reset only then and counts what is shown", function()
			start(list)
			Window.RegisterTab("history", nil, nil)
			Window.Show()
			local ui = Filters.ui
			assert.is_false(ui.reset:IsShown())
			assert.is_false(ui.buttons.map.isActive)
			assert.are.equal("4 matches", ui.count.text)
			assert.is_true(ui.count:IsVisible())

			pick("map", "Warsong Gulch")
			assert.is_true(ui.reset:IsVisible())
			assert.is_true(ui.buttons.map.isActive)
			assert.is_false(ui.buttons.result.isActive)
			assert.are.equal("2 of 4 matches", ui.count.text)

			click("reset")
			assert.is_false(ui.reset:IsShown())
			assert.are.equal("4 matches", ui.count.text)
		end)

		it("shows only the filters the selected tab follows", function()
			start(list)
			Window.RegisterTab("history", nil, nil)
			Window.RegisterTab("trends", nil, nil, { ownMatches = true, filters = { "map", "result" } })
			Window.RegisterTab("goals", nil, nil, { ownMatches = true, filters = false })
			Window.Show()
			local ui = Filters.ui
			assert.is_true(ui.buttons.period:IsVisible())
			assert.is_false(ui.note:IsShown())

			Window.Select("trends")
			assert.is_true(ui.buttons.map:IsVisible())
			assert.is_true(ui.buttons.result:IsVisible())
			assert.is_false(ui.buttons.period:IsShown())
			assert.is_false(ui.count:IsShown())

			Window.Select("goals")
			for _, kind in ipairs(Filters.KINDS) do
				assert.is_false(ui.buttons[kind]:IsShown(), kind)
			end
			assert.is_false(ui.reset:IsShown())
			assert.is_true(ui.note:IsVisible())
			assert.are.equal(Filters.NOTE, ui.note.text)

			Window.Select("history")
			assert.is_true(ui.buttons.period:IsVisible())
			assert.is_true(ui.count:IsVisible())

			-- Reset is offered only for a filter that is on screen.
			Window.filter.period = "30days"
			Window.Refresh()
			assert.is_true(ui.reset:IsVisible())
			Window.Select("trends")
			assert.is_false(ui.reset:IsShown())
			Window.filter.result = "win"
			Window.Refresh()
			assert.is_true(ui.reset:IsVisible())
			assert.are.equal(0, #game.errors)
		end)

		it("closes an open list when the tab changes or the window closes", function()
			start(list)
			Window.Show()
			click("map")
			assert.is_true(ns.Menu.IsOpen())
			Window.Select("summary")
			assert.is_false(ns.Menu.IsOpen())
			click("result")
			assert.is_true(ns.Menu.IsOpen())
			local root
			for _, frame in ipairs(game.frames) do
				if frame.parent == game.global("UIParent") and root == nil then
					root = frame
				end
			end
			-- The game runs OnHide when the frame hides; the stub does not.
			Window.Hide()
			root.scripts.OnHide(root)
			assert.is_false(ns.Menu.IsOpen())
		end)

		it("says when the filters keep nothing, and Reset brings every match back", function()
			start(list)
			Window.RegisterTab("history", nil, nil)
			Window.Show()
			pick("map", "Alterac Valley")
			pick("result", "Win")
			assert.are.equal(0, #Window.GetFilteredMatches())
			local found = false
			for _, frame in ipairs(game.frames) do
				for _, region in ipairs(frame.regions) do
					if region.text == Window.NO_MATCH and region:IsVisible() then
						found = true
					end
				end
			end
			assert.is_true(found)

			click("reset")
			assert.are.same({ period = "all" }, Window.filter)
			assert.are.equal("Map: All", label("map"))
			assert.are.equal("Result: All", label("result"))
			assert.are.equal(4, #Window.GetFilteredMatches())
		end)

		it("resets a map filter whose map disappeared before the tabs read it", function()
			start(list)
			local seen
			Window.RegisterTab("history", nil, function(_, ctx)
				seen = ctx.filtered
			end)
			Window.Show()
			pick("map", "Alterac Valley")
			assert.are.equal(1, #seen)
			table.remove(list, 4)
			Window.Refresh()
			assert.is_nil(Window.filter.map)
			assert.are.equal("Map: All", label("map"))
			assert.are.equal(3, #seen)
		end)
	end)
end)
