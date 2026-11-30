local helper = require("spec.helper")

-- Views/Chat.lua: the pure Collect / FormatSummary pair, then /bgl and /bgl help against
-- stubbed game globals.
describe("Chat", function()
	local FILES = {
		"Core.lua",
		"Logic/Result.lua",
		"Logic/Stats.lua",
		"Logic/Schema.lua",
		"Logic/Account.lua",
		"Game/Slash.lua",
		"Game/Debug.lua",
		"Views/Colors.lua",
		"Views/Chat.lua",
	}
	local game, ns, Chat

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

	local COLORS = { win = "W", loss = "L", neutral = "N" }

	local function format(matches, open, honorNow)
		return Chat.FormatSummary(Chat.Collect(matches, open, settings(), NOW, DATE, honorNow), COLORS)
	end

	before_each(function()
		game = helper.stubGame()
		ns = helper.load(FILES)
		Chat = ns.Chat
	end)

	after_each(function()
		game.setGlobal("UnitName", nil)
		game.setGlobal("GetRealmName", nil)
		game.setGlobal("time", nil)
		game.setGlobal("date", nil)
		game.restore()
	end)

	describe("FormatSummary", function()
		it("prints only the sentence saying what to do when nothing is recorded", function()
			assert.are.same({ Chat.EMPTY }, format({}, nil))
		end)

		it("prints totals, one line per map and the three periods", function()
			local matches = {
				match("Warsong Gulch", "win", TODAY + 10, 50),
				match("Warsong Gulch", "loss", TODAY - 86400, 20),
				match("Arathi Basin", "draw", TODAY - 30 * 86400, 0),
				match("Arathi Basin", "left", TODAY - 30 * 86400, 0),
				match("Warsong Gulch", "win", TODAY + 20, 30),
			}
			assert.are.same({
				"Total: 5 games, |cW2W|r |cL1L|r |cN1D|r |cN1 left|r, winrate 40%, 100 honor, 8 marks",
				"  Warsong Gulch: 3 games, |cW2W|r |cL1L|r, winrate 67%",
				"  Arathi Basin: 2 games, |cW0W|r |cL0L|r |cN1D|r |cN1 left|r, winrate 0%",
				"Today: 2 games, winrate 100%, 80 honor, 6 marks",
				"This week: 2 games, winrate 100%, 80 honor, 6 marks",
				"All time: 5 games, winrate 40%, 100 honor, 8 marks",
				"Honor now: 16412",
			}, format(matches, nil, 16412))
		end)

		it("sums the scoreboard honor of each match, the currency delta only as a fallback", function()
			local scored = match("Warsong Gulch", "win", TODAY + 10, 500)
			scored.score = { killingBlows = 1, honorableKills = 2, deaths = 3, honorGained = 400 }
			local lines = format({ scored, match("Arathi Basin", "loss", TODAY + 20, 30) }, nil)
			assert.truthy(lines[1]:find(", 430 honor,", 1, true))
		end)

		it("prints the honor total the game reports, or - when it reports none", function()
			local matches = { match("Warsong Gulch", "win", TODAY + 1, 0) }
			assert.are.equal("Honor now: 250", format(matches, nil, 250)[6])
			for _, unknown in ipairs({ false, "250", 0 / 0, math.huge }) do
				assert.are.equal("Honor now: -", format(matches, nil, unknown)[6])
			end
			assert.are.equal("Honor now: -", format(matches, nil, nil)[6])
		end)

		it("keeps the honor total out of the empty sentence", function()
			assert.are.same({ Chat.EMPTY }, format({}, nil, 250))
		end)

		it("shows a nil winrate as -", function()
			local s = settings()
			s.winrateCountsDrawsAndLeaves = false
			local data = Chat.Collect({ match("Warsong Gulch", "draw", TODAY + 1, 0) }, nil, s, NOW, DATE)
			local lines = Chat.FormatSummary(data, COLORS)
			assert.truthy(lines[1]:find("winrate -,", 1, true))
			assert.truthy(lines[2]:find("winrate %-$"))
		end)

		it("adds a line for the match in progress", function()
			local lines = format({ match("Warsong Gulch", "win", TODAY + 1, 0) }, { map = "Arathi Basin" })
			assert.are.equal("Recording a match on Arathi Basin.", lines[1])
			assert.truthy(lines[2]:find("^Total: 1 game,"))
		end)

		it("shows the match in progress instead of the empty sentence", function()
			assert.are.same({ "Recording a match on Warsong Gulch." }, format({}, { map = "Warsong Gulch" }))
		end)

		it("names no map when the open match has none", function()
			assert.are.same({ "Recording a match on a battleground." }, format({}, {}))
		end)

		it("keeps at most about 12 lines, folding the extra maps into one", function()
			local matches = {}
			for i = 1, 8 do
				matches[#matches + 1] = match("Map " .. i, "win", TODAY + i, 0)
			end
			local lines = format(matches, { map = "Map 1" })
			assert.is_true(#lines <= 12)
			assert.are.equal("  ...and 3 more maps", lines[2 + Chat.MAX_MAPS + 1])
		end)

		it("counts only maps with games in the fold line", function()
			local byMap = { { map = "Empty", summary = { games = 0, wins = 0, losses = 0, draws = 0, left = 0 } } }
			for i = 1, Chat.MAX_MAPS + 1 do
				byMap[#byMap + 1] = {
					map = "Map " .. i,
					summary = { games = 1, wins = 1, losses = 0, draws = 0, left = 0, winrate = 1 },
				}
			end
			byMap[#byMap + 1] =
				{ map = "Also empty", summary = { games = 0, wins = 0, losses = 0, draws = 0, left = 0 } }
			local total = { games = 6, wins = 6, losses = 0, draws = 0, left = 0, winrate = 1, honor = 0, marks = 18 }
			local lines = Chat.FormatSummary({ total = total, byMap = byMap }, COLORS)
			assert.are.equal("  Map 1: 1 game, |cW1W|r |cL0L|r, winrate 100%", lines[2])
			assert.are.equal("  ...and 1 more map", lines[2 + Chat.MAX_MAPS])
			for _, line in ipairs(lines) do
				assert.is_nil(line:find("Empty", 1, true))
				assert.is_nil(line:find("empty", 1, true))
			end
		end)

		it("leaves out today and this week when the period bounds are unknown", function()
			local data = Chat.Collect({ match("Warsong Gulch", "win", TODAY + 1, 0) }, nil, settings(), nil, nil)
			local lines = Chat.FormatSummary(data, COLORS)
			assert.are.equal(4, #lines)
			assert.truthy(lines[3]:find("^All time:"))
			assert.are.equal("Honor now: -", lines[4])
		end)

		it("escapes a pipe in a map name", function()
			local lines = format({ match("A|cffB", "win", TODAY + 1, 0) }, nil)
			assert.truthy(lines[2]:find("A||cffB", 1, true))
		end)

		it("prints plain text when a colour is missing", function()
			local data = Chat.Collect({ match("Warsong Gulch", "win", TODAY + 1, 0) }, nil, settings(), NOW, DATE)
			local lines = Chat.FormatSummary(data, {})
			assert.truthy(lines[1]:find("1W 0L 0D 0 left", 1, true))
		end)

		it("takes its colours from ns.Colors", function()
			for _, state in ipairs({ "win", "loss", "neutral" }) do
				assert.are.equal("string", type(ns.Colors[state]))
			end
		end)
	end)

	describe("/bgl", function()
		local function bgl(message)
			game.global("SlashCmdList").BGLEDGER(message)
		end

		before_each(function()
			-- The game's time() and date() are os.time and os.date.
			game.setGlobal("time", os.time)
			game.setGlobal("date", os.date)
			game.setGlobal("UnitName", function()
				return "Tester"
			end)
			game.setGlobal("GetRealmName", function()
				return "Realm"
			end)
		end)

		it("prints the empty sentence for a character with no entry yet", function()
			game.fire("ADDON_LOADED", "BGLedger")
			bgl("")
			assert.are.equal(1, #game.chat)
			assert.truthy(game.chat[1]:find(Chat.EMPTY, 1, true))
		end)

		it("prints the summary of the current character only", function()
			game.setGlobal("BGLedgerDB", {
				schemaVersion = 1,
				chars = {
					["Tester-Realm"] = { matches = { match("Warsong Gulch", "win", os.time() - 60, 10) } },
					["Other-Realm"] = { matches = { match("Arathi Basin", "loss", os.time() - 60, 10) } },
				},
			})
			game.fire("ADDON_LOADED", "BGLedger")
			bgl("")
			assert.truthy(game.chat[1]:find("BG Ledger", 1, true))
			assert.truthy(game.chat[1]:find("Total: 1 game,", 1, true))
			assert.truthy(game.chat[2]:find("Warsong Gulch", 1, true))
			for _, line in ipairs(game.chat) do
				assert.is_nil(line:find("Arathi Basin", 1, true))
			end
		end)

		it("finds the character when the client reports an empty realm name", function()
			game.setGlobal("GetRealmName", function()
				return ""
			end)
			game.setGlobal("BGLedgerDB", {
				schemaVersion = 1,
				chars = { Tester = { matches = { match("Warsong Gulch", "win", os.time() - 60, 10) } } },
			})
			game.fire("ADDON_LOADED", "BGLedger")
			bgl("")
			assert.truthy(game.chat[1]:find("Total: 1 game,", 1, true))
		end)

		it("prints the honor total read through Tracker.ReadHonor", function()
			game.setGlobal("BGLedgerDB", {
				schemaVersion = 2,
				chars = { ["Tester-Realm"] = { matches = { match("Warsong Gulch", "win", os.time() - 60, 10) } } },
			})
			game.fire("ADDON_LOADED", "BGLedger")
			ns.Tracker = {
				ReadHonor = function()
					return 16412
				end,
			}
			bgl("")
			assert.are.equal("Honor now: 16412", game.chat[#game.chat])

			ns.Tracker.ReadHonor = function()
				return nil
			end
			bgl("")
			assert.are.equal("Honor now: -", game.chat[#game.chat])
		end)

		it("mentions the match in progress", function()
			game.setGlobal("BGLedgerDB", {
				schemaVersion = 1,
				chars = { ["Tester-Realm"] = { matches = {}, open = { map = "Warsong Gulch" } } },
			})
			game.fire("ADDON_LOADED", "BGLedger")
			bgl("")
			assert.truthy(game.chat[1]:find("Recording a match on Warsong Gulch.", 1, true))
		end)

		it("copes with no name or realm during a loading screen", function()
			game.setGlobal("UnitName", function()
				return nil
			end)
			game.fire("ADDON_LOADED", "BGLedger")
			bgl("")
			assert.truthy(game.chat[1]:find(Chat.EMPTY, 1, true))
		end)

		it("prints the summary of every character with /bgl account", function()
			game.setGlobal("BGLedgerDB", {
				schemaVersion = 2,
				chars = {
					["Tester-Realm"] = {
						matches = { match("Warsong Gulch", "win", os.time() - 60, 10) },
						open = { map = "Alterac Valley" },
					},
					["Other-Realm"] = { matches = { match("Arathi Basin", "loss", os.time() - 120, 10) } },
					["Empty-Realm"] = { matches = {} },
				},
			})
			game.fire("ADDON_LOADED", "BGLedger")
			bgl("account")
			assert.truthy(game.chat[1]:find("Account: 3 characters", 1, true))
			assert.truthy(game.chat[2]:find("Recording a match on Alterac Valley.", 1, true))
			assert.truthy(game.chat[3]:find("Total: 2 games,", 1, true))
			local text = table.concat(game.chat, "\n")
			assert.truthy(text:find("Warsong Gulch", 1, true))
			assert.truthy(text:find("Arathi Basin", 1, true))

			-- /bgl still covers the current character only.
			local before = #game.chat
			bgl("")
			assert.truthy(game.chat[before + 2]:find("Total: 1 game,", 1, true))
		end)

		it("prints the empty sentence with /bgl account when no character has a match", function()
			game.fire("ADDON_LOADED", "BGLedger")
			bgl("account")
			assert.truthy(game.chat[1]:find("Account: 0 characters", 1, true))
			assert.truthy(game.chat[2]:find(Chat.EMPTY, 1, true))
		end)

		it("names how many characters the account summary covers", function()
			assert.are.equal("Account: 1 character", Chat.AccountHeader(1))
			assert.are.equal("Account: 2 characters", Chat.AccountHeader(2))
			assert.are.equal("Account: 0 characters", Chat.AccountHeader(nil))
		end)

		it("lists the commands with /bgl help, even with unusable saved data", function()
			game.setGlobal("BGLedgerDB", { schemaVersion = 99 })
			game.fire("ADDON_LOADED", "BGLedger")
			local before = #game.chat
			bgl("help")
			local text = table.concat(game.chat, "\n", before + 1)
			assert.truthy(text:find("/bgl:", 1, true))
			assert.truthy(text:find("/bgl debug:", 1, true))
			assert.truthy(text:find("/bgl debug dump:", 1, true))
			assert.truthy(text:find("/bgl account:", 1, true))
			assert.truthy(text:find("/bgl goal:", 1, true))
			assert.truthy(text:find("/bgl goal honor <amount>:", 1, true))
			assert.truthy(text:find("/bgl goal faction <id> or auto:", 1, true))
			assert.truthy(text:find("/bgl goal standing <name>:", 1, true))
		end)
	end)
end)
