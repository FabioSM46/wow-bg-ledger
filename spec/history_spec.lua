local helper = require("spec.helper")

-- Views/History.lua: the pure formatting, sort toggle and scroll helpers, then the tab
-- against stubbed frames.
describe("History", function()
	local FILES = {
		"Core.lua",
		"Logic/Result.lua",
		"Logic/Stats.lua",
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
		"Views/History.lua",
	}
	local KEY = "Tester-Realm"

	-- A stand-in for the game's date: the timestamp in brackets, so a spec reads which
	-- field a cell took.
	local function fakeDate(format, timestamp)
		assert(format == "%Y-%m-%d %H:%M")
		return "t" .. timestamp
	end

	local function full(overrides)
		local match = {
			map = "Warsong Gulch",
			instanceId = 7,
			faction = "Alliance",
			startedAt = 1000,
			endedAt = 1725,
			duration = 725,
			result = "win",
			winnerRaw = 1,
			honorBefore = 100,
			honorAfter = 160,
			score = { killingBlows = 4, honorableKills = 12, deaths = 0 },
		}
		for k, v in pairs(overrides or {}) do
			match[k] = v
		end
		return match
	end

	describe("pure helpers", function()
		local History

		before_each(function()
			-- The tab registers with a window that is not open: nothing is drawn.
			local game = helper.stubGame()
			History = helper.load(FILES).History
			game.restore()
		end)

		it("formats a full row", function()
			local row = History.FormatRow(full(), fakeDate)
			assert.are.same({
				date = "t1725",
				map = "Warsong Gulch",
				result = "Win",
				resultColor = "win",
				duration = "12:05",
				honor = "60",
				kb = "4",
				hk = "12",
				deaths = "0",
			}, row)
		end)

		it("shows the currency delta ahead of the scoreboard honor", function()
			local score = { killingBlows = 4, honorableKills = 12, deaths = 0, honorGained = 40 }
			assert.are.equal("60", History.FormatRow(full({ score = score }), fakeDate).honor)
			-- Without a currency reading the scoreboard honor is the fallback.
			assert.are.equal("40", History.FormatRow(full({ score = score, honorAfter = false }), fakeDate).honor)
		end)

		it("shows - for every missing value, never 0", function()
			local row = History.FormatRow({}, fakeDate)
			for _, key in ipairs({ "date", "map", "result", "duration", "honor", "kb", "hk", "deaths" }) do
				assert.are.equal("-", row[key], key)
			end
			assert.is_nil(row.resultColor)
		end)

		it("reads a value of the wrong type as missing", function()
			local row = History.FormatRow(
				full({ duration = "long", honorAfter = 50, score = { killingBlows = "x", deaths = 0 / 0 } }),
				fakeDate
			)
			assert.are.equal("-", row.duration)
			assert.are.equal("-", row.honor) -- a negative delta is unknown (Stats.MatchHonor)
			assert.are.equal("-", row.kb)
			assert.are.equal("-", row.hk)
			assert.are.equal("-", row.deaths)
		end)

		it("dates a match that never ended by its start, and tolerates a missing date function", function()
			assert.are.equal("t1000", History.FormatRow(full({ endedAt = false }), fakeDate).date)
			assert.are.equal("-", History.FormatRow(full(), nil).date)
			assert.are.equal(
				"-",
				History.FormatRow(full(), function()
					error("boom")
				end).date
			)
		end)

		it("colours the result cell by state", function()
			assert.are.equal("win", History.FormatRow({ result = "win" }).resultColor)
			assert.are.equal("loss", History.FormatRow({ result = "loss" }).resultColor)
			assert.are.equal("neutral", History.FormatRow({ result = "draw" }).resultColor)
			assert.are.equal("neutral", History.FormatRow({ result = "left" }).resultColor)
			assert.are.equal("Left", History.FormatRow({ result = "left" }).result)
		end)

		it("escapes a pipe in the map name", function()
			assert.are.equal("A||B", History.FormatRow({ map = "A|B" }).map)
		end)

		it("formats durations as m:ss without folding hours", function()
			assert.are.equal("0:00", History.FormatDuration(0))
			assert.are.equal("0:59", History.FormatDuration(59))
			assert.are.equal("1:00", History.FormatDuration(60))
			assert.are.equal("75:03", History.FormatDuration(4503))
			assert.are.equal("-", History.FormatDuration(-1))
			assert.are.equal("-", History.FormatDuration(nil))
		end)

		it("lists the full record in the tooltip", function()
			local title, lines = History.TooltipLines(full(), fakeDate)
			assert.are.equal("Warsong Gulch", title)
			local byLabel = {}
			for _, line in ipairs(lines) do
				byLabel[line[1]] = line[2]
			end
			assert.are.equal("t1000", byLabel.Start)
			assert.are.equal("t1725", byLabel.End)
			assert.are.equal("Alliance", byLabel.Faction)
			assert.are.equal("1", byLabel["Winner (raw)"])
			assert.are.equal("100", byLabel["Honor before"])
			assert.are.equal("160", byLabel["Honor after"])
			local _, empty = History.TooltipLines({}, fakeDate)
			for _, line in ipairs(empty) do
				assert.are.equal("-", line[2], line[1])
			end
		end)

		it("adds a Character column in the account scope only, inside the content width", function()
			assert.are.equal(History.COLUMNS, History.Columns("character"))
			assert.are.equal(History.COLUMNS, History.Columns(nil))
			assert.are.equal(History.ACCOUNT_COLUMNS, History.Columns("account"))
			for _, entry in ipairs(History.COLUMNS) do
				assert.are_not.equal("character", entry.key)
			end
			local keys, width = {}, 0
			for _, entry in ipairs(History.ACCOUNT_COLUMNS) do
				keys[#keys + 1] = entry.key
				width = width + entry.width
			end
			assert.are.same({ "date", "character", "map", "result", "duration", "honor", "kb", "hk", "deaths" }, keys)
			-- The window's content width (720 - 2 * 12) less the inset and the scroll bar.
			assert.is_true(width <= 720 - 24 - History.INSET - History.BAR_WIDTH)
		end)

		it("formats the character of a row and names it first in the tooltip", function()
			assert.is_nil(History.FormatRow(full(), fakeDate).character)
			assert.are.equal("Alt-Realm", History.FormatRow(full(), fakeDate, "Alt-Realm").character)
			assert.are.equal("-", History.FormatRow(full(), fakeDate, "").character)
			assert.are.equal("A||B", History.FormatRow(full(), fakeDate, "A|B").character)
			local _, lines = History.TooltipLines(full(), fakeDate, "Alt-Realm")
			assert.are.same({ "Character", "Alt-Realm" }, lines[1])
			local _, plainLines = History.TooltipLines(full(), fakeDate)
			assert.are.equal("Result", plainLines[1][1])
		end)

		it("does not sort by the Character column", function()
			local state = { column = "date", descending = true, offset = 4 }
			assert.are.same(state, History.NextSort(state, "character"))
			assert.is_nil(History.HeaderCaret("character", state))
			-- Its tooltip does not offer a sort either.
			assert.are.same({ "Who played it", {} }, { History.HeaderHint("character") })
		end)

		it("toggles the sort: same column reverses, another starts in its default direction", function()
			local state = { column = "date", descending = true, offset = 9 }
			local next = History.NextSort(state, "date")
			assert.are.same({ column = "date", descending = false, offset = 0 }, next)
			assert.are.same({ column = "date", descending = true, offset = 0 }, History.NextSort(next, "date"))
			assert.are.same({ column = "map", descending = false, offset = 0 }, History.NextSort(state, "map"))
			assert.are.same({ column = "honor", descending = true, offset = 0 }, History.NextSort(state, "honor"))
			assert.are.same(state, History.NextSort(state, "nope"))
			assert.are.equal(9, state.offset) -- the input is not modified
		end)

		it("defaults to date, newest first", function()
			assert.are.same({ column = "date", descending = true, offset = 0 }, History.state)
		end)

		it("puts a caret on the active header only, pointing the way it sorts", function()
			local state = { column = "kb", descending = true }
			assert.are.equal("down", History.HeaderCaret("kb", state))
			assert.are.equal("up", History.HeaderCaret("kb", { column = "kb", descending = false }))
			assert.is_nil(History.HeaderCaret("map", state))
			assert.is_nil(History.HeaderCaret("kb", nil))
		end)

		it("spells out a header in its tooltip and says a click sorts", function()
			assert.are.same({ "Killing blows", { History.SORT_HINT } }, { History.HeaderHint("kb") })
			assert.are.same({ "Honorable kills", { History.SORT_HINT } }, { History.HeaderHint("hk") })
			assert.are.same({ "nope", {} }, { History.HeaderHint("nope") })
		end)

		it("clamps the scroll offset at both ends", function()
			assert.are.equal(0, History.ClampOffset(-5, 30, 15))
			assert.are.equal(15, History.ClampOffset(99, 30, 15))
			assert.are.equal(7, History.ClampOffset(7, 30, 15))
			assert.are.equal(0, History.ClampOffset(3, 10, 15))
			assert.are.equal(0, History.ClampOffset(3, 0, 15))
			assert.are.equal(0, History.ClampOffset(nil, 30, 15))
			assert.are.equal(2, History.ClampOffset(2.7, 30, 15))
		end)

		it("sizes the scroll thumb, and hides it when every row fits", function()
			assert.is_nil(History.ThumbLayout(0, 15, 15, 300))
			assert.is_nil(History.ThumbLayout(0, 0, 15, 300))
			local height, top = History.ThumbLayout(0, 30, 15, 300)
			assert.are.equal(150, height)
			assert.are.equal(0, top)
			local _, lastTop = History.ThumbLayout(15, 30, 15, 300)
			assert.are.equal(150, lastTop)
			height = History.ThumbLayout(0, 10000, 15, 300)
			assert.are.equal(History.MIN_THUMB, height)
		end)

		it("fits at most MAX_ROWS rows", function()
			assert.are.equal(History.MAX_ROWS, History.VisibleRows(1000))
			assert.are.equal(5, History.VisibleRows(History.HEADER_HEIGHT + 5 * History.ROW_HEIGHT + 3))
			assert.are.equal(1, History.VisibleRows(0))
		end)
	end)

	describe("tab", function()
		local game, ns, History, tip

		local function start(matches)
			game.setGlobal("BGLedgerDB", { schemaVersion = 2, chars = { [KEY] = { matches = matches } } })
			ns = helper.load(FILES)
			History = ns.History
			game.fire("ADDON_LOADED", "BGLedger")
			game.global("SlashCmdList").BGLEDGER("show")
			ns.Window.Select("history")
		end

		-- The pooled rows: the Buttons whose OnEnter shows a match.
		local function pool()
			local rows = {}
			for _, frame in ipairs(game.frames) do
				if frame.kind == "Button" and frame.cells ~= nil then
					rows[#rows + 1] = frame
				end
			end
			return rows
		end

		local function shownMaps()
			local maps = {}
			for _, row in ipairs(pool()) do
				if row:IsShown() then
					maps[#maps + 1] = row.cells.map.text
				end
			end
			return maps
		end

		local function headerButton(label)
			for _, frame in ipairs(game.frames) do
				if frame.kind == "Button" and frame.label ~= nil and frame.label.text == label then
					return frame
				end
			end
			return nil
		end

		local function numbered(n)
			local matches = {}
			for i = 1, n do
				matches[i] = full({ map = "M" .. i, endedAt = 1000 + i, duration = i })
			end
			return matches
		end

		before_each(function()
			game = helper.stubGame()
			game.setGlobal("UnitName", function()
				return "Tester"
			end)
			game.setGlobal("GetRealmName", function()
				return "Realm"
			end)
			game.setGlobal("date", fakeDate)
			tip = { lines = {} }
			function tip.SetOwner(_, owner)
				tip.owner = owner
			end
			function tip.ClearLines()
				tip.lines = {}
			end
			function tip.AddLine(_, text)
				tip.lines[#tip.lines + 1] = text
			end
			function tip.AddDoubleLine(_, left, right)
				tip.lines[#tip.lines + 1] = left .. "=" .. right
			end
			function tip.Show()
				tip.shown = true
			end
			function tip.Hide()
				tip.shown = false
			end
			function tip.IsOwned(_, owner)
				return tip.owner == owner
			end
			game.setGlobal("GameTooltip", tip)
		end)

		after_each(function()
			for _, name in ipairs({ "UnitName", "GetRealmName", "date", "GameTooltip" }) do
				game.setGlobal(name, nil)
			end
			game.restore()
		end)

		it("shows one match with its cells", function()
			start({ full() })
			assert.are.same({ "Warsong Gulch" }, shownMaps())
			local row = pool()[1]
			assert.are.equal("12:05", row.cells.duration.text)
			assert.are.equal("t1725", row.cells.date.text)
			local date = headerButton("Date")
			assert.are.equal("Date", date.label.text)
			assert.is_true(date.caret:IsShown())
			assert.are.equal("down", date.caret.direction)
			assert.is_false(headerButton("Map").caret:IsShown())
		end)

		it("opens every row with a strip in the colour of its result", function()
			start({ full({ result = "loss", endedAt = 3000 }), full({ result = "win", endedAt = 2000 }) })
			local rows = pool()
			local loss, win = { ns.ColorRGBA("loss") }, { ns.ColorRGBA("win") }
			assert.are.same(loss, rows[1].strip.color)
			assert.are.same(win, rows[2].strip.color)
		end)

		it("names a header's column on hover", function()
			start({ full() })
			local kb = headerButton("KB")
			kb.scripts.OnEnter(kb)
			assert.is_true(tip.shown)
			assert.are.equal("Killing blows", tip.lines[1])
			assert.are.equal(History.SORT_HINT, tip.lines[2])
			kb.scripts.OnLeave(kb)
			assert.is_false(tip.shown)
		end)

		it("reuses a fixed pool for 40 matches, newest first, and clamps the scroll", function()
			start(numbered(40))
			local frames = #game.frames
			assert.are.equal(History.MAX_ROWS, #pool())
			local maps = shownMaps()
			assert.are.equal(History.MAX_ROWS, #maps)
			assert.are.equal("M40", maps[1])

			History.Scroll(1) -- up at the top: stays
			assert.are.equal("M40", shownMaps()[1])
			History.Scroll(-1)
			assert.are.equal("M37", shownMaps()[1])
			for _ = 1, 20 do
				History.Scroll(-1)
			end
			maps = shownMaps()
			assert.are.equal("M" .. History.MAX_ROWS, maps[1])
			assert.are.equal("M1", maps[#maps])
			assert.are.equal(frames, #game.frames) -- no frame created while scrolling
		end)

		it("sorts by a clicked header and reverses on a second click", function()
			start(numbered(3))
			local duration = headerButton("Duration")
			duration.scripts.OnClick(duration)
			assert.are.same({ "M3", "M2", "M1" }, shownMaps())
			assert.are.equal("down", duration.caret.direction)
			assert.is_true(duration.caret:IsShown())
			assert.is_false(headerButton("Date").caret:IsShown())
			duration.scripts.OnClick(duration)
			assert.are.same({ "M1", "M2", "M3" }, shownMaps())
			assert.are.equal("up", duration.caret.direction)
		end)

		it("shows the rows the window's filter keeps", function()
			start(numbered(5))
			ns.Window.SetMatchFilter(function(matches)
				return { matches[2] }
			end)
			assert.are.same({ "M2" }, shownMaps())
		end)

		it("shows the full record on hover and hides it on leave", function()
			start({ full() })
			local row = pool()[1]
			row.scripts.OnEnter(row)
			assert.is_true(tip.shown)
			assert.are.equal(row, tip.owner)
			assert.are.equal("Warsong Gulch", tip.lines[1])
			local all = table.concat(tip.lines, "\n")
			assert.truthy(string.find(all, "Start=t1000", 1, true))
			assert.truthy(string.find(all, "Faction=Alliance", 1, true))
			assert.truthy(string.find(all, "Winner (raw)=1", 1, true))
			row.scripts.OnLeave(row)
			assert.is_false(tip.shown)
		end)

		it("hides the tooltip when the hovered row is hidden without OnLeave", function()
			start({ full() })
			local row = pool()[1]
			row.scripts.OnEnter(row)
			assert.is_true(tip.shown)
			row.scripts.OnHide(row) -- the window closed or the tab changed under the cursor
			assert.is_false(tip.shown)
		end)

		it("shows a Character column in the account scope, and hides it again", function()
			game.setGlobal("BGLedgerDB", {
				schemaVersion = 2,
				chars = {
					[KEY] = { matches = { full({ map = "Mine", endedAt = 2000 }) } },
					["Alt-Realm"] = { matches = { full({ map = "Alt", endedAt = 3000 }) } },
				},
			})
			ns = helper.load(FILES)
			History = ns.History
			game.fire("ADDON_LOADED", "BGLedger")
			game.global("SlashCmdList").BGLEDGER("show")
			ns.Window.Select("history")
			-- The column header.
			local function characterHeader()
				for _, frame in ipairs(game.frames) do
					if
						frame.kind == "Button"
						and frame.label ~= nil
						and frame.label.text == "Character"
						and frame.parent.parent ~= game.global("UIParent")
						and frame:IsShown()
					then
						return frame
					end
				end
				return nil
			end
			assert.are.same({ "Mine" }, shownMaps())
			assert.is_nil(characterHeader())

			ns.Window.SetScope("account")
			assert.are.same({ "Alt", "Mine" }, shownMaps())
			local header = characterHeader()
			assert.is_not_nil(header)
			assert.is_true(header:IsShown())
			local rows = pool()
			assert.are.equal("Alt-Realm", rows[1].cells.character.text)
			assert.are.equal(KEY, rows[2].cells.character.text)
			assert.is_true(rows[1].cells.character:IsVisible())
			-- Sorting by date the other way keeps each row's character.
			local date = headerButton("Date")
			date.scripts.OnClick(date)
			assert.are.same({ "Mine", "Alt" }, shownMaps())
			assert.are.equal(KEY, rows[1].cells.character.text)
			rows[1].scripts.OnEnter(rows[1])
			assert.are.equal("Character=" .. KEY, tip.lines[2])
			rows[1].scripts.OnLeave(rows[1])
			-- The Character header does not sort.
			assert.is_nil(header.scripts.OnClick)

			ns.Window.SetScope("character")
			assert.are.same({ "Mine" }, shownMaps())
			assert.is_false(header:IsShown())
			assert.is_false(rows[1].cells.character:IsShown())
			rows[1].scripts.OnEnter(rows[1])
			assert.are.equal("Result=Win", tip.lines[2])
			assert.are.same({}, game.errors)
		end)

		it("works without a game tooltip", function()
			game.setGlobal("GameTooltip", nil)
			start({ full() })
			local row = pool()[1]
			row.scripts.OnEnter(row)
			row.scripts.OnLeave(row)
			assert.are.same({}, game.errors)
		end)
	end)
end)
