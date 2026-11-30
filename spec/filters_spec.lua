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
		"Logic/Session.lua",
		"Logic/Schema.lua",
		"Logic/Account.lua",
		"Game/Slash.lua",
		"Game/Debug.lua",
		"Views/Colors.lua",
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
		game.setGlobal("BGLedgerDB", { schemaVersion = 2, chars = { [KEY] = { matches = matches or {} } } })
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

	local function click(kind, mouseButton)
		local button = kind == "reset" and Filters.ui.reset or Filters.ui.buttons[kind]
		button.scripts.OnClick(button, mouseButton or "LeftButton")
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

		it("cycles forward and back, wrapping at both ends", function()
			local options = { Filters.ALL, "a", "b" }
			assert.are.equal("a", Filters.Next(options, Filters.ALL, 1))
			assert.are.equal("b", Filters.Next(options, "a", 1))
			assert.are.equal(Filters.ALL, Filters.Next(options, "b", 1))
			assert.are.equal("b", Filters.Next(options, Filters.ALL, -1))
			assert.are.equal(Filters.ALL, Filters.Next(options, "a", -1))
		end)

		it("falls back to the first choice for an unknown current value", function()
			assert.are.equal(Filters.ALL, Filters.Next({ Filters.ALL, "a" }, "gone", 1))
			assert.are.equal(Filters.ALL, Filters.Next({ Filters.ALL, "a" }, "gone", -1))
			assert.is_nil(Filters.Next({}, "a", 1))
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

		it("cycles each button both ways and filters every tab", function()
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

			click("map")
			assert.are.equal("Map: Alterac Valley", label("map"))
			assert.are.same({ "Alterac Valley/draw" }, maps(seen))
			click("map")
			click("map")
			assert.are.equal("Map: Warsong Gulch", label("map"))
			assert.are.same({ "Warsong Gulch/win", "Warsong Gulch/loss" }, maps(seen))
			click("map")
			assert.are.equal("Map: All", label("map"))
			click("map", "RightButton")
			assert.are.equal("Map: Warsong Gulch", label("map"))

			click("result")
			click("result")
			assert.are.equal("Result: Loss", label("result"))
			assert.are.same({ "Warsong Gulch/loss" }, maps(seen))
			click("result", "RightButton")
			assert.are.equal("Result: Win", label("result"))
			assert.are.same({ "Warsong Gulch/win" }, maps(seen))

			click("map")
			click("result", "RightButton")
			assert.are.equal("Result: All", label("result"))
			click("period")
			assert.are.equal("Period: Today", label("period"))
			assert.are.same({ "Warsong Gulch/win", "Alterac Valley/draw" }, maps(seen))
			click("period", "RightButton")
			click("period", "RightButton")
			assert.are.equal("Period: Last 30 days", label("period"))
			assert.are.same({ "Warsong Gulch/win", "Arathi Basin/loss", "Alterac Valley/draw" }, maps(seen))
			assert.are.same(maps(seen), maps(Window.GetFilteredMatches()))
			assert.are.equal(0, #game.errors)
		end)

		it("says when the filters keep nothing, and Reset brings every match back", function()
			start(list)
			Window.RegisterTab("history", nil, nil)
			Window.Show()
			click("map") -- Alterac Valley
			click("result") -- Win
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
			click("map") -- Alterac Valley
			assert.are.equal(1, #seen)
			table.remove(list, 4)
			Window.Refresh()
			assert.is_nil(Window.filter.map)
			assert.are.equal("Map: All", label("map"))
			assert.are.equal(3, #seen)
		end)

		it("shows the click hint only where a tooltip exists", function()
			start(list)
			Window.Show()
			local button = Filters.ui.buttons.map
			button.scripts.OnEnter(button)
			button.scripts.OnLeave(button)
			local shown
			game.setGlobal("GameTooltip", {
				SetOwner = function() end,
				SetText = function(_, text)
					shown = text
				end,
				Show = function() end,
				Hide = function()
					shown = nil
				end,
			})
			button.scripts.OnEnter(button)
			assert.are.equal(Filters.HINT, shown)
			button.scripts.OnLeave(button)
			assert.is_nil(shown)
			game.setGlobal("GameTooltip", nil)
		end)
	end)
end)
