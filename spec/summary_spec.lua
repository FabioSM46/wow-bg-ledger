local helper = require("spec.helper")

-- Views/Summary.lua: the pure Data / Rows pair against Chat.Collect, then the tab in the
-- window against stubbed frames.
describe("Summary", function()
	local FILES = {
		"Core.lua",
		"Logic/Result.lua",
		"Logic/Stats.lua",
		"Logic/TurnInStats.lua",
		"Logic/Records.lua",
		"Logic/Form.lua",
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
		"Views/Chat.lua",
		"Views/Summary.lua",
	}
	local KEY = "Tester-Realm"
	local game, ns, Summary, Chat

	-- Monday 2026-11-23 12:00:00 as seen by date("*t"): wday 2 = Monday.
	local NOW = 1000000
	local DATE = { year = 2026, month = 11, day = 23, wday = 2, hour = 12, min = 0, sec = 0 }
	local TODAY = NOW - 12 * 3600

	local function settings()
		return { marks = { win = 3, draw = 1, loss = 1, left = 0 }, winrateCountsDrawsAndLeaves = true }
	end

	local function match(map, result, endedAt, honor)
		return {
			map = map,
			startedAt = endedAt - 600,
			endedAt = endedAt,
			result = result,
			honorBefore = 100,
			honorAfter = 100 + (honor or 0),
		}
	end

	local function fixture()
		return {
			match("Warsong Gulch", "win", TODAY + 10, 50),
			match("Warsong Gulch", "loss", TODAY - 86400, 20),
			match("Arathi Basin", "draw", TODAY - 30 * 86400, 0),
			match("Arathi Basin", "left", TODAY - 30 * 86400, 0),
			match("Warsong Gulch", "win", TODAY + 20, 30),
		}
	end

	local function ctx(matches, filtered)
		return { matches = matches, filtered = filtered or matches, settings = settings(), now = NOW }
	end

	-- A turn-in record (issue #69): 3 marks, honor and reputation by faction.
	local function turnin(at, honor, reputation, marks)
		return { at = at, questId = 9001, marks = marks or { [101] = 3 }, honor = honor, reputation = reputation }
	end

	-- Today, earlier this week (Monday is today: last week then) and long ago.
	local function turnins()
		return {
			turnin(TODAY + 10, 75, { [501] = 100 }),
			turnin(TODAY - 3 * 86400, 75, { [501] = 50, [502] = 20 }, { [102] = 3 }),
			turnin(TODAY - 30 * 86400, nil, nil),
		}
	end

	local NAMES = { marks = { [101] = "Alpha Mark" }, factions = { [501] = "Alpha League", [502] = "Beta Riders" } }

	-- The texts of a row: label first, then each cell.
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
		game.setGlobal("date", function()
			return DATE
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
		Summary, Chat = ns.Summary, ns.Chat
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
			local own = assert(position["Views/Summary.lua"])
			for _, dependency in ipairs({
				"Logic/Records.lua",
				"Logic/Form.lua",
				"Logic/TurnInStats.lua",
				"Views/Window.lua",
				"Views/History.lua",
				"Views/Chat.lua",
			}) do
				assert.is_true((position[dependency] or math.huge) < own, dependency)
			end
		end)
	end)

	describe("Data", function()
		before_each(function()
			start(nil)
		end)

		it("is exactly what /bgl collects when no filter is in use", function()
			local matches = fixture()
			local expected = Chat.Collect(matches, nil, settings(), NOW, DATE)
			local data = Summary.Data(ctx(matches), DATE)
			assert.are.same(expected.total, data.total)
			assert.are.same(expected.byMap, data.byMap)
			assert.are.same(expected.today, data.today)
			assert.are.same(expected.week, data.week)
			assert.are.same(expected.total, data.allTime)
			assert.is_false(data.filtered)
		end)

		it("uses the filtered matches for the total and the maps, all matches for the periods", function()
			local matches = fixture()
			local shown = { matches[3], matches[4] }
			local all = Chat.Collect(matches, nil, settings(), NOW, DATE)
			local only = Chat.Collect(shown, nil, settings(), NOW, DATE)
			local data = Summary.Data(ctx(matches, shown), DATE)
			assert.are.same(only.total, data.total)
			assert.are.same(only.byMap, data.byMap)
			assert.are.same(all.today, data.today)
			assert.are.same(all.week, data.week)
			assert.are.same(all.total, data.allTime)
			assert.is_true(data.filtered)
		end)

		it("leaves out today and this week when the period bounds cannot be computed", function()
			local data = Summary.Data(ctx(fixture()), nil)
			assert.is_nil(data.today)
			assert.is_nil(data.week)
			assert.are.equal(5, data.allTime.games)
		end)

		it("does not modify the matches", function()
			local matches = fixture()
			local before = helper.copy(matches)
			Summary.Data(ctx(matches, { matches[1] }), DATE)
			assert.are.same(before, matches)
		end)
	end)

	describe("TurnInData", function()
		before_each(function()
			start(nil)
		end)

		it("is nil with no turn-in, so no empty block is drawn", function()
			assert.is_nil(Summary.TurnInData({}, NOW, DATE, NAMES))
			assert.is_nil(Summary.TurnInData(nil, NOW, DATE, NAMES))
			local c = ctx(fixture())
			assert.is_nil(Summary.Data(c, DATE).turnins)
			assert.is_nil(Summary.Layout(Summary.Data(c, DATE)).turnins)
		end)

		it("reads every number from Logic/TurnInStats.lua", function()
			local list = turnins()
			local periods = ns.TurnInStats.Periods(list, NOW, DATE)
			local data = Summary.TurnInData(list, NOW, DATE, NAMES)
			assert.are.equal(1, periods.today.count)
			assert.are.equal(9, ns.TurnInStats.MarkTotal(periods.all.marks))
			assert.are.same({
				{ "Today", "1 turn-in, 75 honor, 3 marks" },
				{ "This week", "1 turn-in, 75 honor, 3 marks" },
				{ "All time", "3 turn-ins, 150 honor, 9 marks" },
			}, data.periods)
			assert.are.equal("Alpha League +150, Beta Riders +20", data.reputation)
			assert.are.same({
				title = "Mark turn-ins",
				lines = {
					{ "Today", "1 turn-in, 75 honor, 3 marks" },
					{ "This week", "1 turn-in, 75 honor, 3 marks" },
					{ "All time", "3 turn-ins, 150 honor, 9 marks" },
					{ "Alpha Mark", "6" },
					{ "Mark 102", "3" },
					{ "Alpha League", "+150" },
					{ "Beta Riders", "+20" },
				},
			}, data.tip)
		end)

		it("falls back to the IDs without names and leaves out what is unknown", function()
			local data = Summary.TurnInData({ turnin(TODAY - 30 * 86400, nil, { [501] = 5 }) }, NOW, nil, nil)
			-- No period bounds: only all time; no honor reported: no honor part.
			assert.are.same({ { "All time", "1 turn-in, 3 marks" } }, data.periods)
			assert.are.equal("Faction 501 +5", data.reputation)
			assert.are.same({ "Mark 101", "3" }, data.tip.lines[2])
			data = Summary.TurnInData({ turnin(TODAY, 75, nil) }, NOW, DATE, NAMES)
			assert.is_nil(data.reputation)
			assert.are.equal(3, #data.periods)
		end)

		it("comes from ctx.turnins, whatever the match filter", function()
			local matches = fixture()
			local c = ctx(matches, { matches[1] })
			c.turnins = turnins()
			local data = Summary.Data(c, DATE, nil, nil, NAMES)
			assert.are.same(Summary.TurnInData(c.turnins, NOW, DATE, NAMES), data.turnins)
		end)

		it("does not modify the turn-ins", function()
			local list = turnins()
			local before = helper.copy(list)
			Summary.TurnInData(list, NOW, DATE, NAMES)
			assert.are.same(before, list)
		end)

		it("reaches the layout as it is", function()
			local c = ctx(fixture())
			c.turnins = turnins()
			local data = Summary.Data(c, DATE, nil, nil, NAMES)
			assert.are.equal(data.turnins, Summary.Layout(data).turnins)
		end)
	end)

	describe("Tiles", function()
		before_each(function()
			start(nil)
		end)

		local function tile(tiles, caption)
			for _, entry in ipairs(tiles) do
				if entry.caption == caption then
					return entry
				end
			end
			return nil
		end

		it("shows the main numbers of the matches the filters keep", function()
			local data = Summary.Data(ctx(fixture()), DATE)
			local tiles = Summary.Tiles(data.total, data.filtered)
			assert.are.equal(5, #tiles)
			assert.are.equal("5", tile(tiles, "Matches").value)
			assert.is_nil(tile(tiles, "Matches").note)
			assert.are.equal("40%", tile(tiles, "Winrate").value)
			assert.are.equal("100", tile(tiles, "Honor gained").value)
			assert.are.equal("8", tile(tiles, "Marks").value)
		end)

		it("paints wins and losses in their colours and notes draws and early leaves", function()
			local data = Summary.Data(ctx(fixture()), DATE)
			local record = tile(Summary.Tiles(data.total, false), "Wins / Losses")
			assert.are.equal("|c" .. ns.Colors.win .. "2|r / |c" .. ns.Colors.loss .. "1|r", record.value)
			assert.are.equal("1 draw, 1 left", record.note)
			local wins = { match("Warsong Gulch", "win", TODAY, 10) }
			assert.is_nil(tile(Summary.Tiles(Summary.Data(ctx(wins), DATE).total, false), "Wins / Losses").note)
		end)

		it("marks the matches as a selection when a filter keeps only some", function()
			local matches = fixture()
			local data = Summary.Data(ctx(matches, { matches[1] }), DATE)
			local first = Summary.Tiles(data.total, data.filtered)[1]
			assert.are.equal("1", first.value)
			assert.are.equal("filtered", first.note)
		end)

		it("shows - for what a summary does not have", function()
			local tiles = Summary.Tiles({}, false)
			assert.are.equal("-", tile(tiles, "Matches").value)
			assert.are.equal("-", tile(tiles, "Winrate").value)
			assert.are.equal("-", tile(Summary.Tiles(nil, false), "Marks").value)
		end)
	end)

	describe("Layout", function()
		before_each(function()
			start(nil)
		end)

		local function all(rows)
			local out = {}
			for i, row in ipairs(rows) do
				out[i] = texts(row)
			end
			return out
		end

		it("shows the numbers /bgl prints", function()
			local layout = Summary.Layout(Summary.Data(ctx(fixture()), DATE, 16412))
			assert.are.same({
				{ "", "Games", "W", "L", "D", "Left", "Winrate", "Honor", "Marks" },
				{ "Today", "2", "2", "0", "0", "0", "100%", "80", "6" },
				{ "This week", "2", "2", "0", "0", "0", "100%", "80", "6" },
				{ "All time", "5", "2", "1", "1", "1", "40%", "100", "8" },
			}, all(layout.periods))
			assert.are.same({
				{ "Map", "Games", "W", "L", "D", "Left", "Winrate" },
				{ "Warsong Gulch", "3", "2", "1", "", "", "67%" },
				{ "Arathi Basin", "2", "0", "0", "1", "1", "0%" },
			}, all(layout.maps))
			assert.is_true(layout.periods[1].header)
			assert.is_true(layout.maps[1].header)
		end)

		it("notes the game's honor total next to the period title, - when unreadable", function()
			local layout = Summary.Layout(Summary.Data(ctx(fixture()), DATE, 250))
			assert.are.equal("Honor now: 250", layout.periodNote)
			assert.are.equal(Chat.HonorNowLine(250), layout.periodNote)
			assert.are.equal("Honor now: -", Summary.Layout(Summary.Data(ctx(fixture()), DATE, nil)).periodNote)
		end)

		it("says the periods ignore the filters only while a filter keeps some matches out", function()
			local matches = fixture()
			assert.are.equal(Summary.PERIOD_TITLE, Summary.Layout(Summary.Data(ctx(matches), DATE)).periodTitle)
			local layout = Summary.Layout(Summary.Data(ctx(matches, { matches[1] }), DATE))
			assert.are.equal(Summary.PERIOD_TITLE_FILTERED, layout.periodTitle)
			-- The periods still count every match; the maps only the filtered ones.
			assert.are.equal("5", layout.periods[#layout.periods].cells[1].text)
			assert.are.same({ "Warsong Gulch", "1", "1", "0", "", "", "100%" }, texts(layout.maps[2]))
			assert.are.equal(2, #layout.maps)
		end)

		it("leaves out today and this week without a readable clock", function()
			local layout = Summary.Layout(Summary.Data(ctx(fixture()), nil))
			assert.are.same({ "", "All time" }, { layout.periods[1].label, layout.periods[2].label })
			assert.are.equal(2, #layout.periods)
		end)

		it("colours only the result counts", function()
			local layout = Summary.Layout(Summary.Data(ctx(fixture()), DATE))
			local colors = {}
			for i, cell in ipairs(layout.periods[2].cells) do
				colors[i] = cell.color
			end
			assert.are.same({ "text", "win", "loss", "neutral", "neutral", "text", "text", "text" }, colors)
			assert.are.equal("muted", layout.periods[1].cells[1].color)
		end)

		it("shows - for a winrate that cannot be computed", function()
			local unusual = settings()
			unusual.winrateCountsDrawsAndLeaves = false
			local c = ctx({ match("Arathi Basin", "draw", TODAY + 10, 0) })
			c.settings = unusual
			local layout = Summary.Layout(Summary.Data(c, DATE))
			assert.are.equal("-", layout.periods[2].cells[6].text)
			assert.are.equal("-", layout.maps[2].cells[6].text)
			assert.are.equal("-", layout.tiles[2].value)
		end)

		it("shows a count missing from a summary as blank", function()
			local data = Summary.Data(ctx(fixture()), DATE)
			data.allTime.honor = nil
			local layout = Summary.Layout(data)
			assert.are.equal("", layout.periods[#layout.periods].cells[7].text)
		end)

		it("escapes a pipe in a map name", function()
			local layout = Summary.Layout(Summary.Data(ctx({ match("A|B", "win", TODAY, 0) }), DATE))
			assert.are.equal("A||B", layout.maps[2].label)
		end)

		local function manyMaps(n)
			local matches = {}
			for i = 1, n do
				matches[i] = match(string.format("Map %02d", i), "win", TODAY + i, 10)
			end
			return matches
		end

		it("lists every map without a height", function()
			local layout = Summary.Layout(Summary.Data(ctx(manyMaps(30)), DATE))
			assert.are.equal(31, #layout.maps)
		end)

		it("folds the maps that do not fit under the records into one line, like /bgl", function()
			local data = Summary.Data(ctx(manyMaps(30)), DATE)
			local _, height = ns.Window.ContentSize()
			local layout = Summary.Layout(data, height)
			local last = layout.maps[#layout.maps]
			assert.is_true(last.fold)
			assert.are.same({}, last.cells)
			local listed = #layout.maps - 2
			assert.are.equal(string.format("...and %d more maps", 30 - listed), last.label)
			assert.is_true(listed >= 3)

			-- The map table and the records under it end inside the content frame.
			local records = #data.form.records
			assert.is_true(records > 0)
			local bottom = layout.columnsTop
				+ ns.Widgets.SECTION_HEIGHT
				+ #layout.maps * Summary.ROW_HEIGHT
				+ Summary.GAP
				+ ns.Widgets.SECTION_HEIGHT
				+ records * Summary.SMALL_ROW_HEIGHT
			assert.is_true(bottom <= height)
		end)

		it("folds one map as a singular and keeps at least one line", function()
			local data = Summary.Data(ctx(manyMaps(3)), DATE)
			-- Room for the header and two lines: two maps would fit, three do not.
			local height = Summary.Layout(data).columnsTop
				+ ns.Widgets.SECTION_HEIGHT
				+ 3 * Summary.ROW_HEIGHT
				+ Summary.GAP
				+ ns.Widgets.SECTION_HEIGHT
				+ #data.form.records * Summary.SMALL_ROW_HEIGHT
			local layout = Summary.Layout(data, height)
			assert.are.equal(3, #layout.maps)
			assert.are.equal("...and 2 more maps", layout.maps[3].label)
			layout = Summary.Layout(data, 10)
			assert.are.equal(2, #layout.maps)
			assert.are.equal("...and 3 more maps", layout.maps[2].label)
		end)

		it("fits the right column in the content frame with every section drawn", function()
			local c = ctx(fixture())
			c.turnins = turnins()
			local data = Summary.Data(c, DATE, nil, nil, NAMES)
			local _, height = ns.Window.ContentSize()
			local layout = Summary.Layout(data, height)
			local bottom = layout.columnsTop
				+ ns.Widgets.SECTION_HEIGHT -- Form
				+ Summary.SQUARE
				+ Summary.GAP
				+ #data.form.streaks * Summary.SMALL_ROW_HEIGHT
				+ Summary.GAP
				+ ns.Widgets.SECTION_HEIGHT -- Mark turn-ins
				+ (#data.turnins.periods + 1) * Summary.SMALL_ROW_HEIGHT
			assert.is_true(bottom <= height)
			-- The two columns do not overlap.
			local width = ns.Window.ContentSize()
			local mapsWidth = Summary.MAP_LABEL_WIDTH
			for _, column in ipairs(Summary.MAP_COLUMN_WIDTHS) do
				mapsWidth = mapsWidth + column
			end
			assert.are.equal(#Summary.MAP_COLUMNS, #Summary.MAP_COLUMN_WIDTHS)
			assert.is_true(mapsWidth + Summary.GAP <= width - Summary.RIGHT_WIDTH)
			assert.is_true(Summary.LABEL_WIDTH + #Summary.COLUMNS * Summary.COLUMN_WIDTH <= width)
		end)
	end)

	describe("FormData", function()
		before_each(function()
			start(nil)
		end)

		-- A stand-in for the game's date: "D<t>" for the record date, "T<t>" otherwise.
		local function dateFn(format, timestamp)
			if format == "%Y-%m-%d" then
				return "D" .. timestamp
			end
			return "T" .. timestamp
		end

		local function colors(form)
			local out = {}
			for i, square in ipairs(form.strip) do
				out[i] = square.color
			end
			return out
		end

		it("is nil with no match, or no match with a result", function()
			assert.is_nil(Summary.FormData({}, settings(), dateFn))
			assert.is_nil(Summary.FormData({ { map = "Warsong Gulch", endedAt = TODAY } }, settings(), dateFn))
			assert.is_nil(Summary.Data(ctx({}), DATE).form)
		end)

		it("strips the results oldest first, coloured by state, with map, result and date on hover", function()
			local form = Summary.FormData(fixture(), settings(), dateFn)
			-- Time order: the Arathi draw and leave (same end, list order), the loss, two wins.
			assert.are.same({ "neutral", "neutral", "loss", "win", "win" }, colors(form))
			local last = form.strip[5]
			assert.are.equal("Warsong Gulch", last.title)
			assert.are.same({ { "Result", "Win" }, { "Date", "T" .. (TODAY + 20) } }, last.lines)
			assert.are.same({ "Result", "Left" }, form.strip[2].lines[1])
		end)

		it("shows only the last Summary.STRIP results", function()
			local matches = {}
			for i = 1, 12 do
				matches[i] = match("Warsong Gulch", i <= 2 and "loss" or "win", TODAY + i, 0)
			end
			local form = Summary.FormData(matches, settings(), dateFn)
			assert.are.equal(Summary.STRIP, #form.strip)
			assert.are.equal("win", form.strip[1].color)
			assert.are.equal("T" .. (TODAY + 3), form.strip[1].lines[2][2])
		end)

		it("shows the last-20 winrate and the streaks from Logic/Form.lua", function()
			local form = Summary.FormData(fixture(), settings(), dateFn)
			assert.are.equal("Last 20: 40%", form.recent)
			assert.are.same({
				{ "Current streak", "2 wins" },
				{ "Longest win streak", "2 wins" },
				{ "Longest loss streak", "1 loss" },
			}, form.streaks)
		end)

		it("says none after a draw or an early leave, and - for a streak that never happened", function()
			local matches = { match("Arathi Basin", "loss", TODAY, 0), match("Arathi Basin", "left", TODAY + 1, 0) }
			local form = Summary.FormData(matches, settings(), dateFn)
			assert.are.same({
				{ "Current streak", "none" },
				{ "Longest win streak", "-" },
				{ "Longest loss streak", "1 loss" },
			}, form.streaks)
		end)

		it("shows - for a winrate that cannot be computed", function()
			local strict = settings()
			strict.winrateCountsDrawsAndLeaves = false
			local form = Summary.FormData({ match("Arathi Basin", "draw", TODAY, 0) }, strict, dateFn)
			assert.are.equal("Last 20: -", form.recent)
		end)

		it("lists the records of Logic/Records.lua with the record date", function()
			local matches = fixture()
			matches[1].duration = 1514
			matches[2].duration = 300
			matches[1].score = { honorableKills = 12, killingBlows = 4 }
			local form = Summary.FormData(matches, settings(), dateFn)
			local began = matches[1].startedAt
			assert.are.same({
				"Longest match: 25m 14s - Warsong Gulch, D" .. began,
				"Shortest match: 5m 00s - Warsong Gulch, D" .. matches[2].startedAt,
				"Most honor: 50 - Warsong Gulch, D" .. began,
				"Most honorable kills: 12 - Warsong Gulch, D" .. began,
				"Most killing blows: 4 - Warsong Gulch, D" .. began,
			}, form.records)
		end)

		it("leaves the date out without a date function, and escapes a pipe", function()
			local form = Summary.FormData({ match("A|cffB", "win", TODAY, 7) }, settings(), nil)
			assert.are.same({ "Most honor: 7 - A||cffB" }, form.records)
			assert.are.equal("A||cffB", form.strip[1].title)
			assert.are.equal("-", form.strip[1].lines[2][2])
		end)

		it("follows the filter: Summary.Data reads the filtered matches", function()
			local matches = fixture()
			local data = Summary.Data(ctx(matches, { matches[2] }), DATE, nil, dateFn)
			assert.are.same({ "loss" }, colors(data.form))
			assert.are.equal("Last 20: 0%", data.form.recent)
		end)

		it("does not modify the matches", function()
			local matches = fixture()
			local before = helper.copy(matches)
			Summary.FormData(matches, settings(), dateFn)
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

		it("registers the summary tab and draws the numbers in the window", function()
			start(store(fixture()))
			ns.Window.Show()
			ns.Window.Select("summary")
			local text = shown()
			assert.truthy(text:find("All time", 1, true))
			assert.truthy(text:find("Warsong Gulch", 1, true))
			assert.truthy(text:find("40%", 1, true))
			assert.truthy(text:find("Honor now: -", 1, true))
			assert.are.same({}, game.errors)
		end)

		it("draws the honor total read through Tracker.ReadHonor", function()
			start(store(fixture()))
			ns.Tracker = {
				ReadHonor = function()
					return 16412
				end,
			}
			ns.Window.Show()
			ns.Window.Select("summary")
			assert.truthy(shown():find("Honor now: 16412", 1, true))
			assert.are.same({}, game.errors)
		end)

		-- The hover areas of the Form section that are shown, in creation order.
		local function areas()
			local out = {}
			for _, frame in ipairs(game.frames) do
				-- The title bar's scope button (a child of the window itself) is not one.
				local inTab = frame.parent ~= nil and frame.parent.parent ~= game.global("UIParent")
				if frame.scripts.OnEnter ~= nil and inTab and frame:IsVisible() then
					out[#out + 1] = frame
				end
			end
			return out
		end

		it("draws the Form section and shows a square's result on hover", function()
			local tip = { lines = {} }
			function tip.SetOwner(self, owner)
				self.owner = owner
			end
			function tip.ClearLines(self)
				self.lines = {}
			end
			function tip.AddLine(self, text)
				self.lines[#self.lines + 1] = text
			end
			function tip.AddDoubleLine(self, left, right)
				self.lines[#self.lines + 1] = left .. "=" .. right
			end
			function tip.Show(self)
				self.shown = true
			end
			function tip.Hide(self)
				self.shown = false
			end
			function tip.IsOwned(self, owner)
				return self.owner == owner
			end
			game.setGlobal("GameTooltip", tip)
			local matches = fixture()
			matches[1].duration = 1514
			start(store(matches))
			ns.Window.Show()
			ns.Window.Select("summary")
			local text = shown()
			assert.truthy(text:find("Form", 1, true))
			assert.truthy(text:find("Last 20: 40%", 1, true))
			assert.truthy(text:find("Current streak", 1, true))
			assert.truthy(text:find("2 wins", 1, true))
			assert.truthy(text:find("Records", 1, true))
			assert.truthy(text:find("Longest match: 25m 14s - Warsong Gulch", 1, true))

			local hover = areas()
			-- Five squares and two record areas (longest match and most honor; the shortest is
			-- the same match).
			assert.are.equal(8, #hover)
			local r, g, b, a = ns.ColorRGBA("win")
			assert.are.same({ r, g, b, a }, hover[5].texture.color)
			hover[5].scripts.OnEnter(hover[5])
			assert.is_true(tip.shown)
			assert.are.equal("Warsong Gulch", tip.lines[1])
			assert.are.equal("Result=Win", tip.lines[2])
			hover[5].scripts.OnLeave(hover[5])
			assert.is_false(tip.shown)
			hover[#hover].scripts.OnEnter(hover[#hover])
			assert.truthy(tip.lines[1]:find("^Most honor: 50 %- Warsong Gulch"))
			game.setGlobal("GameTooltip", nil)
			assert.are.same({}, game.errors)
		end)

		it("hides the squares and records left over after a filter", function()
			local matches = fixture()
			start(store(matches))
			ns.Window.Show()
			ns.Window.Select("summary")
			local before = #areas()
			ns.Window.SetMatchFilter(function(list)
				return { list[3] }
			end)
			-- One square and one record: the draw's honor (0) is the only record it holds.
			assert.is_true(before > 2)
			assert.are.equal(2, #areas())
			assert.are.same({}, game.errors)
		end)

		it("hides the lines of an earlier build when the tab registers again", function()
			start(store(fixture()))
			ns.Window.Show()
			ns.Window.Select("summary")
			local before = shown()
			-- Window.RegisterTab keeps the content frame, so build runs again on it.
			ns.Window.RegisterTab("summary", ns.Summary.Build, ns.Summary.Refresh)
			assert.are.equal(before, shown())
			assert.are.same({}, game.errors)
		end)

		local function tooltipStub()
			local tip = { lines = {} }
			function tip.SetOwner(self, owner)
				self.owner = owner
			end
			function tip.ClearLines(self)
				self.lines = {}
			end
			function tip.AddLine(self, text)
				self.lines[#self.lines + 1] = text
			end
			function tip.AddDoubleLine(self, left, right)
				self.lines[#self.lines + 1] = left .. "=" .. right
			end
			function tip.Show(self)
				self.shown = true
			end
			function tip.Hide(self)
				self.shown = false
			end
			function tip.IsOwned(self, owner)
				return self.owner == owner
			end
			return tip
		end

		local function storeWithTurnIns(own, other)
			return {
				schemaVersion = 7, -- the first version with turnins (issue #69)
				chars = {
					[KEY] = { matches = fixture(), turnins = own },
					["Other-Realm"] = { matches = {}, turnins = other or {} },
				},
			}
		end

		it("draws the turn-ins block with the names the game layer reads, every number on hover", function()
			local tip = tooltipStub()
			game.setGlobal("GameTooltip", tip)
			start(storeWithTurnIns({ turnin(TODAY + 10, 75, { [730] = 100 }, { [20560] = 3 }) }))
			ns.GameTurnIns = {
				Names = function()
					return { marks = { [20560] = "Synthetic Mark" }, factions = { [730] = "Synthetic Guard" } }
				end,
			}
			ns.Window.Show()
			ns.Window.Select("summary")
			local text = shown()
			assert.truthy(text:find("Mark turn-ins", 1, true))
			assert.truthy(text:find("1 turn-in, 75 honor, 3 marks", 1, true))
			assert.truthy(text:find("Reputation: Synthetic Guard +100", 1, true))
			local hover = areas()
			local line
			for _, area in ipairs(hover) do
				if type(area.tip) == "table" and area.tip.title == "Mark turn-ins" then
					line = area
				end
			end
			assert.is_not_nil(line)
			line.scripts.OnEnter(line)
			assert.is_true(tip.shown)
			assert.are.equal("Mark turn-ins", tip.lines[1])
			assert.truthy(table.concat(tip.lines, "\n"):find("Synthetic Mark=3", 1, true))
			game.setGlobal("GameTooltip", nil)
			assert.are.same({}, game.errors)
		end)

		it("shows no turn-ins block when none is recorded, and IDs without a game layer", function()
			start(storeWithTurnIns({}))
			ns.Window.Show()
			ns.Window.Select("summary")
			assert.falsy(shown():find("turn-in", 1, true))
			local before = #areas()
			-- A turn-in recorded while the window is open redraws it.
			ns.db.chars[KEY].turnins[1] = turnin(TODAY + 10, 75, { [730] = 100 })
			ns.Notify("turninsChanged")
			assert.truthy(shown():find("Reputation: Faction 730 +100", 1, true))
			assert.are.equal(before + 1, #areas())
			assert.are.same({}, game.errors)
		end)

		it("follows the window scope: the account shows every character's turn-ins", function()
			start(storeWithTurnIns({ turnin(TODAY + 10, 75, nil) }, { turnin(TODAY + 20, 50, nil) }))
			ns.Window.Show()
			ns.Window.Select("summary")
			assert.truthy(shown():find("1 turn-in, 75 honor, 3 marks", 1, true))
			ns.Window.SetScope("account")
			assert.truthy(shown():find("2 turn-ins, 125 honor, 6 marks", 1, true))
			assert.are.same({}, game.errors)
		end)

		it("hides the turn-ins line and its hover area when the block goes away", function()
			start(storeWithTurnIns({ turnin(TODAY + 10, 75, nil) }))
			ns.Window.Show()
			ns.Window.Select("summary")
			local before = #areas()
			ns.db.chars[KEY].turnins[1] = nil
			ns.Notify("turninsChanged")
			assert.falsy(shown():find("turn-in", 1, true))
			assert.are.equal(before - 1, #areas())
			assert.are.same({}, game.errors)
		end)

		it("redraws with fewer maps after a filter and hides the lines left over", function()
			local matches = fixture()
			start(store(matches))
			ns.Window.Show()
			ns.Window.Select("summary")
			ns.Window.SetMatchFilter(function(list)
				return { list[3] }
			end)
			local text = shown()
			assert.truthy(text:find("filtered", 1, true))
			assert.truthy(text:find(Summary.PERIOD_TITLE_FILTERED, 1, true))
			assert.truthy(text:find("Arathi Basin", 1, true))
			assert.falsy(text:find("Warsong Gulch", 1, true))
			assert.are.same({}, game.errors)
		end)
	end)
end)
