local helper = require("spec.helper")

-- Views/Window.lua: the pure helpers, then the shell against stubbed frames.
describe("Window", function()
	local FILES = {
		"Core.lua",
		"Logic/Result.lua",
		"Logic/Stats.lua",
		"Logic/TurnInStats.lua",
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
		"Views/Chat.lua",
	}
	local KEY = "Tester-Realm"
	local game, ns, Window

	local function match(map, result)
		return { map = map, result = result, startedAt = 1000, endedAt = 1600, honorBefore = 0, honorAfter = 10 }
	end

	-- Loads the addon on a saved store; nil is a first install.
	local function start(db)
		game.setGlobal("BGLedgerDB", db)
		ns = helper.load(FILES)
		Window = ns.Window
		game.fire("ADDON_LOADED", "BGLedger")
	end

	-- The History tab is the saved one, so a spec that watches a tab watches the one shown.
	local function store(matches, open)
		return {
			schemaVersion = 2,
			chars = { [KEY] = { matches = matches or {}, open = open } },
			settings = { window = { point = "CENTER", relativePoint = "CENTER", x = 0, y = 0, tab = "history" } },
		}
	end

	local function bgl(message)
		game.global("SlashCmdList").BGLEDGER(message)
	end

	-- The window's root frame: the first frame whose parent is UIParent.
	local function root()
		for _, frame in ipairs(game.frames) do
			if frame.parent == game.global("UIParent") then
				return frame
			end
		end
		return nil
	end

	-- Every font string text under a widget, shown or not, joined by newlines.
	local function texts(widget, visibleOnly, out)
		out = out or {}
		for _, region in ipairs(widget.regions or {}) do
			if region.kind == "FontString" and region.text ~= nil and region.text ~= "" then
				if not visibleOnly or region:IsVisible() then
					out[#out + 1] = region.text
				end
			end
		end
		for _, child in ipairs(widget.children or {}) do
			texts(child, visibleOnly, out)
		end
		return out
	end

	local function visibleText()
		return table.concat(texts(root(), true), "\n")
	end

	-- A tab whose build and refresh count their calls.
	local function spyTab(key, opts)
		local spy = { builds = 0, refreshes = 0 }
		Window.RegisterTab(key, function(frame, ctx)
			spy.builds = spy.builds + 1
			spy.frame = frame
			spy.buildCtx = ctx
		end, function(frame, ctx)
			spy.refreshes = spy.refreshes + 1
			spy.frame = frame
			spy.ctx = ctx
		end, opts)
		return spy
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
			return 5000
		end)
	end)

	after_each(function()
		game.setGlobal("UnitName", nil)
		game.setGlobal("GetRealmName", nil)
		game.setGlobal("time", nil)
		game.restore()
	end)

	describe("pure helpers", function()
		before_each(function()
			start(nil)
		end)

		it("decides the state of the content area", function()
			assert.are.equal("error", Window.State("broken", 3, 3))
			assert.are.equal("empty", Window.State(nil, 0, 0))
			assert.are.equal("empty", Window.State(nil, nil, nil))
			assert.are.equal("noMatch", Window.State(nil, 3, 0))
			assert.are.equal("tab", Window.State(nil, 3, 1))
		end)

		it("names the match in progress, escaping a pipe", function()
			assert.is_nil(Window.StatusText(nil))
			assert.are.equal("Recording: Warsong Gulch", Window.StatusText({ map = "Warsong Gulch" }))
			assert.are.equal("Recording: a battleground", Window.StatusText({}))
			assert.are.equal("Recording: A||cffB", Window.StatusText({ map = "A|cffB" }))
		end)

		it("uses the same empty sentence as /bgl", function()
			assert.are.equal(ns.Chat.EMPTY, Window.EMPTY)
			assert.are.equal(Window.EMPTY, Window.Message("empty"))
			assert.are.equal(Window.NO_MATCH, Window.Message("noMatch"))
			assert.is_nil(Window.Message("tab"))
			assert.truthy(Window.Message("error", "the reason"):find("the reason", 1, true))
		end)

		it("leaves room for the filter bar only once one is registered", function()
			local width, height = Window.ContentSize()
			Window.RegisterFilterBar(nil, nil)
			local width2, height2 = Window.ContentSize()
			assert.are.equal(width, width2)
			assert.are.equal(height - Window.FILTER_HEIGHT - Window.GAP, height2)
		end)

		it("keeps the alpha without SetColorTexture", function()
			local calls = {}
			local texture = {
				SetTexture = function(_, path)
					calls.texture = path
				end,
				SetVertexColor = function(_, ...)
					calls.vertex = { ... }
				end,
				SetAlpha = function(_, a)
					calls.alpha = a
				end,
			}
			Window.PaintTexture(texture, "highlight")
			assert.are.same({ 1, 1, 1 }, calls.vertex)
			assert.are.equal(0x33 / 255, calls.alpha)
			assert.is_string(calls.texture)
		end)

		it("turns a colour of ns.Colors into 0-1 numbers", function()
			local r, g, b, a = ns.ColorRGBA("win")
			assert.are.equal(0x1e / 255, r)
			assert.are.equal(1, g)
			assert.are.equal(0, b)
			assert.are.equal(1, a)
			assert.are.same({ 1, 1, 1, 1 }, { ns.ColorRGBA("missing") })
		end)
	end)

	describe("shell", function()
		it("creates no frame until it is opened", function()
			start(store({ match("Warsong Gulch", "win") }))
			assert.is_nil(root())
			assert.is_false(Window.IsShown())
		end)

		it("toggles with /bgl show, which /bgl help lists", function()
			start(store({}))
			bgl("show")
			assert.is_true(Window.IsShown())
			assert.is_true(root():IsShown())
			bgl("show")
			assert.is_false(Window.IsShown())
			bgl("help")
			assert.truthy(table.concat(game.chat, "\n"):find("/bgl show:", 1, true))
		end)

		it("is movable, clamped and closed by its close button", function()
			start(store({}))
			local moved, clamped
			game.setGlobal(
				"CreateFrame",
				(function(original)
					return function(...)
						local frame = original(...)
						frame.SetMovable = function(_, value)
							moved = value
						end
						frame.SetClampedToScreen = function(_, value)
							clamped = value
						end
						return frame
					end
				end)(game.global("CreateFrame"))
			)
			Window.Show()
			assert.is_true(moved)
			assert.is_true(clamped)
			local close
			for _, frame in ipairs(game.frames) do
				if frame.template == "UIPanelCloseButton" then
					close = frame
				end
			end
			assert.is_not_nil(close)
			close.scripts.OnClick(close)
			assert.is_false(Window.IsShown())
		end)

		it("shows one button per tab with its label", function()
			start(store({}))
			Window.Show()
			local labels = texts(root(), false)
			for _, key in ipairs(Window.TABS) do
				local found = false
				for _, text in ipairs(labels) do
					found = found or text == Window.LABELS[key]
				end
				assert.is_true(found, key)
			end
			assert.are.equal("BG Ledger", labels[1])
			assert.are.equal("Overview", Window.LABELS.summary)
			assert.are.equal("Maps", Window.LABELS.charts)
		end)

		it("underlines only the selected tab", function()
			start(store({}))
			Window.Show()
			local function tab(label)
				for _, frame in ipairs(game.frames) do
					if frame.label ~= nil and frame.label.text == label then
						return frame
					end
				end
			end
			assert.is_true(tab("History").isActive)
			assert.is_true(tab("History").active:IsShown())
			assert.is_false(tab("Overview").active:IsShown())
			tab("Overview").scripts.OnClick(tab("Overview"))
			assert.are.equal("summary", Window.Selected())
			assert.is_true(tab("Overview").active:IsShown())
			assert.is_false(tab("History").active:IsShown())
		end)

		it("lays out the six tab buttons inside the window's width", function()
			start(store({}))
			assert.are.same({ "summary", "history", "charts", "trends", "goals", "rank" }, Window.TABS)
			assert.are.equal("Trends", Window.LABELS.trends)
			assert.are.equal("Rank", Window.LABELS.rank)
			assert.are.equal("Goals", Window.LABELS.goals)
			-- The Export button sits at the right end of the same row.
			local right = Window.PADDING + #Window.TABS * Window.TAB_WIDTH
			assert.is_true(right <= Window.WIDTH - Window.PADDING - 80)
		end)

		it("reads a saved trends tab back as the selected tab", function()
			local db = store({ match("Warsong Gulch", "win") })
			db.settings = { window = { point = "CENTER", relativePoint = "CENTER", x = 0, y = 0, tab = "trends" } }
			start(db)
			assert.are.equal("trends", Window.Selected())
		end)

		it("refuses a tab that is not one of Schema.VALID_TABS", function()
			start(store({}))
			assert.is_false(Window.RegisterTab("unknown", nil, nil))
			assert.is_true(Window.RegisterTab("history", nil, nil))
			assert.is_false(Window.Select("unknown"))
		end)

		it("builds a tab once and refreshes it on open, on tab change and on notify", function()
			start(store({ match("Warsong Gulch", "win") }))
			local history = spyTab("history")
			local summary = spyTab("summary")
			Window.Show()
			assert.are.equal(1, history.builds)
			assert.are.equal(1, history.refreshes)
			assert.are.equal(0, summary.builds)
			assert.is_true(history.frame:IsVisible())
			assert.are.equal(1, #history.ctx.matches)
			assert.are.equal(1, #history.ctx.filtered)
			assert.are.equal(5000, history.ctx.now)
			assert.are.same({ Window.ContentSize() }, { history.ctx.width, history.ctx.height })

			Window.Select("summary")
			assert.are.equal(1, summary.builds)
			assert.are.equal(1, summary.refreshes)
			assert.is_false(history.frame:IsShown())
			assert.is_true(summary.frame:IsVisible())

			ns.Notify("matchesChanged")
			assert.are.equal(2, summary.refreshes)
			assert.are.equal(1, history.refreshes)

			Window.Select("history")
			assert.are.equal(1, history.builds)
			assert.are.equal(2, history.refreshes)
		end)

		it("does not refresh while it is closed", function()
			start(store({ match("Warsong Gulch", "win") }))
			local history = spyTab("history")
			ns.Notify("matchesChanged")
			Window.Show()
			Window.Hide()
			ns.Notify("matchesChanged")
			assert.are.equal(1, history.refreshes)
		end)

		it("saves the tab and the position and restores them on open", function()
			local db = store({})
			start(db)
			Window.Show()
			Window.Select("charts")
			assert.are.equal("charts", db.settings.window.tab)

			local frame = root()
			frame:ClearAllPoints()
			frame:SetPoint("TOPLEFT", game.global("UIParent"), "BOTTOMLEFT", 120.4, 300.6)
			frame.scripts.OnDragStop(frame)
			assert.are.same(
				{ point = "TOPLEFT", relativePoint = "BOTTOMLEFT", x = 120, y = 301, tab = "charts" },
				db.settings.window
			)

			-- A /reload: the files load again on the same saved data.
			for i = #game.frames, 1, -1 do
				game.frames[i] = nil
			end
			start(db)
			Window.Show()
			assert.are.equal("charts", Window.Selected())
			local point, relativeTo, relativePoint, x, y = root():GetPoint(1)
			assert.are.same(
				{ "TOPLEFT", game.global("UIParent"), "BOTTOMLEFT", 120, 301 },
				{ point, relativeTo, relativePoint, x, y }
			)
		end)

		it("falls back to the default position and tab on invalid settings", function()
			local db = store({})
			db.settings = { window = { point = "NOWHERE", x = "a", tab = "gone" } }
			start(db)
			Window.Show()
			assert.are.equal("summary", Window.Selected())
			local point, _, relativePoint, x, y = root():GetPoint(1)
			assert.are.same({ "CENTER", "CENTER", 0, 0 }, { point, relativePoint, x, y })
		end)

		it("shows the empty sentence on every tab when nothing is recorded", function()
			start(store({}))
			local history = spyTab("history")
			Window.RegisterFilterBar(nil, nil)
			Window.Show()
			for _, key in ipairs(Window.TABS) do
				Window.Select(key)
				assert.truthy(visibleText():find(Window.EMPTY, 1, true), key)
			end
			assert.are.equal(0, history.builds)
		end)

		it("shows the match in progress in the title bar", function()
			start(store({}, { map = "Arathi Basin" }))
			Window.Show()
			assert.truthy(visibleText():find("Recording: Arathi Basin", 1, true))
			assert.truthy(visibleText():find(Window.EMPTY, 1, true))
		end)

		it("shows only the reason with unusable saved data", function()
			start({ schemaVersion = 99 })
			assert.is_string(ns.dbError)
			local history = spyTab("history")
			Window.RegisterFilterBar(nil, nil)
			bgl("show")
			assert.is_true(Window.IsShown())
			local text = visibleText()
			assert.truthy(text:find(ns.dbError, 1, true))
			assert.is_nil(text:find("History", 1, true))
			assert.are.equal(0, history.builds)
			Window.Select("charts")
			assert.are.equal(99, game.global("BGLedgerDB").schemaVersion)
			assert.is_nil(game.global("BGLedgerDB").settings)
		end)

		it("uses the match filter and says when it keeps nothing", function()
			start(store({ match("Warsong Gulch", "win"), match("Arathi Basin", "loss") }))
			local history = spyTab("history")
			local bar = { builds = 0, refreshes = 0 }
			Window.RegisterFilterBar(function(frame)
				bar.builds = bar.builds + 1
				bar.frame = frame
			end, function()
				bar.refreshes = bar.refreshes + 1
			end)
			Window.SetMatchFilter(function(matches)
				local out = {}
				for _, m in ipairs(matches) do
					if m.result == "loss" then
						out[#out + 1] = m
					end
				end
				return out
			end)
			Window.Show()
			assert.are.equal(1, #history.ctx.filtered)
			assert.are.equal("Arathi Basin", history.ctx.filtered[1].map)
			assert.are.equal(1, #Window.GetFilteredMatches())
			assert.are.equal(2, #Window.GetMatches())
			assert.are.equal(1, bar.builds)
			assert.is_true(bar.frame:IsVisible())

			Window.SetMatchFilter(function()
				return {}
			end)
			assert.truthy(visibleText():find(Window.NO_MATCH, 1, true))
			assert.is_false(history.frame:IsShown())
			assert.is_true(bar.frame:IsVisible())
			assert.are.equal(2, bar.refreshes)

			Window.SetMatchFilter(nil)
			assert.are.equal(2, #history.ctx.filtered)
		end)

		it("tells the filter bar which filters the selected tab follows", function()
			start(store({ match("Warsong Gulch", "win") }))
			assert.are.same({ map = true, result = true, period = true }, Window.TabFilters("history"))
			local history = spyTab("history")
			spyTab("trends", { ownMatches = true, filters = { "map", "result" } })
			local goals = spyTab("goals", { filters = false })
			assert.are.same({ map = true, result = true, period = true }, Window.TabFilters("history"))
			assert.are.same({ map = true, result = true }, Window.TabFilters("trends"))
			assert.are.same({}, Window.TabFilters("goals"))
			-- Anything but false or a list means every filter.
			spyTab("charts", { filters = "all" })
			assert.are.same({ map = true, result = true, period = true }, Window.TabFilters("charts"))

			local seen = {}
			Window.RegisterFilterBar(nil, function(_, ctx)
				seen[#seen + 1] = { ctx.tab, ctx.tabFilters }
			end)
			Window.Show()
			assert.are.same({ "history", { map = true, result = true, period = true } }, seen[#seen])
			assert.are.equal("history", history.ctx.tab)
			Window.Select("goals")
			assert.are.same({ "goals", {} }, seen[#seen])
			assert.are.same({}, goals.ctx.tabFilters)
			Window.Select("trends")
			assert.are.same({ "trends", { map = true, result = true } }, seen[#seen])
		end)

		it("leaves an empty filter to a tab that picks its own matches", function()
			start(store({ match("Warsong Gulch", "win") }))
			local trends = spyTab("trends", { ownMatches = true })
			Window.SetMatchFilter(function()
				return {}
			end)
			Window.Show()
			Window.Select("trends")
			assert.is_true(trends.frame:IsShown())
			assert.are.same({}, trends.ctx.filtered)
			assert.are.equal(1, #trends.ctx.matches)
			assert.falsy(visibleText():find(Window.NO_MATCH, 1, true))

			-- Registered again without the option, the shell's sentence is back.
			spyTab("trends")
			assert.truthy(visibleText():find(Window.NO_MATCH, 1, true))
		end)

		it("does not recurse when the filter bar or a tab refreshes the window itself", function()
			start(store({ match("Warsong Gulch", "win"), match("Arathi Basin", "loss") }))
			local barRefreshes, tabRefreshes = 0, 0
			Window.RegisterFilterBar(nil, function()
				barRefreshes = barRefreshes + 1
				Window.SetMatchFilter(function(matches)
					return { matches[2] }
				end)
			end)
			Window.RegisterTab("history", nil, function(_, ctx)
				tabRefreshes = tabRefreshes + 1
				assert.are.equal("Arathi Basin", ctx.filtered[1].map)
				Window.Refresh()
			end)
			Window.Show()
			-- The filter bar's own SetMatchFilter is absorbed; the tab's Refresh runs one more pass.
			assert.are.equal(2, barRefreshes)
			assert.are.equal(2, tabRefreshes)
			assert.are.equal(0, #game.errors)
			Window.Refresh()
			assert.are.equal(4, tabRefreshes)
		end)

		it("finds the character when the client reports an empty realm name", function()
			game.setGlobal("GetRealmName", function()
				return ""
			end)
			start({ schemaVersion = 2, chars = { Tester = { matches = { match("Warsong Gulch", "win") } } } })
			assert.are.equal(1, #Window.GetMatches())
		end)

		it("shows no match in progress and no match with unusable but readable saved data", function()
			start({ schemaVersion = 99, chars = { [KEY] = { matches = { match("A", "win") }, open = { map = "B" } } } })
			Window.Show()
			assert.is_nil(visibleText():find("Recording", 1, true))
			assert.are.same({}, Window.GetMatches())
		end)

		it("puts the window back in the middle with /bgl show reset", function()
			local db = store({})
			db.settings = { window = { point = "TOPLEFT", relativePoint = "TOPLEFT", x = 5000, y = -5000 } }
			start(db)
			bgl("show reset")
			assert.is_true(Window.IsShown())
			local point, _, relativePoint, x, y = root():GetPoint(1)
			assert.are.same({ "CENTER", "CENTER", 0, 0 }, { point, relativePoint, x, y })
			assert.are.same({ "CENTER", "CENTER", 0, 0 }, {
				db.settings.window.point,
				db.settings.window.relativePoint,
				db.settings.window.x,
				db.settings.window.y,
			})
			bgl("show reset")
			assert.is_true(Window.IsShown())
		end)

		it("keeps the shell working when a tab raises", function()
			start(store({ match("Warsong Gulch", "win") }))
			Window.RegisterTab("history", nil, function()
				error("tab bug")
			end)
			local summary = spyTab("summary")
			Window.Show()
			assert.are.equal(1, #game.errors)
			Window.Select("summary")
			assert.are.equal(1, summary.refreshes)
		end)
	end)

	describe("notify", function()
		it("runs every listener and reports one that raises", function()
			start(nil)
			local seen = {}
			ns.Listen("test", function(_, value)
				error("listener bug " .. value)
			end)
			ns.Listen("test", function(message, value)
				seen[#seen + 1] = message .. value
			end)
			assert.has_no.errors(function()
				ns.Notify("test", 1)
				ns.Notify("nobody listens")
			end)
			assert.are.same({ "test1" }, seen)
			assert.are.equal(1, #game.errors)
		end)
	end)

	describe("scope", function()
		-- Two characters: the current one with one match, another with two.
		local function twoCharacters()
			local db = store({ match("Warsong Gulch", "win") })
			db.chars["Other-Realm"] = { matches = { match("Arathi Basin", "loss"), match("Alterac Valley", "draw") } }
			return db
		end

		-- A button of the scope switch, by its label.
		local function scopeButton(label)
			for _, frame in ipairs(game.frames) do
				if frame.kind == "Button" and frame.label ~= nil and frame.label.text == label then
					return frame
				end
			end
			return nil
		end

		it("names whose matches are shown next to the title", function()
			start(store({}))
			assert.are.equal("Tester-Realm", Window.ScopeText("character", "Tester-Realm", 3))
			assert.are.equal("A||b-Realm", Window.ScopeText("character", "A|b-Realm", 3))
			assert.are.equal("this character", Window.ScopeText("character", nil, 3))
			assert.are.equal("account: 1 character", Window.ScopeText("account", "Tester-Realm", 1))
			assert.are.equal("account: 3 characters", Window.ScopeText("account", "Tester-Realm", 3))
			assert.are.equal("account: 0 characters", Window.ScopeText("account", nil, nil))
		end)

		it("starts on the character scope and refuses an unknown one", function()
			start(twoCharacters())
			assert.are.equal("character", Window.Scope())
			assert.is_false(Window.SetScope("guild"))
			assert.are.equal("character", Window.Scope())
		end)

		it("routes every tab through the scope shown", function()
			local db = twoCharacters()
			start(db)
			local spies = {}
			for _, key in ipairs(Window.TABS) do
				spies[key] = spyTab(key)
			end
			Window.Show()
			assert.are.equal(1, #Window.GetMatches())
			assert.are.equal(1, #spies.history.ctx.matches)
			assert.are.equal("character", spies.history.ctx.scope)

			assert.is_true(Window.SetScope("account"))
			assert.are.equal(3, #Window.GetMatches())
			assert.are.equal(3, #Window.GetFilteredMatches())
			for _, key in ipairs(Window.TABS) do
				Window.Select(key)
				local ctx = spies[key].ctx
				assert.are.equal(3, #ctx.matches, key)
				assert.are.equal(3, #ctx.filtered, key)
				assert.are.equal("account", ctx.scope, key)
			end
			-- keyOf names every match's character, and the records are the stored ones.
			local ctx = spies.trends.ctx
			for _, m in ipairs(ctx.matches) do
				if m.map == "Warsong Gulch" then
					assert.are.equal(KEY, ctx.keyOf[m])
					assert.are.equal(db.chars[KEY].matches[1], m)
				else
					assert.are.equal("Other-Realm", ctx.keyOf[m])
				end
			end

			-- The last tab selected is the one the scope change refreshes.
			Window.SetScope("character")
			assert.are.equal(1, #spies[Window.Selected()].ctx.matches)
			assert.are.same({}, game.errors)
		end)

		it("offers both scopes in the title bar, the shown one selected, and names it", function()
			start(twoCharacters())
			spyTab("history")
			Window.Show()
			local character, account = scopeButton("This character"), scopeButton("Account")
			assert.is_not_nil(character)
			assert.is_not_nil(account)
			assert.is_true(character.isActive)
			assert.is_false(account.isActive)
			assert.are.equal("BG Ledger", texts(root(), true)[1])
			assert.are.equal(KEY, texts(root(), true)[2])

			account.scripts.OnClick(account)
			assert.are.equal("account", Window.Scope())
			assert.is_true(account.isActive)
			assert.is_false(character.isActive)
			assert.are.equal("account: 2 characters", texts(root(), true)[2])

			character.scripts.OnClick(character)
			assert.are.equal("character", Window.Scope())
			assert.are.same({}, game.errors)
		end)

		it("shows the button on an empty character so the account stays reachable", function()
			local db = store({})
			db.chars["Other-Realm"] = { matches = { match("Arathi Basin", "loss") } }
			start(db)
			spyTab("history")
			Window.Show()
			assert.truthy(visibleText():find(Window.EMPTY, 1, true))
			local button = scopeButton("Account")
			assert.is_true(button:IsVisible())
			button.scripts.OnClick(button)
			assert.is_nil(visibleText():find(Window.EMPTY, 1, true))
		end)

		it("hides the button with unusable saved data", function()
			start({ schemaVersion = 99 })
			Window.Show()
			assert.is_false(scopeButton("Account"):IsVisible())
		end)

		it("keeps the scope in memory only: nothing saved, back to character after a reload", function()
			local db = twoCharacters()
			start(db)
			Window.Show()
			Window.SetScope("account")
			Window.Hide()
			Window.Show()
			assert.are.equal("account", Window.Scope()) -- closing the window keeps it
			assert.is_nil(db.settings.window.scope)

			for i = #game.frames, 1, -1 do
				game.frames[i] = nil
			end
			start(db)
			assert.are.equal("character", Window.Scope())
		end)

		it("leaves the match in progress to the current character in either scope", function()
			local db = twoCharacters()
			db.chars[KEY].open = { map = "Warsong Gulch" }
			db.chars["Other-Realm"].open = { map = "Arathi Basin" }
			start(db)
			local history = spyTab("history")
			Window.Show()
			Window.SetScope("account")
			assert.are.equal("Warsong Gulch", history.ctx.open.map)
			assert.are.equal(3, #history.ctx.matches)
		end)

		it("names the character of every turn-in of the scope shown", function()
			local db = twoCharacters()
			local mine, theirs = { at = 100 }, { at = 200 }
			db.schemaVersion = 7
			db.chars[KEY].turnins = { mine }
			db.chars["Other-Realm"].turnins = { theirs }
			start(db)
			local history = spyTab("history")
			Window.Show()
			assert.are.same({ mine }, history.ctx.turnins)
			assert.are.equal(KEY, history.ctx.turninKeyOf[mine])
			assert.is_nil(history.ctx.turninKeyOf[theirs])
			Window.SetScope("account")
			assert.are.equal(2, #history.ctx.turnins)
			assert.are.equal(KEY, history.ctx.turninKeyOf[mine])
			assert.are.equal("Other-Realm", history.ctx.turninKeyOf[theirs])
		end)
	end)

	describe("refresh listeners", function()
		it("has no frames before the first open", function()
			start(store({}))
			assert.is_nil(Window.Frames())
			Window.Show()
			local frame, content = Window.Frames()
			assert.are.equal(root(), frame)
			assert.are.equal(frame, content.parent)
		end)

		it("runs every listener after the tabs, and reports one that raises", function()
			start(store({ match("Warsong Gulch", "win") }))
			local order = {}
			Window.RegisterTab("history", nil, function()
				order[#order + 1] = "tab"
			end)
			local seen
			Window.OnRefresh(function()
				error("listener bug")
			end)
			Window.OnRefresh(function(ctx)
				order[#order + 1] = "listener"
				seen = ctx
			end)
			Window.OnRefresh("not a function")
			Window.Select("history")
			Window.Show()
			assert.are.same({ "tab", "listener" }, order)
			assert.are.equal(1, #seen.filtered)
			assert.are.equal(1, #game.errors)
			Window.Hide()
			ns.Notify("matchesChanged")
			assert.are.equal(2, #order)
		end)
	end)
end)
