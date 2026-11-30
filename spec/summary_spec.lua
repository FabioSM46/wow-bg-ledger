local helper = require("spec.helper")

-- Views/Summary.lua: the pure Data / Rows pair against Chat.Collect, then the tab in the
-- window against stubbed frames.
describe("Summary", function()
	local FILES = {
		"Core.lua",
		"Logic/Result.lua",
		"Logic/Stats.lua",
		"Logic/Session.lua",
		"Logic/Schema.lua",
		"Game/Slash.lua",
		"Game/Debug.lua",
		"Views/Colors.lua",
		"Views/Window.lua",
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
			-- 6 top rows, a blank row and the map header leave 3 rows: 2 maps and the fold.
			local rows = Summary.Rows(Summary.Data(ctx(matches), DATE), 11)
			assert.are.equal(4, #rows.maps)
			assert.are.equal("...and 4 more maps", rows.maps[4].label)
			assert.is_true(rows.maps[4].fold)

			rows = Summary.Rows(Summary.Data(ctx(matches), DATE), 13)
			assert.are.equal(6, #rows.maps)
			assert.are.equal("...and 2 more maps", rows.maps[6].label)

			rows = Summary.Rows(Summary.Data(ctx(matches), DATE), 14)
			assert.are.equal(7, #rows.maps)
			assert.is_nil(rows.maps[7].fold)
		end)

		it("escapes a pipe in a map name", function()
			local rows = Summary.Rows(Summary.Data(ctx({ match("A|cffB", "win", TODAY, 0) }), DATE))
			assert.are.equal("A||cffB", rows.maps[2].label)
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
