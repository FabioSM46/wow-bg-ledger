local helper = require("spec.helper")

-- Views/MinimapButton.lua against a stubbed Minimap, cursor and GameTooltip.
describe("MinimapButton", function()
	local FILES = {
		"Core.lua",
		"Logic/Result.lua",
		"Logic/Stats.lua",
		"Logic/TurnInStats.lua",
		"Logic/Reputation.lua",
		"Logic/Rank.lua",
		"Logic/Session.lua",
		"Logic/MinimapPosition.lua",
		"Logic/Schema.lua",
		"Logic/Account.lua",
		"Game/Slash.lua",
		"Game/Debug.lua",
		"Views/Colors.lua",
		"Views/Widgets.lua",
		"Views/Menu.lua",
		"Views/Window.lua",
		"Views/Chat.lua",
		"Views/MinimapButton.lua",
	}
	local KEY = "Tester-Realm"
	local game, ns, MinimapButton, minimap, tooltip, cursor, shape

	local function stubTooltip()
		local tip = { lines = {}, shown = false }
		function tip:SetOwner(owner, anchor)
			self.owner, self.anchor, self.lines = owner, anchor, {}
		end
		function tip:ClearLines()
			self.lines = {}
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

	-- A 140-wide minimap centred at (1000, 700), at an effective scale of 2.
	local function stubMinimap()
		local frame = game.global("CreateFrame")("Frame", nil, game.global("UIParent"))
		frame.width = 140
		frame.hooks = {}
		frame.GetWidth = function(self)
			return self.width
		end
		frame.HookScript = function(self, name, fn)
			self.hooks[name] = fn
		end
		frame.GetCenter = function()
			return 1000, 700
		end
		frame.GetEffectiveScale = function()
			return 2
		end
		return frame
	end

	local function start(db)
		game.setGlobal("BGLedgerDB", db)
		ns = helper.load(FILES)
		MinimapButton = ns.MinimapButton
		game.fire("ADDON_LOADED", "BGLedger")
		game.fire("PLAYER_LOGIN")
	end

	local function v3(open, minimapSettings)
		return {
			schemaVersion = minimapSettings and 4 or 3,
			settings = { minimap = minimapSettings },
			chars = {
				[KEY] = {
					matches = {
						{
							map = "Warsong Gulch",
							result = "win",
							startedAt = 1000,
							endedAt = 1600,
							honorBefore = 0,
							honorAfter = 10,
							score = { honorGained = 10 },
						},
					},
					open = open,
				},
			},
		}
	end

	local function bgl(message)
		game.global("SlashCmdList").BGLEDGER(message)
	end

	local function near(expected, actual)
		assert.is_true(math.abs(expected - actual) < 1e-9, string.format("expected %s, got %s", expected, actual))
	end

	-- The button's single anchor, relative to the minimap's centre.
	local function anchor(button)
		assert.are.equal(1, #button.points)
		local point, relativeTo, relativePoint, x, y = button:GetPoint(1)
		assert.are.equal("CENTER", point)
		assert.are.equal(minimap, relativeTo)
		assert.are.equal("CENTER", relativePoint)
		return x, y
	end

	before_each(function()
		game = helper.stubGame()
		tooltip = stubTooltip()
		cursor = { 0, 0 }
		shape = nil
		minimap = stubMinimap()
		game.setGlobal("Minimap", minimap)
		game.setGlobal("GameTooltip", tooltip)
		game.setGlobal("GetCursorPosition", function()
			return cursor[1], cursor[2]
		end)
		game.setGlobal("GetMinimapShape", function()
			return shape
		end)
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
		for _, name in ipairs({
			"Minimap",
			"GameTooltip",
			"GetCursorPosition",
			"GetMinimapShape",
			"UnitName",
			"GetRealmName",
			"time",
		}) do
			game.setGlobal(name, nil)
		end
		game.restore()
	end)

	describe("creation", function()
		it("creates the named button when the file loads, before ADDON_LOADED and PLAYER_LOGIN", function()
			game.setGlobal("BGLedgerDB", v3(nil, { angle = 90, hidden = true }))
			ns = helper.load(FILES)
			local button = ns.MinimapButton.Frame()
			assert.is_table(button)
			assert.are.equal("Button", button.kind)
			assert.are.equal("BGLedgerMinimapButton", button.name)
			assert.are.equal(ns.MinimapButton.FRAME_NAME, button.name)
			assert.is_nil(string.find(button.name, "%d$"))
			assert.is_true(button.width >= 20 and button.height >= 20)
			assert.are.equal(minimap, button.parent)

			-- The saved settings apply as soon as this addon's saved data is loaded.
			game.fire("ADDON_LOADED", "SomeOtherAddon")
			assert.is_true(button:IsShown())
			game.fire("ADDON_LOADED", "BGLedger")
			assert.is_false(button:IsShown())
			game.fire("PLAYER_LOGIN")
			assert.are.equal(button, ns.MinimapButton.Frame())
		end)

		it("creates one button on the minimap at the default angle", function()
			start(v3())
			local button = MinimapButton.Frame()
			assert.is_table(button)
			assert.are.equal("Button", button.kind)
			assert.are.equal(minimap, button.parent)
			assert.is_true(button:IsShown())
			assert.are.equal(ns.Schema.VERSION, ns.db.schemaVersion)
			assert.are.same({ angle = 225, hidden = false }, ns.db.settings.minimap)
			-- Radius 140 / 2 + 5 = 75, bottom left.
			local x, y = anchor(button)
			local h = math.sqrt(2) / 2 * 75
			near(-h, x)
			near(-h, y)

			game.fire("PLAYER_LOGIN")
			local buttons = 0
			for _, frame in ipairs(game.frames) do
				if frame.kind == "Button" and frame.parent == minimap then
					buttons = buttons + 1
				end
			end
			assert.are.equal(1, buttons)
		end)

		it("restores the saved angle on load", function()
			start(v3(nil, { angle = 90, hidden = false }))
			local x, y = anchor(MinimapButton.Frame())
			near(0, x)
			near(75, y)
		end)

		it("follows the edge of a square minimap", function()
			shape = "SQUARE"
			start(v3(nil, { angle = 45, hidden = false }))
			local x, y = anchor(MinimapButton.Frame())
			near(75, x)
			near(75, y)
		end)

		it("follows a minimap reshaped or resized after PLAYER_LOGIN", function()
			start(v3(nil, { angle = 45, hidden = false }))
			local h = math.sqrt(2) / 2 * 75
			local x, y = anchor(MinimapButton.Frame())
			near(h, x)
			near(h, y)

			-- A UI addon makes the minimap square after the button was placed.
			shape = "SQUARE"
			game.fire("PLAYER_ENTERING_WORLD")
			x, y = anchor(MinimapButton.Frame())
			near(75, x)
			near(75, y)

			-- Then resizes it: radius 200 / 2 + 5 = 105.
			minimap.width = 200
			minimap.hooks.OnSizeChanged(minimap)
			x, y = anchor(MinimapButton.Frame())
			near(105, x)
			near(105, y)
			assert.are.equal(45, ns.db.settings.minimap.angle)
		end)

		it("keeps a hidden button hidden on a later placement", function()
			start(v3(nil, { angle = 45, hidden = true }))
			game.fire("PLAYER_ENTERING_WORLD")
			minimap.hooks.OnSizeChanged(minimap)
			assert.is_false(MinimapButton.Frame():IsShown())
		end)

		it("paints a neutral disc under the icon", function()
			start(v3())
			local button = MinimapButton.Frame()
			assert.is_table(button.disc)
			assert.are.equal(button, button.disc.parent)
			assert.are_not.equal(button.icon, button.disc)
		end)

		it("reads a minimap as round when GetMinimapShape is missing or raises", function()
			game.setGlobal("GetMinimapShape", function()
				error("no shape")
			end)
			start(v3(nil, { angle = 45, hidden = false }))
			local h = math.sqrt(2) / 2 * 75
			local x, y = anchor(MinimapButton.Frame())
			near(h, x)
			near(h, y)
		end)

		it("does nothing on a client without a Minimap", function()
			game.setGlobal("Minimap", nil)
			assert.has_no.errors(function()
				start(v3())
			end)
			assert.is_nil(MinimapButton.Frame())
			assert.has_no.errors(function()
				bgl("minimap")
			end)
		end)

		it("stays hidden when the saved setting says so", function()
			start(v3(nil, { angle = 90, hidden = true }))
			assert.is_false(MinimapButton.Frame():IsShown())
		end)

		it("still appears, unsaved, with unusable saved data", function()
			start({ schemaVersion = 99 })
			assert.is_string(ns.dbError)
			assert.is_true(MinimapButton.Frame():IsShown())
			assert.are.same({ schemaVersion = 99 }, game.global("BGLedgerDB"))
		end)
	end)

	describe("click", function()
		it("opens and closes the window", function()
			start(v3())
			local button = MinimapButton.Frame()
			assert.is_false(ns.Window.IsShown())
			button.scripts.OnClick(button, "LeftButton")
			assert.is_true(ns.Window.IsShown())
			button.scripts.OnClick(button, "LeftButton")
			assert.is_false(ns.Window.IsShown())
		end)

		it("ignores another mouse button", function()
			start(v3())
			local button = MinimapButton.Frame()
			button.scripts.OnClick(button, "RightButton")
			assert.is_false(ns.Window.IsShown())
		end)
	end)

	describe("tooltip", function()
		it("shows the title and the hints while idle", function()
			start(v3())
			local button = MinimapButton.Frame()
			button.scripts.OnEnter(button)
			assert.is_true(tooltip.shown)
			assert.are.equal(button, tooltip.owner)
			assert.are.same({
				"BG Ledger",
				MinimapButton.HINT_CLICK,
				MinimapButton.HINT_DRAG,
				MinimapButton.HINT_HIDE,
			}, tooltip.lines)
			button.scripts.OnLeave(button)
			assert.is_false(tooltip.shown)
		end)

		it("names the match being recorded", function()
			start(v3({ map = "Arathi Basin", startedAt = 4000 }))
			local button = MinimapButton.Frame()
			button.scripts.OnEnter(button)
			assert.are.equal("BG Ledger", tooltip.lines[1])
			assert.are.equal("Recording: Arathi Basin", tooltip.lines[2])
			assert.are.equal(5, #tooltip.lines)
		end)

		it("shows nothing and raises nothing without a GameTooltip", function()
			game.setGlobal("GameTooltip", nil)
			start(v3())
			local button = MinimapButton.Frame()
			assert.has_no.errors(function()
				button.scripts.OnEnter(button)
				button.scripts.OnLeave(button)
			end)
		end)

		it("builds its lines from the recording state", function()
			start(v3())
			local lines = MinimapButton.TooltipLines(nil)
			assert.are.same({ "BG Ledger", "text" }, lines[1])
			assert.are.equal(4, #lines)
			assert.are.same({ MinimapButton.HINT_CLICK, "muted" }, lines[2])
			lines = MinimapButton.TooltipLines({ map = "A|cffB" })
			assert.are.same({ "Recording: A||cffB", "text" }, lines[2])
		end)
	end)

	describe("taken over by a minimap button collector", function()
		-- A collector reparents the button into its own group and places it there.
		local function collect(button)
			local group = game.global("CreateFrame")("Frame", "CollectorGroup", game.global("UIParent"))
			button.parent = group
			button:ClearAllPoints()
			button:SetPoint("TOPLEFT", group, "TOPLEFT", 4, -4)
			return group
		end

		local function collectorPoint(button, group)
			assert.are.same({ { "TOPLEFT", group, "TOPLEFT", 4, -4 } }, button.points)
		end

		it("is no longer moved by a loading screen or a minimap resize", function()
			start(v3(nil, { angle = 45, hidden = false }))
			local button = MinimapButton.Frame()
			local group = collect(button)
			assert.is_false(MinimapButton.OnMinimap())

			shape = "SQUARE"
			game.fire("PLAYER_ENTERING_WORLD")
			minimap.width = 200
			minimap.hooks.OnSizeChanged(minimap)
			collectorPoint(button, group)
		end)

		it("does not show a button the collector hid", function()
			start(v3())
			local button = MinimapButton.Frame()
			collect(button)
			button:Hide()
			game.fire("PLAYER_ENTERING_WORLD")
			minimap.hooks.OnSizeChanged(minimap)
			assert.is_false(button:IsShown())
		end)

		it("does not show again a button hidden in place, without reparenting", function()
			start(v3(nil, { angle = 45, hidden = false }))
			local button = MinimapButton.Frame()
			assert.is_true(MinimapButton.OnMinimap())
			button:Hide()
			game.fire("PLAYER_ENTERING_WORLD")
			minimap.hooks.OnSizeChanged(minimap)
			game.fire("PLAYER_LOGIN")
			assert.is_false(button:IsShown())
			-- /bgl minimap still decides: hide (already hidden), then show.
			bgl("minimap")
			assert.is_false(button:IsShown())
			bgl("minimap")
			assert.is_true(button:IsShown())
		end)

		it("ignores a drag: no move, no OnUpdate, no saved angle", function()
			start(v3(nil, { angle = 90, hidden = false }))
			local button = MinimapButton.Frame()
			local group = collect(button)
			button.scripts.OnDragStart(button)
			assert.is_nil(button.scripts.OnUpdate)
			cursor = { 1800, 1400 }
			button.scripts.OnDragStop(button)
			assert.are.equal(90, ns.db.settings.minimap.angle)
			collectorPoint(button, group)
		end)

		it("still toggles the window, shows the tooltip and obeys /bgl minimap", function()
			start(v3({ map = "Arathi Basin", startedAt = 4000 }))
			local button = MinimapButton.Frame()
			local group = collect(button)

			button.scripts.OnClick(button, "LeftButton")
			assert.is_true(ns.Window.IsShown())
			button.scripts.OnClick(button, "LeftButton")
			assert.is_false(ns.Window.IsShown())

			button.scripts.OnEnter(button)
			assert.are.equal("BG Ledger", tooltip.lines[1])
			assert.are.equal("Recording: Arathi Basin", tooltip.lines[2])

			bgl("minimap")
			assert.is_false(button:IsShown())
			assert.is_true(ns.db.settings.minimap.hidden)
			bgl("minimap")
			assert.is_true(button:IsShown())
			collectorPoint(button, group)
		end)

		it("moves itself again once put back on the minimap", function()
			start(v3(nil, { angle = 90, hidden = false }))
			local button = MinimapButton.Frame()
			collect(button)
			button.parent = minimap
			game.fire("PLAYER_ENTERING_WORLD")
			local x, y = anchor(button)
			near(0, x)
			near(75, y)
		end)
	end)

	describe("drag", function()
		it("follows the cursor and saves the angle on release", function()
			start(v3())
			local button = MinimapButton.Frame()
			button.scripts.OnDragStart(button)
			assert.is_function(button.scripts.OnUpdate)

			-- Straight above the centre, in screen pixels at scale 2.
			cursor = { 2000, 1600 }
			button.scripts.OnUpdate(button, 0.01)
			local x, y = anchor(button)
			near(0, x)
			near(75, y)
			-- Moving is not saving.
			assert.are.equal(225, ns.db.settings.minimap.angle)

			-- Left of the centre on release.
			cursor = { 1800, 1400 }
			button.scripts.OnDragStop(button)
			assert.is_nil(button.scripts.OnUpdate)
			near(180, ns.db.settings.minimap.angle)
			x, y = anchor(button)
			near(-75, x)
			near(0, y)
		end)

		it("keeps the angle when the cursor sits on the centre", function()
			start(v3(nil, { angle = 90, hidden = false }))
			local button = MinimapButton.Frame()
			button.scripts.OnDragStart(button)
			cursor = { 2000, 1400 }
			button.scripts.OnUpdate(button, 0.01)
			button.scripts.OnDragStop(button)
			assert.are.equal(90, ns.db.settings.minimap.angle)
		end)
	end)

	describe("/bgl minimap", function()
		it("hides and shows the button at once, saves the flag and says so", function()
			start(v3())
			local button = MinimapButton.Frame()
			local before = #game.chat
			bgl("minimap")
			assert.is_false(button:IsShown())
			assert.is_true(ns.db.settings.minimap.hidden)
			assert.truthy(game.chat[before + 1]:find("hidden", 1, true))

			bgl("minimap")
			assert.is_true(button:IsShown())
			assert.is_false(ns.db.settings.minimap.hidden)
			assert.truthy(game.chat[before + 2]:find("shown", 1, true))
		end)

		it("is listed by /bgl help", function()
			start(v3())
			local before = #game.chat
			bgl("help")
			assert.truthy(table.concat(game.chat, "\n", before + 1):find("/bgl minimap:", 1, true))
		end)

		it("keeps every recorded match", function()
			start(v3({ map = "Arathi Basin", startedAt = 4000 }))
			local chars = helper.copy(ns.db.chars)
			bgl("minimap")
			bgl("minimap")
			assert.are.same(chars, ns.db.chars)
		end)
	end)

	describe("ApplyIcon", function()
		-- A texture that knows only some files; SetTexture reports false for the others.
		local function texture(known, raises)
			local t = { calls = {} }
			function t:SetTexture(path)
				self.calls[#self.calls + 1] = path
				if raises then
					error("bad texture")
				end
				if known[path] then
					self.path = path
					return true
				end
				return false
			end
			function t:SetTexCoord(...)
				self.coords = { ... }
			end
			function t:SetVertexColor(r, g, b)
				self.vertex = { r, g, b }
			end
			function t:SetColorTexture(r, g, b, a)
				self.color = { r, g, b, a }
			end
			return t
		end

		before_each(function()
			start(v3())
		end)

		it("uses the PvP texture when the client has it", function()
			local t = texture({ [MinimapButton.ICONS[1]] = true })
			assert.are.equal(MinimapButton.ICONS[1], MinimapButton.ApplyIcon(t))
			assert.are.equal(MinimapButton.ICONS[1], t.path)
		end)

		it("takes a client that reports nothing at its word", function()
			local t = texture({})
			function t:SetTexture(path)
				self.path = path
			end
			assert.are.equal(MinimapButton.ICONS[1], MinimapButton.ApplyIcon(t))
		end)

		it("falls back to the next icon, then to a tinted round background", function()
			local t = texture({ [MinimapButton.ICONS[2]] = true })
			assert.are.equal(MinimapButton.ICONS[2], MinimapButton.ApplyIcon(t))

			t = texture({ [MinimapButton.ROUND_FALLBACK] = true })
			assert.are.equal(MinimapButton.ROUND_FALLBACK, MinimapButton.ApplyIcon(t))
			local r, g, b = ns.ColorRGBA("neutral")
			assert.are.same({ r, g, b }, t.vertex)
		end)

		it("paints the disc from the round background, or a plain fill when that is refused", function()
			local t = texture({ [MinimapButton.ROUND_FALLBACK] = true })
			assert.are.equal(MinimapButton.ROUND_FALLBACK, MinimapButton.ApplyDisc(t))
			local r, g, b = ns.ColorRGBA("neutral")
			assert.are.same({ r, g, b }, t.vertex)

			t = texture({}, true)
			assert.are.equal("colour", MinimapButton.ApplyDisc(t))
			assert.are.same({ ns.ColorRGBA("neutral") }, t.color)
		end)

		it("ends with a plain neutral fill and never raises", function()
			local t = texture({}, true)
			local used
			assert.has_no.errors(function()
				used = MinimapButton.ApplyIcon(t)
			end)
			assert.are.equal("colour", used)
			assert.are.same({ ns.ColorRGBA("neutral") }, t.color)
		end)
	end)
end)
