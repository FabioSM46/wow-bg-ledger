local helper = require("spec.helper")

-- Views/ExportDialog.lua: the pure helpers, then the dialog against stubbed frames.
describe("ExportDialog", function()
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
		"Logic/Export.lua",
		"Game/Slash.lua",
		"Views/Colors.lua",
		"Views/Widgets.lua",
		"Views/Menu.lua",
		"Views/Window.lua",
		"Views/Chat.lua",
		"Views/ExportDialog.lua",
	}
	local KEY = "Tester-Realm"
	local OTHER = "Other-Realm"
	local game, ns, Window, ExportDialog

	local function match(map, result, endedAt)
		return {
			map = map,
			result = result,
			startedAt = 1000,
			endedAt = endedAt or 1600,
			honorBefore = 0,
			honorAfter = 10,
		}
	end

	local function turnin(at)
		return { at = at, questId = 1, marks = { [20558] = 3 }, honor = 100 }
	end

	local function start(db)
		game.setGlobal("BGLedgerDB", db)
		ns = helper.load(FILES)
		Window = ns.Window
		ExportDialog = ns.ExportDialog
		game.fire("ADDON_LOADED", "BGLedger")
	end

	local function store(matches, turnins)
		return {
			schemaVersion = 7,
			chars = { [KEY] = { matches = matches or {}, turnins = turnins or {} } },
		}
	end

	local function bgl(message)
		game.global("SlashCmdList").BGLEDGER(message)
	end

	local function frameOf(kind)
		for _, frame in ipairs(game.frames) do
			if frame.kind == kind then
				return frame
			end
		end
		return nil
	end

	local function box()
		return frameOf("EditBox")
	end

	local function scroll()
		return frameOf("ScrollFrame")
	end

	-- The button whose label reads text (the first one, in creation order).
	local function buttonLabelled(text)
		for _, frame in ipairs(game.frames) do
			if frame.kind == "Button" then
				for _, region in ipairs(frame.regions) do
					if region.kind == "FontString" and region.text == text then
						return frame
					end
				end
			end
		end
		return nil
	end

	-- The dialog's sentence: the shown font string under the dialog frame that is not the
	-- title or the hint.
	local function dialogTexts()
		local out = {}
		local dialogFrame = scroll().parent
		for _, region in ipairs(dialogFrame.regions) do
			if region.kind == "FontString" and region:IsVisible() and region.text and region.text ~= "" then
				out[#out + 1] = region.text
			end
		end
		return table.concat(out, "\n")
	end

	local function formatTime(at)
		return "T" .. at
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
		game.setGlobal("date", function(fmt, at)
			assert.are.equal("%Y-%m-%d %H:%M:%S", fmt)
			return formatTime(at)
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
			start(nil)
		end)

		it("parses the format argument of /bgl export", function()
			assert.are.equal("csv", ExportDialog.ParseFormat(""))
			assert.are.equal("csv", ExportDialog.ParseFormat(nil))
			assert.are.equal("csv", ExportDialog.ParseFormat("  CSV "))
			assert.are.equal("json", ExportDialog.ParseFormat("json"))
			assert.are.equal("json", ExportDialog.ParseFormat("Json"))
			assert.is_nil(ExportDialog.ParseFormat("xml"))
			assert.is_nil(ExportDialog.ParseFormat("csv json"))
		end)

		it("writes the hint with the number of matches", function()
			assert.are.equal("Ctrl+C to copy. 1 match exported.", ExportDialog.Hint(1))
			assert.are.equal("Ctrl+C to copy. 12 matches exported.", ExportDialog.Hint(12))
			assert.are.equal("Ctrl+C to copy. 0 matches exported.", ExportDialog.Hint(nil))
			assert.are.equal("Ctrl+C to copy. 0 matches exported.", ExportDialog.Hint(0 / 0))
		end)

		it("has one sentence per state without text", function()
			assert.are.equal(ExportDialog.EMPTY, ExportDialog.Message("empty"))
			assert.are.equal(ExportDialog.NO_MATCH, ExportDialog.Message("noMatch"))
			assert.are.equal(Window.Message("error", "the reason"), ExportDialog.Message("error", "the reason"))
			assert.is_nil(ExportDialog.Message("tab"))
		end)

		it("builds the text with Logic/Export.lua and the injected values", function()
			local a, b = match("Warsong Gulch", "win"), match("Arathi Basin", "loss")
			local t = turnin(1700)
			local ctx = {
				filtered = { a, b },
				keyOf = { [a] = KEY, [b] = KEY },
				turnins = { t },
				turninKeyOf = { [t] = KEY },
				settings = { marks = { win = 3, draw = 1, loss = 1, left = 0 } },
				now = 5000,
			}
			local csv = ExportDialog.Text("csv", ctx, 7, formatTime)
			assert.are.equal(
				ns.Export.Csv(ctx.filtered, ctx.keyOf, { formatTime = formatTime, marks = ctx.settings.marks }),
				csv
			)
			assert.truthy(csv:find("T1600", 1, true))
			local json = ExportDialog.Text("json", ctx, 7, formatTime)
			assert.are.equal(
				ns.Export.Json(ctx.filtered, ctx.keyOf, ctx.turnins, ctx.turninKeyOf, { schemaVersion = 7, now = 5000 }),
				json
			)
			assert.truthy(json:find('"schemaVersion":7', 1, true))
		end)
	end)

	describe("dialog", function()
		it("creates no frame until opened and no global name", function()
			start(store({ match("Warsong Gulch", "win") }))
			assert.is_nil(box())
			bgl("export")
			assert.is_not_nil(box())
			for _, frame in ipairs(game.frames) do
				assert.is_nil(frame.name)
			end
		end)

		it("opens the window in CSV with /bgl export, listed in /bgl help", function()
			local a = match("Warsong Gulch", "win")
			start(store({ a }))
			bgl("export")
			assert.is_true(Window.IsShown())
			assert.is_true(ExportDialog.IsShown())
			assert.are.equal("csv", ExportDialog.Format())
			local expected = ns.Export.Csv({ a }, { [a] = KEY }, {
				formatTime = formatTime,
				marks = ns.db.settings.marks,
			})
			assert.are.equal(expected, box().text)
			assert.are.equal(expected, ExportDialog.CurrentText())
			assert.truthy(dialogTexts():find(ExportDialog.Hint(1), 1, true))
			bgl("help")
			assert.truthy(table.concat(game.chat, "\n"):find("/bgl export", 1, true))
		end)

		it("opens in JSON with /bgl export json, turn-ins included", function()
			local a = match("Warsong Gulch", "win")
			local t = turnin(1700)
			start(store({ a }, { t }))
			bgl("export JSON")
			assert.are.equal("json", ExportDialog.Format())
			local expected = ns.Export.Json({ a }, { [a] = KEY }, { t }, { [t] = KEY }, {
				schemaVersion = ns.Schema.VERSION,
				now = 5000,
			})
			assert.are.equal(expected, box().text)
		end)

		it("refuses an unknown format without opening anything", function()
			start(store({ match("Warsong Gulch", "win") }))
			bgl("export x|ml")
			assert.is_false(Window.IsShown())
			local chat = table.concat(game.chat, "\n")
			assert.truthy(chat:find("unknown export format 'x||ml'", 1, true))
		end)

		it("switches format with its buttons and closes with its close button", function()
			start(store({ match("Warsong Gulch", "win") }))
			bgl("export")
			local csv = box().text
			buttonLabelled("JSON").scripts.OnClick(buttonLabelled("JSON"))
			assert.are.equal("json", ExportDialog.Format())
			assert.are_not.equal(csv, box().text)
			assert.truthy(box().text:find('"addon":"BGLedger"', 1, true))
			buttonLabelled("CSV").scripts.OnClick(buttonLabelled("CSV"))
			assert.are.equal(csv, box().text)
			buttonLabelled("Close").scripts.OnClick(buttonLabelled("Close"))
			assert.is_false(ExportDialog.IsShown())
			assert.is_true(Window.IsShown())
		end)

		it("is opened and closed by the Export button of the window", function()
			start(store({ match("Warsong Gulch", "win") }))
			bgl("show")
			local button = buttonLabelled("Export")
			assert.is_not_nil(button)
			button.scripts.OnClick(button)
			assert.is_true(ExportDialog.IsShown())
			assert.are.equal("csv", ExportDialog.Format())
			button.scripts.OnClick(button)
			assert.is_false(ExportDialog.IsShown())
		end)

		it("sizes the box to its text, so the scroll frame can reach the last line", function()
			start(store({ match("Warsong Gulch", "win") }))
			bgl("export")
			local measure
			for _, region in ipairs(scroll().parent.regions) do
				if region.kind == "FontString" and region.text == box().text then
					measure = region
				end
			end
			assert.is_not_nil(measure)
			measure.GetStringHeight = function()
				return 5000
			end
			box().SetHeight = function(self, height)
				self.height = height
			end
			ExportDialog.SetFormat("json")
			assert.are.equal(box().text, measure.text)
			assert.are.equal(5004, box().height)
			measure.GetStringHeight = function()
				return 10
			end
			ExportDialog.SetFormat("csv")
			assert.is_true(box().height > 10)
		end)

		it("puts the generated text back after an edit", function()
			start(store({ match("Warsong Gulch", "win") }))
			bgl("export")
			local generated = box().text
			box():SetText(generated .. "typed")
			box().scripts.OnTextChanged(box(), true)
			assert.are.equal(generated, box().text)
		end)

		it("follows the scope and the filters while open", function()
			local a, b = match("Warsong Gulch", "win"), match("Arathi Basin", "loss", 1800)
			local db = store({ a })
			db.chars[OTHER] = { matches = { b }, turnins = {} }
			start(db)
			bgl("export")
			assert.is_nil(box().text:find(OTHER, 1, true))
			Window.SetScope("account")
			assert.truthy(box().text:find(OTHER, 1, true))
			assert.truthy(box().text:find(KEY, 1, true))
			assert.truthy(dialogTexts():find(ExportDialog.Hint(2), 1, true))
			Window.SetMatchFilter(function(matches)
				local kept = {}
				for _, m in ipairs(matches) do
					if m.result == "loss" then
						kept[#kept + 1] = m
					end
				end
				return kept
			end)
			assert.is_nil(box().text:find("Warsong Gulch", 1, true))
			assert.truthy(box().text:find("Arathi Basin", 1, true))
			Window.SetMatchFilter(function()
				return {}
			end)
			assert.is_false(scroll():IsShown())
			assert.truthy(dialogTexts():find(ExportDialog.NO_MATCH, 1, true))
		end)

		it("follows new data while open", function()
			local db = store({ match("Warsong Gulch", "win") })
			start(db)
			bgl("export")
			table.insert(ns.db.chars[KEY].matches, match("Eye of the Storm", "draw", 2000))
			ns.Notify("matchesChanged")
			assert.truthy(box().text:find("Eye of the Storm", 1, true))
		end)

		it("says there is nothing to export with no match", function()
			start(store({}))
			bgl("export")
			assert.is_true(ExportDialog.IsShown())
			assert.is_false(scroll():IsShown())
			assert.are.equal("", ExportDialog.CurrentText())
			assert.truthy(dialogTexts():find(ExportDialog.EMPTY, 1, true))
		end)

		it("shows the window's error state with unusable saved data", function()
			start({ schemaVersion = 99, chars = { [KEY] = { matches = { match("A", "win") } } } })
			assert.is_string(ns.dbError)
			bgl("export")
			assert.is_true(Window.IsShown())
			assert.is_false(scroll():IsShown())
			assert.truthy(dialogTexts():find(Window.Message("error", ns.dbError), 1, true))
		end)
	end)
end)
