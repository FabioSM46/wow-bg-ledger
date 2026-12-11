local helper = require("spec.helper")

-- Views/RankTab.lua: the pure Data and goal helpers against Logic/Rank.lua and
-- Logic/Projection.lua, then the tab in the window against a stubbed game.
describe("RankTab", function()
	local FILES = {
		"Core.lua",
		"Logic/Result.lua",
		"Logic/Stats.lua",
		"Logic/Trends.lua",
		"Logic/Records.lua",
		"Logic/Form.lua",
		"Logic/TurnInStats.lua",
		"Logic/Rank.lua",
		"Logic/Projection.lua",
		"Logic/Query.lua",
		"Logic/ChartData.lua",
		"Logic/Scoreboard.lua",
		"Logic/Reputation.lua",
		"Logic/Session.lua",
		"Logic/MinimapPosition.lua",
		"Logic/Schema.lua",
		"Logic/Account.lua",
		"Game/Slash.lua",
		"Game/Debug.lua",
		"Game/Tracker.lua",
		"Game/Goals.lua",
		"Views/Colors.lua",
		"Views/Widgets.lua",
		"Views/Menu.lua",
		"Views/Window.lua",
		"Views/Charts.lua",
		"Views/Filters.lua",
		"Views/RankTab.lua",
	}
	local API = { "C_MajorFactions", "GetRealmName", "UnitFactionGroup", "UnitName", "time", "date" }
	local KEY = "Tester-Realm"
	local DAY = 86400
	-- 2026-11-30 12:00 UTC.
	local NOW = 1796040000
	local TOTALS = { [6] = 6750, [7] = 8400, [8] = 10100, [9] = 12150, [11] = 16600, [13] = 22000, [14] = 24750 }
	local game, ns, RankTab
	local reported

	local function dateOf(ts)
		return os.date("!*t", ts)
	end

	-- A finished match on map that gave points rank points, from total before, 20 minutes.
	local function match(daysAgo, map, before, points, cap)
		local endedAt = NOW - daysAgo * DAY
		return {
			map = map,
			faction = "Alliance",
			startedAt = endedAt - 1200,
			endedAt = endedAt,
			duration = 1200,
			result = "win",
			rankBefore = { level = 6, earned = 0, total = before },
			rankAfter = { level = 6, earned = 0, total = before + points, weekCapTotal = cap or 16600 },
		}
	end

	-- Five Arathi Basin matches (300 points each) and two Warsong Gulch ones (100 each).
	local function fixture()
		local list, total = {}, 6800
		for d = 7, 1, -1 do
			local map, points = "Arathi Basin", 300
			if d == 7 or d == 4 then
				map, points = "Warsong Gulch", 100
			end
			list[#list + 1] = match(d, map, total, points)
			total = total + points
		end
		return list
	end

	local function reading(fields)
		local out = {
			level = 6,
			earned = 1410,
			threshold = 1650,
			total = 8160,
			weekMaxLevel = 11,
			maxLevel = 14,
			weekCapTotal = 16600,
		}
		for key, value in pairs(fields or {}) do
			out[key] = value
		end
		return out
	end

	-- A totalOf that gives total for every level.
	local function always(total)
		return function()
			return total
		end
	end

	local function input(fields)
		local out = {
			matches = fixture(),
			charMatches = fixture(),
			reading = reading(),
			totalOf = function(level)
				return TOTALS[level]
			end,
			goals = {},
			now = NOW,
			dateOf = dateOf,
			scope = "character",
		}
		for key, value in pairs(fields or {}) do
			out[key] = value
		end
		return out
	end

	local function rows(panel)
		local out = {}
		for _, row in ipairs(panel.rows) do
			out[row.label] = row.text
		end
		return out
	end

	before_each(function()
		reported = { rank = { level = 6, earned = 1410 } }
		game = helper.stubGame()
		game.setGlobal("UnitName", function()
			return "Tester"
		end)
		game.setGlobal("GetRealmName", function()
			return "Realm"
		end)
		game.setGlobal("UnitFactionGroup", function()
			return "Alliance"
		end)
		game.setGlobal("time", function()
			return NOW
		end)
		game.setGlobal("date", function(_, ts)
			return os.date("!*t", ts)
		end)
		game.setGlobal("C_MajorFactions", {
			GetMajorFactionProgressionInfo = function(id)
				if id ~= 2800 or reported.rank == nil then
					return nil
				end
				return {
					renownLevel = reported.rank.level,
					renownReputationEarned = reported.rank.earned,
					renownLevelThreshold = 1650,
					maxLevel = 14,
					currentWeekProgressiveMaxLevel = 11,
				}
			end,
			GetTotalReputationForRenownLevel = function(_, level)
				return TOTALS[level]
			end,
		})
	end)

	after_each(function()
		for _, name in ipairs(API) do
			game.setGlobal(name, nil)
		end
		game.restore()
	end)

	local function start(db)
		game.setGlobal("BGLedgerDB", db)
		ns = helper.load(FILES)
		RankTab = ns.RankTab
		game.fire("ADDON_LOADED", "BGLedger")
	end

	describe("Data", function()
		before_each(function()
			start({ schemaVersion = 8, chars = {} })
		end)

		it("shows the rank, the points in it and the week's cap", function()
			local data = RankTab.Data(input())
			assert.are.equal("Season rank", data.rank.heading)
			assert.are.same({
				["Rank (this character)"] = "6 of 14",
				["In rank"] = "1410 / 1650",
				["Season total"] = "8160",
				["Week's cap"] = "16600 (rank 11)",
				["To the cap"] = "8440",
			}, rows(data.rank))
			assert.are.equal("85%", data.rank.barText)
		end)

		it("projects the next rank from the pace of the recent matches", function()
			local data = RankTab.Data(input())
			local goal = rows(data.goal)
			assert.are.equal("Next rank", data.goal.choice)
			assert.are.equal("Rank 7", goal.Target)
			assert.are.equal("240", goal.Remaining)
			-- 7 matches, 1700 points, 140 minutes: 243 per match, 729 per hour.
			assert.are.equal("243 / 729", goal["Per match / per hour"])
			assert.are.equal("1", goal["Matches left"])
			assert.are.equal("0.3", goal["Hours left"])
			-- One match a day over the last seven days: tomorrow.
			assert.are.equal("2026-12-01", goal["Estimated date"])
			assert.are.equal("Pace of this character: the last 20 matches (7 with rank points).", data.goal.notes[1])
			assert.is_nil(data.goal.message)
		end)

		it("stops the estimate at the week's cap when the goal is above it", function()
			local data = RankTab.Data(input({ goals = { rankTarget = 13 }, totalOf = always(22000) }))
			local goal = rows(data.goal)
			assert.are.equal("Rank 13", data.goal.choice)
			assert.are.equal("13840", goal.Remaining)
			assert.truthy(goal["Cap reached on"])
			assert.is_nil(goal["Estimated date"])
			-- 8440 to the cap at 243 a match.
			assert.are.equal("35", goal["Matches left"])
			assert.are.equal(
				"Rank 13 is above this week's cap (rank 11): the estimate is to the cap.",
				data.goal.message
			)
		end)

		it("gives no estimate above the cap when the game reports no total for the cap", function()
			local data =
				RankTab.Data(input({ goals = { rankTarget = 13 }, reading = reading({ weekCapTotal = false }) }))
			assert.are.equal(
				"Rank 13 is above this week's cap (rank 11), and the game reports no total for the cap.",
				data.goal.message
			)
			assert.is_nil(rows(data.goal)["Matches left"])
			assert.is_nil(rows(data.goal)["Cap reached on"])
		end)

		it("says why there is no estimate", function()
			assert.are.equal(
				"At this week's cap: no more rank points until the cap rises.",
				RankTab.Data(input({ reading = reading({ total = 16600 }), totalOf = always(20000) })).goal.message
			)
			assert.are.equal("Goal reached: rank 7.", RankTab.Data(input({ totalOf = always(8000) })).goal.message)
			assert.are.equal(
				"Highest rank reached.",
				RankTab.Data(input({ reading = reading({ level = 14 }) })).goal.message
			)
			local unknown = input()
			unknown.totalOf = nil
			assert.are.equal("The game reports no total for this rank.", RankTab.Data(unknown).goal.message)
			assert.are.equal(
				"Not enough data for a pace: 2 of 3 matches with rank points.",
				RankTab.Data(input({ charMatches = { fixture()[1], fixture()[2] } })).goal.message
			)
			local noRank = input()
			noRank.reading = nil
			local none = RankTab.Data(noRank)
			assert.are.equal(RankTab.NO_RANK, none.rank.message)
			assert.are.equal(RankTab.NO_RANK, none.goal.message)
		end)

		it("leaves capped matches out of the pace and says so", function()
			local list = fixture()
			list[#list + 1] = match(0.5, "Arathi Basin", 16500, 100)
			local data = RankTab.Data(input({ charMatches = list }))
			assert.are.equal(
				"Pace of this character: the last 20 matches (7 with rank points, 1 at the cap left out).",
				data.goal.notes[1]
			)
		end)

		it("takes the goal's pace from the character's matches, whatever the scope", function()
			local account = fixture()
			for d = 1, 5 do
				account[#account + 1] = match(d, "Alterac Valley", 0, 2000)
			end
			local data = RankTab.Data(input({ matches = account, scope = "account" }))
			assert.are.equal("243 / 729", rows(data.goal)["Per match / per hour"])
			assert.are.equal("Pace of this character: the last 20 matches (7 with rank points).", data.goal.notes[1])
			-- The table still reads the account's matches.
			assert.are.equal("Alterac Valley", data.rows[2].label)
		end)

		it("leaves the at-cap cell blank when no match ended at the cap", function()
			local data = RankTab.Data(input())
			assert.are.equal("", data.rows[2].cells[2].text)
		end)

		it("lists the battlegrounds fastest first, with the same numbers as the chart", function()
			local data = RankTab.Data(input())
			assert.is_false(data.empty)
			assert.is_true(data.rows[1].header)
			assert.are.equal("Arathi Basin", data.rows[2].label)
			local cells = {}
			for i, cell in ipairs(data.rows[2].cells) do
				cells[i] = cell.text
			end
			assert.are.same({ "5", "", "1500", "300", "900" }, cells)
			assert.are.equal("Warsong Gulch", data.rows[3].label)
			assert.are.equal("Arathi Basin", data.charts.perHour[1].label)
			assert.are.equal(900, data.charts.perHour[1].value)
			assert.are.equal("Per hour: 900", data.charts.perHour[1].tooltip[5])
			assert.are.equal(7, #data.charts.progress[1].points)
			assert.are.equal(8500, data.charts.progress[1].points[7].y)
		end)

		it("is empty without matches carrying rank points", function()
			local data = RankTab.Data(input({ matches = { { map = "Arathi Basin", result = "win" } } }))
			assert.is_true(data.empty)
			assert.are.equal(1, #data.rows)
			assert.are.same({}, data.charts.perHour)
		end)

		it("offers the ranks above the current one, next first", function()
			local items = RankTab.GoalItems(nil, reading())
			assert.are.equal(9, #items)
			assert.are.same({ value = "next", text = "Next rank", checked = true }, items[1])
			assert.are.same({ value = 7, text = "Rank 7", checked = false }, items[2])
			assert.are.equal("Rank 14", items[9].text)
			assert.is_true(RankTab.GoalItems(9, reading())[4].checked)
			assert.are.equal(15, #RankTab.GoalItems(nil, nil))
		end)

		it("writes the goal through the goal settings", function()
			local db = {}
			assert.are.equal(9, RankTab.SetGoal(db, 9))
			assert.are.equal(9, db.settings.goals.rankTarget)
			assert.is_nil(RankTab.SetGoal(db, RankTab.NEXT))
			assert.is_nil(db.settings.goals.rankTarget)
			assert.is_nil(RankTab.SetGoal(db, 99))
			assert.is_nil(RankTab.SetGoal(nil, 9))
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

		local function open(db)
			start(db)
			ns.Window.Show()
			ns.Window.Select("rank")
		end

		local function store(matches)
			return { schemaVersion = 8, chars = { [KEY] = { matches = matches } } }
		end

		it("shows the rank, the goal, the table and the chart", function()
			open(store(fixture()))
			local text = shown()
			assert.truthy(text:find("Season rank", 1, true))
			assert.truthy(text:find("1410 / 1650", 1, true))
			assert.truthy(text:find("Next rank", 1, true))
			assert.truthy(text:find("By battleground", 1, true))
			assert.truthy(text:find("Arathi Basin", 1, true))
			assert.truthy(text:find("Per hour by battleground", 1, true))
			assert.truthy(text:find(ns.Filters.NOTE, 1, true))
			assert.are.same({}, game.errors)
		end)

		it("draws the season total over time", function()
			open(store(fixture()))
			for _, frame in ipairs(game.frames) do
				if frame.kind == "Button" and frame.label and frame.label.text == "Season total" then
					frame.scripts.OnClick(frame, "LeftButton")
				end
			end
			assert.are.same({}, game.errors)
		end)

		it("writes the goal picked in its list", function()
			local db = store(fixture())
			open(db)
			local choice
			for _, frame in ipairs(game.frames) do
				if frame.kind == "Button" and frame.label and frame.label.text == "Next rank" and frame:IsVisible() then
					choice = frame
				end
			end
			choice.scripts.OnClick(choice, "LeftButton")
			for _, frame in ipairs(game.frames) do
				if
					frame.kind == "Button"
					and frame.mark ~= nil
					and frame:IsVisible()
					and frame.label.text == "Rank 9"
				then
					frame.scripts.OnClick(frame, "LeftButton")
				end
			end
			assert.are.equal(9, db.settings.goals.rankTarget)
			assert.truthy(shown():find("Rank 9", 1, true))
			assert.are.same({}, game.errors)
		end)

		it("says so when the game reports no rank and no match has rank points", function()
			reported.rank = nil
			open(store({ { map = "Arathi Basin", result = "win", endedAt = NOW - 10 } }))
			local text = shown()
			assert.truthy(text:find(RankTab.NO_RANK, 1, true))
			assert.truthy(text:find(RankTab.NO_DATA, 1, true))
			assert.are.same({}, game.errors)
		end)

		it("hides the parts of an earlier build when the tab registers again", function()
			open(store(fixture()))
			local before = shown()
			ns.Window.RegisterTab("rank", RankTab.Build, RankTab.Refresh, { ownMatches = true, filters = false })
			assert.are.equal(before, shown())
			assert.are.same({}, game.errors)
		end)

		it("fits the panels, the table and the chart in the content frame", function()
			start(nil)
			local width, height = ns.Window.ContentSize()
			-- The longest panel: the goal's heading row, six rows and its message.
			local top = RankTab.INSET + RankTab.BUTTON_HEIGHT + 4
			assert.is_true(RankTab.PANEL_HEIGHT >= top + 6 * RankTab.LINE_HEIGHT + 16)
			assert.is_true(RankTab.PANEL_HEIGHT >= top + RankTab.BAR_HEIGHT + 4 + 5 * RankTab.LINE_HEIGHT)
			local table = ns.Widgets.SECTION_HEIGHT + (RankTab.MAX_MAPS + 2) * RankTab.LINE_HEIGHT
			local chart = ns.Widgets.SECTION_HEIGHT + RankTab.BUTTON_HEIGHT + RankTab.GAP + 60
			assert.is_true(RankTab.PANEL_HEIGHT + RankTab.GAP + table + RankTab.GAP + chart <= height)
			assert.is_true(RankTab.LABEL_WIDTH + #RankTab.COLUMNS * RankTab.COLUMN_WIDTH <= width)
		end)
	end)
end)
