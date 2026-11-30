local helper = require("spec.helper")

describe("Form", function()
	local Form

	before_each(function()
		Form = helper.load({ "Logic/Result.lua", "Logic/Stats.lua", "Logic/Form.lua" }).Form
	end)

	-- Stands for nil in the overrides of match(): pairs never sees a nil value.
	local NIL = {}

	-- A v1 match record (Logic/Session.lua) that ended at endedAt, with overrides.
	local function match(result, endedAt, fields)
		local m = {
			map = "Warsong Gulch",
			instanceId = 7,
			startedAt = endedAt - 600,
			endedAt = endedAt,
			duration = 600,
			faction = "Horde",
			result = result,
			winnerRaw = 0,
			honorBefore = 100,
			honorAfter = 150,
		}
		for k, v in pairs(fields or {}) do
			if v == NIL then
				m[k] = nil
			else
				m[k] = v
			end
		end
		return m
	end

	-- A list of matches from a string of result letters (w, l, d, x = left), ending at
	-- 1000, 2000, 3000 and so on.
	local LETTER = { w = "win", l = "loss", d = "draw", x = "left" }
	local function series(letters)
		local list = {}
		for i = 1, #letters do
			list[i] = match(LETTER[letters:sub(i, i)], i * 1000)
		end
		return list
	end

	local function defaults()
		return { marks = { win = 3, draw = 1, loss = 1, left = 0 }, winrateCountsDrawsAndLeaves = true }
	end

	local function winsAndLossesOnly()
		local settings = defaults()
		settings.winrateCountsDrawsAndLeaves = false
		return settings
	end

	-- The winrates of a RollingWinrate result, with false for nil so the array stays dense.
	local function rates(rolling)
		local list = {}
		for i, point in ipairs(rolling) do
			if point.winrate == nil then
				list[i] = false
			else
				list[i] = point.winrate
			end
		end
		return list
	end

	describe("Ordered", function()
		it("returns the finished matches in time order, keeping the records", function()
			local late, early, open = match("win", 3000), match("loss", 1000), match("draw", 2000)
			open.endedAt = nil
			local unfinished = match(nil, 500)
			local sorted = Form.Ordered({ late, unfinished, open, early })
			assert.are.equal(3, #sorted)
			assert.are.equal(early, sorted[1])
			assert.are.equal(late, sorted[2])
			assert.are.equal(open, sorted[3])
			assert.are.same({}, Form.Ordered(nil))
		end)
	end)

	describe("Recent", function()
		it("is empty without matches", function()
			assert.are.same({}, Form.Recent({}, 10))
			assert.are.same({}, Form.Recent(nil, 10))
		end)

		it("returns one match as { result, endedAt, map }", function()
			assert.are.same(
				{ { result = "win", endedAt = 1000, map = "Arathi Basin" } },
				Form.Recent({ match("win", 1000, { map = "Arathi Basin" }) }, 5)
			)
		end)

		it("returns every match, oldest first, when n is larger than the list", function()
			local recent = Form.Recent(series("wld"), 10)
			assert.are.equal(3, #recent)
			assert.are.same({ "win", "loss", "draw" }, { recent[1].result, recent[2].result, recent[3].result })
		end)

		it("keeps only the last n, oldest first", function()
			local recent = Form.Recent(series("wwlldx"), 3)
			assert.are.equal(3, #recent)
			assert.are.same({ 4000, 5000, 6000 }, { recent[1].endedAt, recent[2].endedAt, recent[3].endedAt })
			assert.are.same({ "loss", "draw", "left" }, { recent[1].result, recent[2].result, recent[3].result })
		end)

		it("orders unordered input by endedAt, then startedAt", function()
			local list = {
				match("loss", 3000),
				match("win", 1000),
				match("draw", 2000, { startedAt = 1900 }),
				match("left", 2000, { startedAt = 1500 }),
			}
			local recent = Form.Recent(list, 10)
			assert.are.same(
				{ "win", "left", "draw", "loss" },
				{ recent[1].result, recent[2].result, recent[3].result, recent[4].result }
			)
		end)

		it("ignores matches without one of the four results", function()
			local list = { match("win", 1000), match(nil, 2000), match("victory", 3000), "junk", match("loss", 4000) }
			local recent = Form.Recent(list, 10)
			assert.are.equal(2, #recent)
			assert.are.equal("loss", recent[2].result)
		end)

		it("is empty for an unusable n and rounds a fractional n down", function()
			assert.are.same({}, Form.Recent(series("ww"), 0))
			assert.are.same({}, Form.Recent(series("ww"), -1))
			assert.are.same({}, Form.Recent(series("ww"), nil))
			assert.are.same({}, Form.Recent(series("ww"), "5"))
			assert.are.same({}, Form.Recent(series("ww"), 0 / 0))
			assert.are.equal(1, #Form.Recent(series("ww"), 1.9))
		end)

		it("does not modify the input", function()
			local list = { match("loss", 2000), match("win", 1000) }
			Form.Recent(list, 10)
			assert.are.equal(2000, list[1].endedAt)
			assert.are.equal(1000, list[2].endedAt)
		end)
	end)

	describe("RecentWinrate", function()
		it("is nil without matches", function()
			assert.is_nil(Form.RecentWinrate({}, 10, defaults()))
			assert.is_nil(Form.RecentWinrate(series("ww"), 0, defaults()))
		end)

		it("covers only the last n matches", function()
			assert.are.equal(1, Form.RecentWinrate(series("llww"), 2, defaults()))
			assert.are.equal(0.5, Form.RecentWinrate(series("llww"), 4, defaults()))
			assert.are.equal(0.5, Form.RecentWinrate(series("llww"), 40, defaults()))
		end)

		it("follows the draws and leaves setting (D5)", function()
			assert.are.equal(0.25, Form.RecentWinrate(series("wldx"), 4, defaults()))
			assert.are.equal(0.5, Form.RecentWinrate(series("wldx"), 4, winsAndLossesOnly()))
			assert.is_nil(Form.RecentWinrate(series("wwdx"), 2, winsAndLossesOnly()))
			assert.are.equal(0, Form.RecentWinrate(series("wwdx"), 2, defaults()))
		end)

		it("picks the last n by time on unordered input", function()
			local list = { match("win", 3000), match("loss", 1000), match("loss", 2000) }
			assert.are.equal(0.5, Form.RecentWinrate(list, 2, defaults()))
		end)
	end)

	describe("Streaks", function()
		it("has only nil fields without matches", function()
			assert.are.same({}, Form.Streaks({}))
			assert.are.same({}, Form.Streaks(nil))
			assert.are.same({}, Form.Streaks({ match(nil, 1000) }))
		end)

		it("counts one match", function()
			local s = Form.Streaks(series("w"))
			assert.are.same({ kind = "win", length = 1 }, s.current)
			assert.are.same({ length = 1, from = 1000, to = 1000 }, s.longestWin)
			assert.is_nil(s.longestLoss)
		end)

		it("gives the current streak at the end of the list", function()
			local s = Form.Streaks(series("wwwlll"))
			assert.are.same({ kind = "loss", length = 3 }, s.current)
			assert.are.same({ length = 3, from = 1000, to = 3000 }, s.longestWin)
			assert.are.same({ length = 3, from = 4000, to = 6000 }, s.longestLoss)
		end)

		it("is broken by a draw", function()
			local s = Form.Streaks(series("wwdww"))
			assert.are.same({ kind = "win", length = 2 }, s.current)
			assert.are.same({ length = 2, from = 1000, to = 2000 }, s.longestWin)
		end)

		it("is broken by an early leave", function()
			local s = Form.Streaks(series("llxlll"))
			assert.are.same({ kind = "loss", length = 3 }, s.current)
			assert.are.same({ length = 3, from = 4000, to = 6000 }, s.longestLoss)
			assert.is_nil(s.longestWin)
		end)

		it("has no current kind when the latest match is a draw or an early leave", function()
			assert.are.same({ kind = nil, length = 0 }, Form.Streaks(series("wwd")).current)
			assert.are.same({ kind = nil, length = 0 }, Form.Streaks(series("lx")).current)
			assert.are.same({ kind = nil, length = 0 }, Form.Streaks(series("d")).current)
			assert.is_nil(Form.Streaks(series("d")).longestWin)
		end)

		it("keeps the earliest of streaks of equal length", function()
			local s = Form.Streaks(series("wwlwwllxll"))
			assert.are.same({ length = 2, from = 1000, to = 2000 }, s.longestWin)
			assert.are.same({ length = 2, from = 6000, to = 7000 }, s.longestLoss)
			assert.are.same({ kind = "loss", length = 2 }, s.current)
		end)

		it("keeps a later streak when it is longer", function()
			local s = Form.Streaks(series("wwlwww"))
			assert.are.same({ length = 3, from = 4000, to = 6000 }, s.longestWin)
			assert.are.same({ kind = "win", length = 3 }, s.current)
		end)

		it("orders unordered input by time first", function()
			local list = { match("win", 3000), match("loss", 4000), match("win", 1000), match("win", 2000) }
			local s = Form.Streaks(list)
			assert.are.same({ length = 3, from = 1000, to = 3000 }, s.longestWin)
			assert.are.same({ kind = "loss", length = 1 }, s.current)
		end)

		it("ignores matches without a result instead of breaking on them", function()
			local list = series("ww")
			table.insert(list, 2, match(nil, 1500))
			table.insert(list, match("victory", 2500))
			local s = Form.Streaks(list)
			assert.are.same({ kind = "win", length = 2 }, s.current)
		end)
	end)

	describe("RollingWinrate", function()
		it("is empty without matches or with an unusable window", function()
			assert.are.same({}, Form.RollingWinrate({}, 20, defaults()))
			assert.are.same({}, Form.RollingWinrate(series("ww"), 0, defaults()))
			assert.are.same({}, Form.RollingWinrate(series("ww"), nil, defaults()))
		end)

		it("is aligned with the matches in time order", function()
			local rolling = Form.RollingWinrate({ match("loss", 2000), match("win", 1000) }, 20, defaults())
			assert.are.same({ { endedAt = 1000, winrate = 1 }, { endedAt = 2000, winrate = 0.5 } }, rolling)
		end)

		it("follows each result with window 1", function()
			assert.are.same({ 1, 0, 0, 0, 1 }, rates(Form.RollingWinrate(series("wldxw"), 1, defaults())))
			assert.are.same(
				{ 1, 0, false, false, 1 },
				rates(Form.RollingWinrate(series("wldxw"), 1, winsAndLossesOnly()))
			)
		end)

		it("covers the last three matches with window 3", function()
			assert.are.same(
				{ 1, 0.5, 2 / 3, 1 / 3, 1 / 3, 1 / 3 },
				rates(Form.RollingWinrate(series("wlwllw"), 3, defaults()))
			)
		end)

		it("follows the setting with window 3", function()
			assert.are.same(
				{ false, false, 1, 1, 0.5, 0 },
				rates(Form.RollingWinrate(series("dxwdll"), 3, winsAndLossesOnly()))
			)
			assert.are.same(
				{ 0, 0, 1 / 3, 1 / 3, 1 / 3, 0 },
				rates(Form.RollingWinrate(series("dxwdll"), 3, defaults()))
			)
		end)

		it("uses a window of 20 on a longer list", function()
			-- 20 wins, then 20 losses: the window slides from all wins to all losses.
			local rolling = Form.RollingWinrate(series(string.rep("w", 20) .. string.rep("l", 20)), 20, defaults())
			assert.are.equal(40, #rolling)
			assert.are.equal(1, rolling[20].winrate)
			assert.are.equal(0.5, rolling[30].winrate)
			assert.are.equal(0, rolling[40].winrate)
			assert.are.equal(40000, rolling[40].endedAt)
		end)

		it("skips matches without a result", function()
			local list = { match("win", 1000), match(nil, 2000), match("loss", 3000) }
			assert.are.same({ 1, 0.5 }, rates(Form.RollingWinrate(list, 20, defaults())))
		end)
	end)
end)
