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
		"Logic/Session.lua",
		"Logic/Schema.lua",
		"Logic/Account.lua",
		"Game/Slash.lua",
		"Game/Debug.lua",
		"Views/Colors.lua",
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
			local rows = Summary.Rows(Summary.Data(c, DATE))
			assert.are.same({}, rows.turnins)
		end)

		it("reads every number from Logic/TurnInStats.lua", function()
			local list = turnins()
			local periods = ns.TurnInStats.Periods(list, NOW, DATE)
			local data = Summary.TurnInData(list, NOW, DATE, NAMES)
			assert.are.equal(1, periods.today.count)
			assert.are.equal(9, ns.TurnInStats.MarkTotal(periods.all.marks))
			assert.are.equal(
				"Turn-ins: today 1 (75 honor), this week 1 (75 honor), all time 3 (150 honor, 9 marks)",
				data.line
			)
			assert.are.equal("Reputation from turn-ins: Alpha League +150, Beta Riders +20", data.reputation)
			assert.are.same({
				title = "Turn-ins",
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
			assert.are.equal("Turn-ins: all time 1 (3 marks)", data.line)
			assert.are.equal("Reputation from turn-ins: Faction 501 +5", data.reputation)
			assert.are.same({ "Mark 101", "3" }, data.tip.lines[2])
			data = Summary.TurnInData({ turnin(TODAY, 75, nil) }, NOW, DATE, NAMES)
			assert.is_nil(data.reputation)
			assert.are.equal(
				"Turn-ins: today 1 (75 honor), this week 1 (75 honor), all time 1 (75 honor, 3 marks)",
				data.line
			)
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

		it("draws one line with its tooltip, then the reputation line", function()
			local c = ctx(fixture())
			c.turnins = turnins()
			local rows = Summary.Rows(Summary.Data(c, DATE, nil, nil, NAMES))
			assert.are.equal(2, #rows.turnins)
			assert.are.equal("turnins", rows.turnins[1].kind)
			assert.is_true(rows.turnins[1].full)
			assert.truthy(rows.turnins[1].label:find("^Turn%-ins: today 1"))
			assert.are.equal("Turn-ins", rows.turnins[1].tip.title)
			assert.truthy(rows.turnins[2].label:find("^Reputation from turn%-ins: "))
			-- Without reputation the block is a single line.
			c.turnins = { turnin(TODAY, 75, nil) }
			assert.are.equal(1, #Summary.Rows(Summary.Data(c, DATE, nil, nil, NAMES)).turnins)
		end)
	end)

	describe("Rows", function()
		before_each(function()
			start(nil)
		end)

		it("shows the numbers /bgl prints", function()
			local rows = Summary.Rows(Summary.Data(ctx(fixture()), DATE, 16412))
			assert.are.same(
				{
					{ "", "Games", "W", "L", "D", "Left", "Winrate", "Honor", "Marks" },
					{ "Total", "5", "2", "1", "1", "1", "40%", "100", "8" },
					{ "Today", "2", "2", "0", "0", "0", "100%", "80", "6" },
					{ "This week", "2", "2", "0", "0", "0", "100%", "80", "6" },
					{ "All time", "5", "2", "1", "1", "1", "40%", "100", "8" },
					{ "Honor now: 16412" },
				},
				(function()
					local out = {}
					for i, row in ipairs(rows.top) do
						out[i] = texts(row)
					end
					return out
				end)()
			)
			assert.are.same({ "Map", "Games", "W", "L", "D", "Left", "Winrate" }, texts(rows.maps[1]))
			assert.are.same({ "Warsong Gulch", "3", "2", "1", "", "", "67%" }, texts(rows.maps[2]))
			assert.are.same({ "Arathi Basin", "2", "0", "0", "1", "1", "0%" }, texts(rows.maps[3]))
			assert.are.equal(3, #rows.maps)
		end)

		it("ends the top table with the game's honor total, - when unreadable", function()
			local rows = Summary.Rows(Summary.Data(ctx(fixture()), DATE, 250))
			local last = rows.top[#rows.top]
			assert.are.equal("Honor now: 250", last.label)
			assert.is_true(last.wide)
			assert.are.same({}, last.cells)
			assert.are.equal(Chat.HonorNowLine(250), last.label)

			rows = Summary.Rows(Summary.Data(ctx(fixture()), DATE, nil))
			assert.are.equal("Honor now: -", rows.top[#rows.top].label)
		end)

		it("colours only the result counts", function()
			local rows = Summary.Rows(Summary.Data(ctx(fixture()), DATE))
			local colors = {}
			for i, cell in ipairs(rows.top[2].cells) do
				colors[i] = cell.color
			end
			assert.are.same({ "text", "win", "loss", "neutral", "neutral", "text", "text", "text" }, colors)
			assert.are.equal("muted", rows.top[1].cells[1].color)
		end)

		it("shows - for a winrate that cannot be computed", function()
			local unusual = settings()
			unusual.winrateCountsDrawsAndLeaves = false
			local matches = { match("Arathi Basin", "draw", TODAY + 10, 0) }
			local c = ctx(matches)
			c.settings = unusual
			local rows = Summary.Rows(Summary.Data(c, DATE))
			assert.are.equal("-", rows.top[2].cells[6].text)
			assert.are.equal("-", rows.maps[2].cells[6].text)
		end)

		it("renders each winrate as the same text /bgl prints", function()
			local cases = {
				{ fixture(), settings() },
				{ { match("Arathi Basin", "draw", TODAY + 10, 0) }, settings() },
			}
			cases[2][2].winrateCountsDrawsAndLeaves = false
			for _, case in ipairs(cases) do
				local matches, rules = case[1], case[2]
				local c = ctx(matches)
				c.settings = rules
				local rows = Summary.Rows(Summary.Data(c, DATE))
				local chat = Chat.FormatSummary(Chat.Collect(matches, nil, rules, NOW, DATE), {})
				local labels =
					{ Total = "Total", Today = "Today", ["This week"] = "This week", ["All time"] = "All time" }
				local found = 0
				for _, text in ipairs(chat) do
					for i = 2, #rows.top - 1 do
						local row = rows.top[i]
						local prefix = labels[row.label] .. ": "
						if text:sub(1, #prefix) == prefix then
							assert.truthy(text:find("winrate " .. row.cells[6].text .. ",", 1, true))
							found = found + 1
						end
					end
					for i = 2, #rows.maps do
						local row = rows.maps[i]
						local prefix = "  " .. row.label .. ": "
						if text:sub(1, #prefix) == prefix then
							assert.are.equal("winrate " .. row.cells[6].text, text:match("winrate %S+$"))
							found = found + 1
						end
					end
				end
				assert.are.equal(#rows.top - 2 + #rows.maps - 1, found)
			end
		end)

		it("shows a count missing from a summary as blank", function()
			local summary = { games = 1, wins = 1, losses = 0, winrate = 1 }
			local data = { total = summary, allTime = summary, byMap = {} }
			local rows = Summary.Rows(data)
			assert.are.same({ "Total", "1", "1", "0", "", "", "100%", "", "" }, texts(rows.top[2]))
		end)

		it("labels the total as filtered when a filter is in use", function()
			local matches = fixture()
			local rows = Summary.Rows(Summary.Data(ctx(matches, { matches[1] }), DATE))
			assert.are.equal("Filtered total", rows.top[2].label)
			assert.are.equal("1", rows.top[2].cells[1].text)
			assert.are.equal("5", rows.top[5].cells[1].text)
		end)

		it("folds the maps that do not fit into one line, like /bgl", function()
			local matches = {}
			for i = 1, 6 do
				matches[i] = match("Map " .. i, "win", TODAY + i, 10)
			end
			local data = Summary.Data(ctx(matches), DATE)
			data.form = nil -- the Form section's room is checked in its own tests
			-- 6 top rows, a blank row and the map header leave 3 rows: 2 maps and the fold.
			local rows = Summary.Rows(data, 11)
			assert.are.equal(4, #rows.maps)
			assert.are.equal("...and 4 more maps", rows.maps[4].label)
			assert.is_true(rows.maps[4].fold)

			rows = Summary.Rows(data, 13)
			assert.are.equal(6, #rows.maps)
			assert.are.equal("...and 2 more maps", rows.maps[6].label)

			rows = Summary.Rows(data, 14)
			assert.are.equal(7, #rows.maps)
			assert.is_nil(rows.maps[7].fold)
		end)

		it("escapes a pipe in a map name", function()
			local rows = Summary.Rows(Summary.Data(ctx({ match("A|cffB", "win", TODAY, 0) }), DATE))
			assert.are.equal("A||cffB", rows.maps[2].label)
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
			assert.are.equal(
				"Current streak: 2 wins    Longest win streak: 2 wins    Longest loss streak: 1 loss",
				form.streak
			)
		end)

		it("says none after a draw or an early leave, and - for a streak that never happened", function()
			local matches = { match("Arathi Basin", "loss", TODAY, 0), match("Arathi Basin", "left", TODAY + 1, 0) }
			local form = Summary.FormData(matches, settings(), dateFn)
			assert.are.equal(
				"Current streak: none    Longest win streak: -    Longest loss streak: 1 loss",
				form.streak
			)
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

	describe("Form rows", function()
		before_each(function()
			start(nil)
		end)

		local function withRecords(count)
			local matches = {}
			for i = 1, count do
				local m = match("Map " .. i, "win", TODAY + i, 10 + i)
				m.duration = 600 + i
				m.score = { honorableKills = i, killingBlows = i }
				matches[i] = m
			end
			return matches
		end

		it("draws the strip, the streak line, then the records two per row", function()
			local rows = Summary.Rows(Summary.Data(ctx(withRecords(2)), DATE))
			local form = rows.form
			assert.are.equal(6, #form)
			assert.are.equal("strip", form[1].kind)
			assert.are.equal("Form", form[1].label)
			assert.are.equal(2, #form[1].squares)
			assert.are.equal("Last 20: 100%", form[1].text)
			assert.is_true(form[2].full)
			assert.truthy(form[2].label:find("Current streak: 2 wins", 1, true))
			assert.are.equal("Records", form[3].label)
			assert.is_true(form[3].header)
			assert.are.equal(2, #form[4].records)
			assert.are.equal(2, #form[5].records)
			assert.are.equal(1, #form[6].records)
			assert.truthy(form[6].records[1]:find("^Most killing blows: 2"))
		end)

		it("leaves the Records header out when no record exists", function()
			local m = match("Warsong Gulch", "left", TODAY, 0)
			m.honorBefore, m.honorAfter = nil, nil
			local rows = Summary.Rows(Summary.Data(ctx({ m }), DATE))
			assert.are.equal(2, #rows.form)
		end)

		it("folds the maps to make room for the Form section", function()
			local data = Summary.Data(ctx(withRecords(8)), DATE)
			-- 6 top rows, a blank, the map header, a blank and 6 Form rows leave 2 map rows:
			-- one map and the fold.
			local rows = Summary.Rows(data, 17)
			assert.are.equal(3, #rows.maps)
			assert.are.equal("...and 7 more maps", rows.maps[3].label)
			assert.are.equal(17, Summary.LineCount(rows))
		end)

		it("fits the tables and the Form section in the content frame under the filter bar", function()
			local _, height = ns.Window.ContentSize()
			height = height - ns.Window.FILTER_HEIGHT
			local maxRows = math.floor(height / Summary.ROW_HEIGHT)
			for _, count in ipairs({ 1, 4, 5, 12 }) do
				local rows = Summary.Rows(Summary.Data(ctx(withRecords(count)), DATE), maxRows)
				assert.is_true(Summary.LineCount(rows) * Summary.ROW_HEIGHT <= height)
			end
			-- The four maps of a full history are listed without folding.
			local rows = Summary.Rows(Summary.Data(ctx(withRecords(4)), DATE), maxRows)
			assert.are.equal(5, #rows.maps)
			assert.is_nil(rows.maps[5].fold)
			-- The strip and the records fit their width: squares and the text after them.
			local stripEnd = Summary.LABEL_WIDTH + Summary.STRIP * (Summary.SQUARE + Summary.SQUARE_GAP)
			local width = ns.Window.ContentSize()
			assert.is_true(stripEnd < Summary.WIDTH and Summary.WIDTH <= width)
		end)
	end)

	describe("Rows with turn-ins and the Form section", function()
		before_each(function()
			start(nil)
		end)

		local function withRecords(count)
			local matches = {}
			for i = 1, count do
				local m = match("Map " .. i, "win", TODAY + i, 10 + i)
				m.duration = 600 + i
				m.score = { honorableKills = i, killingBlows = i }
				matches[i] = m
			end
			return matches
		end

		it("folds the maps to make room for the turn-ins and the Form section", function()
			local c = ctx(withRecords(8))
			c.turnins = turnins()
			-- 6 top rows, a blank, the map header, a blank and 2 turn-ins rows, a blank and 6
			-- Form rows leave 2 map rows of 20: one map and the fold.
			local rows = Summary.Rows(Summary.Data(c, DATE, nil, nil, NAMES), 20)
			assert.are.equal(3, #rows.maps)
			assert.are.equal("...and 7 more maps", rows.maps[3].label)
			assert.are.equal(20, Summary.LineCount(rows))
		end)

		it("still fits the content frame under the filter bar", function()
			local _, height = ns.Window.ContentSize()
			height = height - ns.Window.FILTER_HEIGHT
			local maxRows = math.floor(height / Summary.ROW_HEIGHT)
			for _, count in ipairs({ 1, 4, 5, 12 }) do
				local c = ctx(withRecords(count))
				c.turnins = turnins()
				local rows = Summary.Rows(Summary.Data(c, DATE, nil, nil, NAMES), maxRows)
				assert.are.equal(2, #rows.turnins)
				assert.is_true(Summary.LineCount(rows) * Summary.ROW_HEIGHT <= height)
				-- At least one map row, or the fold, stays visible.
				assert.is_true(#rows.maps >= 2)
			end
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
			assert.truthy(text:find("Current streak: 2 wins", 1, true))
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
			assert.truthy(
				text:find(
					"Turn-ins: today 1 (75 honor), this week 1 (75 honor), all time 1 (75 honor, 3 marks)",
					1,
					true
				)
			)
			assert.truthy(text:find("Reputation from turn-ins: Synthetic Guard +100", 1, true))
			local hover = areas()
			local line
			for _, area in ipairs(hover) do
				if type(area.tip) == "table" and area.tip.title == "Turn-ins" then
					line = area
				end
			end
			assert.is_not_nil(line)
			line.scripts.OnEnter(line)
			assert.is_true(tip.shown)
			assert.are.equal("Turn-ins", tip.lines[1])
			assert.truthy(table.concat(tip.lines, "\n"):find("Synthetic Mark=3", 1, true))
			game.setGlobal("GameTooltip", nil)
			assert.are.same({}, game.errors)
		end)

		it("shows no turn-ins block when none is recorded, and IDs without a game layer", function()
			start(storeWithTurnIns({}))
			ns.Window.Show()
			ns.Window.Select("summary")
			assert.falsy(shown():find("Turn-ins", 1, true))
			local before = #areas()
			-- A turn-in recorded while the window is open redraws it.
			ns.db.chars[KEY].turnins[1] = turnin(TODAY + 10, 75, { [730] = 100 })
			ns.Notify("turninsChanged")
			assert.truthy(shown():find("Reputation from turn-ins: Faction 730 +100", 1, true))
			assert.are.equal(before + 1, #areas())
			assert.are.same({}, game.errors)
		end)

		it("follows the window scope: the account shows every character's turn-ins", function()
			start(storeWithTurnIns({ turnin(TODAY + 10, 75, nil) }, { turnin(TODAY + 20, 50, nil) }))
			ns.Window.Show()
			ns.Window.Select("summary")
			assert.truthy(shown():find("all time 1 (75 honor, 3 marks)", 1, true))
			ns.Window.SetScope("account")
			assert.truthy(shown():find("all time 2 (125 honor, 6 marks)", 1, true))
			assert.are.same({}, game.errors)
		end)

		it("hides the turn-ins line and its hover area when the block goes away", function()
			start(storeWithTurnIns({ turnin(TODAY + 10, 75, nil) }))
			ns.Window.Show()
			ns.Window.Select("summary")
			local before = #areas()
			ns.db.chars[KEY].turnins[1] = nil
			ns.Notify("turninsChanged")
			assert.falsy(shown():find("Turn-ins", 1, true))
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
			assert.truthy(text:find("Filtered total", 1, true))
			assert.truthy(text:find("Arathi Basin", 1, true))
			assert.falsy(text:find("Warsong Gulch", 1, true))
			assert.are.same({}, game.errors)
		end)
	end)
end)
