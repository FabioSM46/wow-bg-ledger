local helper = require("spec.helper")

-- Game/Tracker.lua against a stubbed battleground: the game state lives in `bg`, every
-- API below reads it, and C_Timer.After queues its callbacks until a test runs them.
describe("match tracker", function()
	local FILES = {
		"Core.lua",
		"Logic/Result.lua",
		"Logic/Stats.lua",
		"Logic/Scoreboard.lua",
		"Logic/Reputation.lua",
		"Logic/Rank.lua",
		"Logic/Session.lua",
		"Logic/Schema.lua",
		"Game/Slash.lua",
		"Game/Debug.lua",
		"Game/Tracker.lua",
	}
	local API = {
		"C_CurrencyInfo",
		"C_MajorFactions",
		"C_PvP",
		"C_Reputation",
		"C_Timer",
		"GetBattlefieldInstanceRunTime",
		"GetBattlefieldScore",
		"GetBattlefieldStatus",
		"GetBattlefieldWinner",
		"GetFactionInfoByID",
		"GetHonorCurrency",
		"GetInstanceInfo",
		"GetMaxBattlefieldID",
		"GetNumBattlefieldScores",
		"GetRealmName",
		"IsInInstance",
		"RequestBattlefieldScoreData",
		"UnitFactionGroup",
		"UnitGUID",
		"UnitName",
		"issecretvalue",
		"time",
	}
	local KEY = "Tester-Realm"
	local game, ns, bg, timers

	local function install()
		game.setGlobal("UnitName", function()
			return bg.name
		end)
		game.setGlobal("GetRealmName", function()
			return bg.realm
		end)
		game.setGlobal("UnitFactionGroup", function()
			return bg.faction
		end)
		game.setGlobal("time", function()
			return bg.now
		end)
		game.setGlobal("IsInInstance", function()
			return bg.instance ~= nil, bg.instance or "none"
		end)
		game.setGlobal("GetMaxBattlefieldID", function()
			return 2
		end)
		game.setGlobal("GetBattlefieldStatus", function(i)
			if i == 1 and bg.status ~= nil then
				return bg.status, bg.map, bg.instanceId
			end
			return "none"
		end)
		game.setGlobal("GetInstanceInfo", function()
			return bg.instanceName
		end)
		game.setGlobal("GetBattlefieldWinner", function()
			return bg.winner
		end)
		game.setGlobal("GetBattlefieldInstanceRunTime", function()
			return bg.runTimeMs
		end)
		game.setGlobal("RequestBattlefieldScoreData", function()
			bg.scoreRequests = bg.scoreRequests + 1
		end)
		game.setGlobal("GetNumBattlefieldScores", function()
			return #bg.scores
		end)
		game.setGlobal("GetBattlefieldScore", function(i)
			local row = bg.scores[i]
			return row[1], row[2], row[3], row[4], row[5]
		end)
		game.setGlobal("C_CurrencyInfo", {
			GetCurrencyInfo = function(id)
				if bg.honor ~= nil and id == bg.honorId then
					return { name = "Honor", quantity = bg.honor }
				end
				return nil
			end,
		})
		game.setGlobal("C_Timer", {
			After = function(seconds, fn)
				timers[#timers + 1] = { seconds = seconds, fn = fn }
			end,
		})
	end

	local function runTimers()
		local pending = timers
		timers = {}
		for _, t in ipairs(pending) do
			t.fn()
		end
	end

	-- A /reload: the old frames are gone and the files load again on the same saved data.
	local function reload()
		for i = #game.frames, 1, -1 do
			game.frames[i] = nil
		end
		ns = helper.load(FILES)
		game.fire("ADDON_LOADED", "BGLedger")
	end

	local function char()
		return game.global("BGLedgerDB").chars[KEY]
	end

	local function enterBattleground()
		bg.status, bg.instance = "active", "pvp"
		game.fire("UPDATE_BATTLEFIELD_STATUS", 1)
		game.fire("PLAYER_ENTERING_WORLD")
	end

	local function portOut()
		bg.status, bg.instance, bg.winner, bg.runTimeMs, bg.scores = nil, nil, nil, 0, {}
		game.fire("UPDATE_BATTLEFIELD_STATUS", 1)
		game.fire("PLAYER_ENTERING_WORLD")
	end

	before_each(function()
		game = helper.stubGame()
		timers = {}
		bg = {
			name = "Tester",
			realm = "Realm",
			faction = "Horde",
			now = 1000,
			map = "Warsong Gulch",
			instanceId = 7,
			runTimeMs = 0,
			scores = {},
			scoreRequests = 0,
			honorId = 1901,
			honor = 500,
		}
		for _, name in ipairs(API) do
			game.setGlobal(name, nil)
		end
		install()
		ns = helper.load(FILES)
		game.fire("ADDON_LOADED", "BGLedger")
	end)

	after_each(function()
		for _, name in ipairs(API) do
			game.setGlobal(name, nil)
		end
		game.restore()
	end)

	it("opens a match on entering a battleground, with honor before and faction", function()
		enterBattleground()
		local open = char().open
		assert.are.same({
			map = "Warsong Gulch",
			instanceId = 7,
			faction = "Horde",
			startedAt = 1000,
			honorBefore = 500,
		}, open)
	end)

	it("records nothing while the character or the instance is unknown", function()
		bg.name = nil
		enterBattleground()
		assert.is_nil(game.global("BGLedgerDB").chars[KEY])
		bg.name, bg.instance = "Tester", nil
		bg.status = "active"
		game.fire("PLAYER_ENTERING_WORLD")
		assert.is_nil(char().open)
	end)

	it("continues the same entry after a /reload inside the battleground", function()
		enterBattleground()
		local first = char().open
		bg.now = 1100
		-- The queue slots are empty at first after the /reload.
		reload()
		bg.status = nil
		game.fire("PLAYER_ENTERING_WORLD")
		assert.are.equal(first, char().open)
		bg.status = "active"
		game.fire("UPDATE_BATTLEFIELD_STATUS", 1)
		assert.are.equal(1000, char().open.startedAt)
		assert.are.equal(0, #char().matches)
	end)

	it("records the end once, with the own scoreboard row, run time in seconds and honor after", function()
		enterBattleground()
		bg.now, bg.winner, bg.runTimeMs, bg.honor = 2000, 0, 900000, 650
		game.fire("UPDATE_BATTLEFIELD_STATUS", 1)
		assert.are.equal(1, bg.scoreRequests)
		assert.is_not_nil(char().open)
		bg.scores = { { "Other", 1, 2, 3 }, { "Tester", 4, 12, 2 } }
		game.fire("UPDATE_BATTLEFIELD_SCORE")
		game.fire("UPDATE_BATTLEFIELD_SCORE")
		local matches = char().matches
		assert.are.equal(1, #matches)
		local match = matches[1]
		assert.are.equal("win", match.result)
		assert.are.equal(0, match.winnerRaw)
		assert.are.equal(900, match.duration)
		assert.are.equal(500, match.honorBefore)
		assert.are.equal(650, match.honorAfter)
		assert.are.same({ killingBlows = 4, honorableKills = 12, deaths = 2 }, match.score)
		assert.is_nil(char().open)
	end)

	it("records the honor column of the own row from GetBattlefieldScore's fifth value", function()
		enterBattleground()
		bg.winner = 0
		bg.scores = { { "Other", 1, 2, 3, 999 }, { "Tester", 11, 38, 5, 400 } }
		game.fire("UPDATE_BATTLEFIELD_SCORE")
		assert.are.same(
			{ killingBlows = 11, honorableKills = 38, deaths = 5, honorGained = 400 },
			char().matches[1].score
		)
	end)

	it("records no scoreboard honor, never 0, when the reader reports none", function()
		enterBattleground()
		bg.winner = 0
		bg.scores = { { "Tester", 11, 38, 5, "400" } }
		game.fire("UPDATE_BATTLEFIELD_SCORE")
		assert.are.same({ killingBlows = 11, honorableKills = 38, deaths = 5 }, char().matches[1].score)
		assert.is_nil(char().matches[1].score.honorGained)
	end)

	it("records the honorGained of the own row from C_PvP.GetScoreInfo", function()
		game.setGlobal("GetBattlefieldScore", nil)
		game.setGlobal("UnitGUID", function(unit)
			return unit == "player" and "Player-1-0001" or nil
		end)
		game.setGlobal("C_PvP", {
			GetScoreInfo = function(i)
				local row = bg.scores[i]
				return row
					and {
						name = row[1],
						guid = row[5],
						killingBlows = row[2],
						honorableKills = row[3],
						deaths = row[4],
						honorGained = row[6],
					}
			end,
		})
		enterBattleground()
		bg.winner = 0
		bg.scores = {
			{ "Someone", 9, 9, 9, "Player-2-0002", 999 },
			{ "Tester", 3, 7, 1, "Player-1-0001", 285 },
		}
		game.fire("UPDATE_BATTLEFIELD_SCORE")
		assert.are.same(
			{ killingBlows = 3, honorableKills = 7, deaths = 1, honorGained = 285 },
			char().matches[1].score
		)
		local score = ns.Tracker.FindOwnScore()
		assert.are.equal(285, score.honorGained)
	end)

	describe("when C_PvP.GetScoreInfo reports no honorGained", function()
		-- C_PvP rows by GUID, without honorGained; GetBattlefieldScore reads bg.scores.
		local infos

		before_each(function()
			game.setGlobal("UnitGUID", function(unit)
				return unit == "player" and "Player-1-0001" or nil
			end)
			infos = {
				{ name = "Someone", guid = "Player-2-0002", killingBlows = 9, honorableKills = 9, deaths = 9 },
				{ name = "Tester", guid = "Player-1-0001", killingBlows = 3, honorableKills = 7, deaths = 1 },
			}
			game.setGlobal("C_PvP", {
				GetScoreInfo = function(i)
					return infos[i]
				end,
			})
			enterBattleground()
			bg.winner = 0
		end)

		it("takes the fifth GetBattlefieldScore value of the same row", function()
			bg.scores = { { "Someone", 9, 9, 9, 999 }, { "Tester-Realm", 3, 7, 1, 285 } }
			game.fire("UPDATE_BATTLEFIELD_SCORE")
			assert.are.same(
				{ killingBlows = 3, honorableKills = 7, deaths = 1, honorGained = 285 },
				char().matches[1].score
			)
		end)

		it("prefers a numeric honorGained from C_PvP.GetScoreInfo", function()
			infos[2].honorGained = 120
			bg.scores = { { "Someone", 9, 9, 9, 999 }, { "Tester", 3, 7, 1, 285 } }
			game.fire("UPDATE_BATTLEFIELD_SCORE")
			assert.are.equal(120, char().matches[1].score.honorGained)
		end)

		it("refuses the honor of a row with another name at that index", function()
			bg.scores = { { "Tester", 9, 9, 9, 999 }, { "Someone", 3, 7, 1, 285 } }
			game.fire("UPDATE_BATTLEFIELD_SCORE")
			assert.are.same({ killingBlows = 3, honorableKills = 7, deaths = 1 }, char().matches[1].score)
		end)

		it("keeps the honor nil, never 0, when neither reader gives a number", function()
			bg.scores = { { "Someone", 9, 9, 9, 999 }, { "Tester", 3, 7, 1, "285" } }
			game.fire("UPDATE_BATTLEFIELD_SCORE")
			assert.are.same({ killingBlows = 3, honorableKills = 7, deaths = 1 }, char().matches[1].score)
		end)

		it("keeps the honor nil when GetBattlefieldScore is missing or raises", function()
			for _, legacy in ipairs({ false, true }) do
				game.setGlobal("GetBattlefieldScore", legacy and function()
					error("boom")
				end or nil)
				bg.scores = { {}, {} }
				local score = ns.Tracker.FindOwnScore()
				assert.are.same({ killingBlows = 3, honorableKills = 7, deaths = 1 }, score)
			end
		end)
	end)

	it("records a full match when GetRealmName returns an empty string (WoW Forever)", function()
		bg.realm = ""
		enterBattleground()
		bg.now, bg.winner, bg.runTimeMs = 2000, 0, 600000
		game.fire("UPDATE_BATTLEFIELD_STATUS", 1)
		bg.scores = { { "Tester", 2, 9, 1 } }
		game.fire("UPDATE_BATTLEFIELD_SCORE")
		local chars = game.global("BGLedgerDB").chars
		assert.is_nil(chars[KEY])
		local stored = chars["Tester"]
		assert.are.equal(1, #stored.matches)
		assert.are.equal("win", stored.matches[1].result)
		assert.are.same({ killingBlows = 2, honorableKills = 9, deaths = 1 }, stored.matches[1].score)
		assert.is_nil(stored.open)
	end)

	it("finds the own row under a cross-realm name", function()
		enterBattleground()
		bg.winner = 1
		bg.scores = { { "Tester-Realm", 0, 3, 5 } }
		game.fire("UPDATE_BATTLEFIELD_SCORE")
		assert.are.equal("loss", char().matches[1].result)
		assert.are.equal(3, char().matches[1].score.honorableKills)
	end)

	it("finds the own row by GUID when only C_PvP.GetScoreInfo exists", function()
		game.setGlobal("GetBattlefieldScore", nil)
		game.setGlobal("UnitGUID", function(unit)
			return unit == "player" and "Player-1-0001" or nil
		end)
		game.setGlobal("C_PvP", {
			GetScoreInfo = function(i)
				local row = bg.scores[i]
				return row
					and { name = row[1], guid = row[5], killingBlows = row[2], honorableKills = row[3], deaths = row[4] }
			end,
		})
		enterBattleground()
		bg.winner = 0
		bg.scores = { { "Tester-OtherRealm", 9, 9, 9, "Player-2-0002" }, { "Renamed", 3, 7, 1, "Player-1-0001" } }
		game.fire("UPDATE_BATTLEFIELD_SCORE")
		assert.are.equal(1, #char().matches)
		assert.are.same({ killingBlows = 3, honorableKills = 7, deaths = 1 }, char().matches[1].score)
	end)

	-- Seen in game (v0.7.0): during a match scoreboard values are secret, and comparing one
	-- raised in Logic/Scoreboard.lua. The pure logic must never receive one; a secret name
	-- stands here for any of them.
	describe("when the client marks scoreboard values secret", function()
		before_each(function()
			game.setGlobal("issecretvalue", function(value)
				return value == "Hidden-Name"
			end)
			local findOwn = ns.Scoreboard.FindOwn
			ns.Scoreboard.FindOwn = function(rows, me)
				for _, row in ipairs(rows) do
					if row.name == "Hidden-Name" then
						error("attempt to compare a secret string value")
					end
				end
				return findOwn(rows, me)
			end
		end)

		it("drops a secret name and still finds the own row", function()
			enterBattleground()
			bg.scores = { { "Hidden-Name", 9, 9, 9 }, { "Tester-Realm", 5, 6, 7 } }
			local score, source, method, index = ns.Tracker.FindOwnScore()
			assert.are.same({ killingBlows = 5, honorableKills = 6, deaths = 7 }, score)
			assert.are.same({ "GetBattlefieldScore", "name", 2 }, { source, method, index })
		end)

		it("finds no score line, without raising, while the own columns are secret", function()
			game.setGlobal("issecretvalue", function(value)
				return value == 9
			end)
			enterBattleground()
			bg.scores = { { "Tester-Realm", 9, 9, 9 } }
			local score, source, method, index, rows = ns.Tracker.FindOwnScore()
			assert.are.same({ nil, nil, nil, nil, 1 }, { score, source, method, index, rows })
			assert.are.same({}, game.errors)
		end)

		it("drops a value whose check raises", function()
			game.setGlobal("issecretvalue", function(value)
				if value == "Hidden-Name" then
					error("cannot classify")
				end
				return false
			end)
			enterBattleground()
			bg.scores = { { "Hidden-Name", 9, 9, 9 }, { "Tester-Realm", 5, 6, 7 } }
			local score = ns.Tracker.FindOwnScore()
			assert.are.same({ killingBlows = 5, honorableKills = 6, deaths = 7 }, score)
		end)

		it("records the match with its scoreboard line", function()
			enterBattleground()
			bg.winner = 0
			bg.scores = { { "Hidden-Name", 9, 9, 9 }, { "Tester-Realm", 5, 6, 7 } }
			game.fire("UPDATE_BATTLEFIELD_SCORE")
			assert.are.equal(1, #char().matches)
			assert.are.same({ killingBlows = 5, honorableKills = 6, deaths = 7 }, char().matches[1].score)
			assert.are.same({}, game.errors)
		end)
	end)

	it("finds the own row as Name-OtherRealm when only GetBattlefieldScore exists", function()
		enterBattleground()
		bg.winner = 0
		bg.scores = { { "Other-OtherRealm", 1, 1, 1 }, { 42, 1, 1, 1 }, { "Tester-OtherRealm", 5, 6, 7 } }
		game.fire("UPDATE_BATTLEFIELD_SCORE")
		assert.are.equal(1, #char().matches)
		assert.are.same({ killingBlows = 5, honorableKills = 6, deaths = 7 }, char().matches[1].score)
	end)

	it("records no scoreboard line when two rows match only by base name", function()
		enterBattleground()
		bg.winner = 0
		bg.scores = { { "Tester-OtherRealm", 5, 6, 7 }, { "Tester-ThirdRealm", 1, 1, 1 } }
		game.fire("UPDATE_BATTLEFIELD_SCORE")
		runTimers()
		assert.are.equal(1, #char().matches)
		assert.is_nil(char().matches[1].score)
	end)

	it("falls back to GetBattlefieldScore when C_PvP.GetScoreInfo reports no rows", function()
		game.setGlobal("C_PvP", {
			GetScoreInfo = function()
				return nil
			end,
		})
		enterBattleground()
		bg.winner = 0
		bg.scores = { { "Tester", 2, 4, 6 } }
		game.fire("UPDATE_BATTLEFIELD_SCORE")
		assert.are.same({ killingBlows = 2, honorableKills = 4, deaths = 6 }, char().matches[1].score)
	end)

	it("reports the reader and the method that found the own row", function()
		bg.scores = { { "Tester-OtherRealm", 5, 6, 7 } }
		local score, source, method, index, rows = ns.Tracker.FindOwnScore()
		assert.are.same({ killingBlows = 5, honorableKills = 6, deaths = 7 }, score)
		assert.are.same({ "GetBattlefieldScore", "baseName", 1, 1 }, { source, method, index, rows })
		bg.scores = { { "Other", 1, 1, 1 } }
		local missing, noSource, noMethod, noIndex, size = ns.Tracker.FindOwnScore()
		assert.is_nil(missing)
		assert.is_nil(noSource)
		assert.is_nil(noMethod)
		assert.is_nil(noIndex)
		assert.are.equal(1, size)
	end)

	it("records the end without a scoreboard line when the row never arrives", function()
		enterBattleground()
		bg.winner = 2
		game.fire("UPDATE_BATTLEFIELD_SCORE")
		assert.are.equal(0, #char().matches)
		runTimers()
		assert.are.equal(1, #char().matches)
		assert.are.equal("draw", char().matches[1].result)
		assert.is_nil(char().matches[1].score)
	end)

	it("opens a match from the instance name when no queue slot names the map", function()
		bg.map, bg.instanceName = nil, "Arathi Basin"
		enterBattleground()
		assert.are.equal("Arathi Basin", char().open.map)
	end)

	it("does not continue or replace an open match from the instance name", function()
		enterBattleground()
		local open = char().open
		bg.map, bg.instanceName = nil, "Warsong Gulch (localized)"
		game.fire("UPDATE_BATTLEFIELD_STATUS", 1)
		assert.are.equal(open, char().open)
		assert.are.equal(0, #char().matches)
	end)

	it("does not close the match outside while a slot is still active without a map name", function()
		enterBattleground()
		bg.instance, bg.map = nil, nil
		game.fire("PLAYER_ENTERING_WORLD")
		assert.is_not_nil(char().open)
	end)

	it("records no scoreboard line from a row whose columns are not numbers", function()
		enterBattleground()
		bg.winner = 0
		bg.scores = { { "Tester", 1, nil, 2 } }
		game.fire("UPDATE_BATTLEFIELD_SCORE")
		assert.are.equal(0, #char().matches)
		runTimers()
		assert.are.equal(1, #char().matches)
		assert.is_nil(char().matches[1].score)
	end)

	it("does not open a match in a battleground that already has a winner", function()
		bg.winner = 0
		enterBattleground()
		assert.is_nil(char().open)
		assert.are.equal(0, #char().matches)
	end)

	it("does not open a second match on a /reload after the end", function()
		enterBattleground()
		bg.winner = 0
		bg.scores = { { "Tester", 1, 1, 1 } }
		game.fire("UPDATE_BATTLEFIELD_SCORE")
		reload()
		game.fire("PLAYER_ENTERING_WORLD")
		assert.is_nil(char().open)
		assert.are.equal(1, #char().matches)
	end)

	it("does not open a second match on a /reload after the end, however late", function()
		enterBattleground()
		bg.winner = 0
		bg.scores = { { "Tester", 1, 1, 1 } }
		game.fire("UPDATE_BATTLEFIELD_SCORE")
		bg.now = 1000 + 600
		reload()
		game.fire("PLAYER_ENTERING_WORLD")
		game.fire("UPDATE_BATTLEFIELD_STATUS", 1)
		assert.is_nil(char().open)
		assert.are.equal(1, #char().matches)
	end)

	describe("back-to-back matches on the same map (issue #43)", function()
		-- WoW Forever: the third return of GetBattlefieldStatus is 0, so no instance ID.
		before_each(function()
			bg.map, bg.instanceId = "Alterac Valley", 0
		end)

		local function playToTheEnd(winnerRaw, endAt, honorAfter)
			bg.now, bg.winner, bg.honor = endAt, winnerRaw, honorAfter
			bg.scores = { { "Tester", 1, 2, 3 } }
			game.fire("UPDATE_BATTLEFIELD_STATUS", 1)
		end

		it("records a new match entered 30 seconds after the previous one ended", function()
			enterBattleground()
			playToTheEnd(1, 2000, 800)
			assert.are.equal(1, #char().matches)
			bg.now = 2010
			portOut()
			bg.now = 2030
			enterBattleground()
			local open = char().open
			assert.is_not_nil(open)
			assert.are.equal(2030, open.startedAt)
			assert.are.equal(800, open.honorBefore)
			playToTheEnd(0, 3000, 1200)
			local matches = char().matches
			assert.are.equal(2, #matches)
			assert.are.same({ "loss", "win" }, { matches[1].result, matches[2].result })
			assert.are.same({ 1000, 2030 }, { matches[1].startedAt, matches[2].startedAt })
			assert.are.same({ 800, 1200 }, { matches[1].honorAfter, matches[2].honorAfter })
			assert.is_nil(char().open)
		end)

		it("records a new match when no port-out was seen between the two", function()
			enterBattleground()
			playToTheEnd(1, 2000, 800)
			-- The next instance: the winner is gone, the slot active on the same map.
			bg.now, bg.winner, bg.scores = 2030, nil, {}
			game.fire("PLAYER_ENTERING_WORLD")
			assert.are.equal(2030, char().open.startedAt)
			assert.are.equal(1, #char().matches)
		end)

		it("records the finished match before opening the next one when its scoreboard never arrived", function()
			enterBattleground()
			bg.now, bg.winner, bg.runTimeMs = 2000, 1, 900000
			game.fire("UPDATE_BATTLEFIELD_STATUS", 1)
			assert.is_not_nil(char().open)
			-- Straight into the next match before SCORE_WAIT runs out.
			bg.now, bg.winner, bg.runTimeMs, bg.honor = 2003, nil, 3000, 800
			bg.scores = { { "Tester", 0, 0, 0 } }
			game.fire("PLAYER_ENTERING_WORLD")
			local matches = char().matches
			assert.are.equal(1, #matches)
			local first = matches[1]
			assert.are.equal("loss", first.result)
			assert.are.equal(1000, first.startedAt)
			-- Not the next instance's run time or scoreboard.
			assert.are.equal(1003, first.duration)
			assert.is_nil(first.score)
			assert.are.equal(800, first.honorAfter)
			local open = char().open
			assert.is_not_nil(open)
			assert.are.equal(2003, open.startedAt)
			assert.are.equal(800, open.honorBefore)
			-- The pending timer of the first match leaves the new one alone.
			runTimers()
			assert.are.equal(open, char().open)
			assert.are.equal(1, #char().matches)
		end)

		it("opens nothing in a finished battleground whose slot status is not active", function()
			enterBattleground()
			playToTheEnd(1, 2000, 800)
			for _, status in ipairs({ "complete", "error", "queued", "confirm" }) do
				bg.status, bg.winner, bg.instanceName = status, nil, "Alterac Valley"
				game.fire("UPDATE_BATTLEFIELD_STATUS", 1)
				game.fire("PLAYER_ENTERING_WORLD")
				assert.is_nil(char().open)
			end
			assert.are.equal(1, #char().matches)
		end)

		it("tells Session the battleground ended when filling the faction at the end", function()
			local snaps = {}
			local original = ns.Session.OnEnterBattleground
			ns.Session.OnEnterBattleground = function(store, snap)
				snaps[#snaps + 1] = snap
				return original(store, snap)
			end
			bg.faction = nil
			enterBattleground()
			assert.is_nil(char().open.faction)
			assert.is_false(snaps[#snaps].ended)
			bg.faction, bg.now, bg.winner = "Horde", 2000, 0
			bg.scores = { { "Tester", 1, 2, 3 } }
			game.fire("UPDATE_BATTLEFIELD_STATUS", 1)
			assert.is_true(snaps[#snaps].ended)
			assert.are.equal(1, #char().matches)
			assert.are.equal("win", char().matches[1].result)
			assert.is_nil(char().open)
		end)

		it("opens nothing while porting out of a finished match with no active slot", function()
			enterBattleground()
			playToTheEnd(1, 2000, 800)
			-- Still inside the instance, the slot already gone and the winner cleared.
			bg.now, bg.status, bg.winner, bg.instanceName = 2010, nil, nil, "Alterac Valley"
			game.fire("UPDATE_BATTLEFIELD_STATUS", 1)
			assert.is_nil(char().open)
			portOut()
			assert.is_nil(char().open)
			assert.are.equal(1, #char().matches)
		end)
	end)

	it("closes the match as left when the player ports out before the end", function()
		enterBattleground()
		bg.now, bg.honor = 1300, 520
		portOut()
		local match = char().matches[1]
		assert.are.equal("left", match.result)
		assert.are.equal(300, match.duration)
		assert.are.equal(520, match.honorAfter)
		assert.is_nil(char().open)
	end)

	it("notifies matchesChanged after each Session outcome, and a listener bug records anyway", function()
		local notified = 0
		ns.Listen("matchesChanged", function()
			notified = notified + 1
		end)
		ns.Listen("matchesChanged", function()
			error("view bug")
		end)
		enterBattleground()
		assert.is_true(notified >= 1)
		local opened = notified
		bg.now, bg.honor = 1300, 520
		portOut()
		assert.is_true(notified > opened)
		assert.are.equal("left", char().matches[1].result)
		assert.is_true(#game.errors >= 2)
	end)

	it("records the real result when the player ports out after the winner", function()
		enterBattleground()
		bg.winner = 1
		game.fire("UPDATE_BATTLEFIELD_STATUS", 1)
		portOut()
		assert.are.equal(1, #char().matches)
		assert.are.equal("loss", char().matches[1].result)
	end)

	it("applies a currency update shortly after the end, and none later", function()
		enterBattleground()
		bg.winner = 0
		bg.scores = { { "Tester", 1, 1, 1 } }
		game.fire("UPDATE_BATTLEFIELD_SCORE")
		bg.now, bg.honor = 1030, 700
		game.fire("CURRENCY_DISPLAY_UPDATE")
		assert.are.equal(700, char().matches[1].honorAfter)
		bg.now, bg.honor = 1000 + ns.Tracker.HONOR_WINDOW + 1, 900
		game.fire("CURRENCY_DISPLAY_UPDATE")
		assert.are.equal(700, char().matches[1].honorAfter)
	end)

	it("reads honor again on a timer, for a client without CURRENCY_DISPLAY_UPDATE", function()
		enterBattleground()
		bg.winner = 0
		bg.scores = { { "Tester", 1, 1, 1 } }
		game.fire("UPDATE_BATTLEFIELD_SCORE")
		bg.honor = 640
		runTimers()
		assert.are.equal(640, char().matches[1].honorAfter)
	end)

	describe("honor", function()
		it("is nil, never 0, when no source answers", function()
			bg.honor = nil
			assert.is_nil(ns.Tracker.ReadHonor())
			enterBattleground()
			assert.is_nil(char().open.honorBefore)
		end)

		it("falls back to GetHonorCurrency", function()
			bg.honor = nil
			game.setGlobal("GetHonorCurrency", function()
				return 42
			end)
			assert.are.equal(42, ns.Tracker.ReadHonor())
		end)

		it("survives a currency API that raises", function()
			game.setGlobal("C_CurrencyInfo", {
				GetCurrencyInfo = function()
					error("boom")
				end,
			})
			assert.is_nil(ns.Tracker.ReadHonor())
		end)

		it("reads the honor cap from the currency's maxQuantity", function()
			game.setGlobal("C_CurrencyInfo", {
				GetCurrencyInfo = function(id)
					if id == 1792 then
						return { name = "Honor", quantity = 1200, maxQuantity = 25000 }
					end
					return nil
				end,
			})
			assert.are.equal(25000, ns.Tracker.ReadHonorMax())
		end)

		it("reads the cap from the currency the honor was read from", function()
			bg.honorId = 392
			bg.honor = 300
			assert.are.equal(300, ns.Tracker.ReadHonor())
			local asked = {}
			game.setGlobal("C_CurrencyInfo", {
				GetCurrencyInfo = function(id)
					asked[#asked + 1] = id
					return { name = "Honor", quantity = 300, maxQuantity = id == 392 and 75000 or 1 }
				end,
			})
			assert.are.equal(75000, ns.Tracker.ReadHonorMax())
			assert.are.same({ 392 }, asked)
		end)

		it("is nil, never 0, when the game reports no cap", function()
			for _, max in ipairs({ 0, -1, "25000", 0 / 0 }) do
				game.setGlobal("C_CurrencyInfo", {
					GetCurrencyInfo = function()
						return { name = "Honor", quantity = 10, maxQuantity = max }
					end,
				})
				assert.is_nil(ns.Tracker.ReadHonorMax())
			end
			game.setGlobal("C_CurrencyInfo", {
				GetCurrencyInfo = function()
					error("boom")
				end,
			})
			assert.is_nil(ns.Tracker.ReadHonorMax())
			game.setGlobal("C_CurrencyInfo", nil)
			assert.is_nil(ns.Tracker.ReadHonorMax())
		end)
	end)

	it("logs each Session outcome only in debug mode", function()
		enterBattleground()
		for _, line in ipairs(game.chat) do
			assert.is_nil(line:find("tracker:", 1, true))
		end
		game.global("BGLedgerDB").settings.debug = true
		game.fire("PLAYER_ENTERING_WORLD")
		local found = false
		for _, line in ipairs(game.chat) do
			if line:find("tracker: continued Warsong Gulch", 1, true) then
				found = true
			end
		end
		assert.is_true(found)
	end)

	it("keeps working when the game APIs are missing", function()
		for _, name in ipairs(API) do
			if name ~= "UnitName" and name ~= "GetRealmName" and name ~= "time" then
				game.setGlobal(name, nil)
			end
		end
		game.fire("PLAYER_ENTERING_WORLD")
		game.fire("UPDATE_BATTLEFIELD_STATUS")
		game.fire("UPDATE_BATTLEFIELD_SCORE")
		game.fire("CURRENCY_DISPLAY_UPDATE")
		assert.is_nil(char().open)
	end)

	describe("reputation", function()
		-- C_Reputation as WoW Forever answers it: one table per faction the character sees.
		local function installReputation()
			game.setGlobal("C_Reputation", {
				GetFactionDataByID = function(id)
					local value = bg.reputation and bg.reputation[id]
					if value == nil then
						return nil
					end
					return {
						factionID = id,
						name = "Faction " .. id,
						reaction = 7,
						currentStanding = value,
						currentReactionThreshold = 21000,
						nextReactionThreshold = 42000,
					}
				end,
			})
		end

		local function win()
			bg.winner = bg.faction == "Horde" and 0 or 1
			bg.scores = { { "Tester", 1, 1, 1 } }
			game.fire("UPDATE_BATTLEFIELD_SCORE")
		end

		describe("ReadReputation", function()
			it("reads C_Reputation.GetFactionDataByID", function()
				bg.reputation = { [730] = 40653 }
				installReputation()
				assert.are.same({
					id = 730,
					name = "Faction 730",
					reaction = 7,
					value = 40653,
					min = 21000,
					max = 42000,
				}, ns.Tracker.ReadReputation(730))
			end)

			it("keeps the value when the game reports no threshold (Exalted)", function()
				game.setGlobal("C_Reputation", {
					GetFactionDataByID = function(id)
						return { name = "Stormpike Guard", reaction = 8, currentStanding = 42999 + id - 730 }
					end,
				})
				assert.are.same(
					{ id = 730, name = "Stormpike Guard", reaction = 8, value = 42999 },
					ns.Tracker.ReadReputation(730)
				)
			end)

			it("records the gain of the match that reaches Exalted", function()
				bg.map, bg.faction, bg.reputation = "Alterac Valley", "Alliance", { [730] = 41900 }
				game.setGlobal("C_Reputation", {
					GetFactionDataByID = function(id)
						local value = bg.reputation[id]
						local exalted = value ~= nil and value >= 42000
						return value ~= nil
								and {
									name = "Stormpike Guard",
									reaction = exalted and 8 or 7,
									currentStanding = value,
									currentReactionThreshold = exalted and 42000 or 21000,
									nextReactionThreshold = not exalted and 42000 or nil,
								}
							or nil
					end,
				})
				enterBattleground()
				bg.reputation[730] = 42300
				win()
				assert.are.same({ [730] = 400 }, char().matches[1].reputation)
			end)

			it("falls back to GetFactionInfoByID", function()
				game.setGlobal("GetFactionInfoByID", function(id)
					return "Stormpike Guard", "", 6, 9000, 21000, 20900 + id - 730
				end)
				assert.are.same({
					id = 730,
					name = "Stormpike Guard",
					reaction = 6,
					value = 20900,
					min = 9000,
					max = 21000,
				}, ns.Tracker.ReadReputation(730))
			end)

			it("falls back to GetFactionInfoByID when C_Reputation has no answer", function()
				bg.reputation = {}
				installReputation()
				game.setGlobal("GetFactionInfoByID", function()
					return "Stormpike Guard", "", 6, 9000, 21000, 20900
				end)
				assert.are.equal(20900, ns.Tracker.ReadReputation(730).value)
			end)

			it("is nil, never zeros, when no API answers", function()
				assert.is_nil(ns.Tracker.ReadReputation(730))
				game.setGlobal("C_Reputation", {
					GetFactionDataByID = function()
						error("boom")
					end,
				})
				game.setGlobal("GetFactionInfoByID", function()
					return nil
				end)
				assert.is_nil(ns.Tracker.ReadReputation(730))
				game.setGlobal("C_Reputation", {
					GetFactionDataByID = function()
						return { name = "Warsong Outriders" }
					end,
				})
				assert.is_nil(ns.Tracker.ReadReputation(889))
				assert.is_nil(ns.Tracker.ReadReputation(nil))
				assert.is_nil(ns.Tracker.ReadReputation("730"))
			end)
		end)

		it("records the Frostwolf Clan gain of an Alterac Valley match for a Horde player", function()
			bg.map, bg.reputation = "Alterac Valley", { [729] = 30000, [730] = 1000 }
			installReputation()
			enterBattleground()
			assert.are.same({ [729] = 30000 }, char().open.reputationBefore)
			bg.reputation[729], bg.reputation[730] = 30290, 1500
			win()
			assert.are.same({ [729] = 290 }, char().matches[1].reputation)
		end)

		it("records the Silverwing Sentinels gain of a Warsong Gulch match for an Alliance player", function()
			bg.faction, bg.reputation = "Alliance", { [890] = 5000 }
			installReputation()
			enterBattleground()
			bg.reputation[890] = 5035
			win()
			assert.are.equal("win", char().matches[1].result)
			assert.are.same({ [890] = 35 }, char().matches[1].reputation)
		end)

		it("settles the gain after the end, within the reputation window only", function()
			assert.is_true(ns.Tracker.REPUTATION_WINDOW >= ns.Tracker.HONOR_SETTLE)
			assert.is_true(ns.Tracker.REPUTATION_WINDOW < ns.Tracker.HONOR_WINDOW)
			bg.reputation = { [889] = 5000 }
			installReputation()
			enterBattleground()
			bg.reputation[889] = 5035
			win()
			bg.now, bg.reputation[889] = 1005, 5070
			game.fire("UPDATE_FACTION")
			assert.are.same({ [889] = 70 }, char().matches[1].reputation)
			bg.now, bg.reputation[889] = 1000 + ns.Tracker.HONOR_SETTLE, 5080
			runTimers()
			assert.are.same({ [889] = 80 }, char().matches[1].reputation)
			-- A mark turn-in after the window, still inside the honor window, is not the match's.
			bg.now, bg.reputation[889] = 1000 + ns.Tracker.REPUTATION_WINDOW + 1, 5200
			game.fire("UPDATE_FACTION")
			assert.are.same({ [889] = 80 }, char().matches[1].reputation)
		end)

		-- Issue #69, seen in game: a mark turn-in seconds after a match gave its honor before
		-- QUEST_TURNED_IN and its reputation after it, both inside the match's windows.
		it("leaves the last match untouched by a mark turn-in right after it", function()
			bg.reputation = { [889] = 5000 }
			installReputation()
			enterBattleground()
			bg.reputation[889], bg.honor = 5035, 650
			win()
			local before = helper.copy(char().matches[1])
			assert.are.same({ [889] = 35 }, before.reputation)
			assert.are.equal(650, before.honorAfter)

			bg.now = 1005
			game.fire("QUEST_COMPLETE")
			bg.honor = 725
			game.fire("CURRENCY_DISPLAY_UPDATE", 1792, 725, 75)
			game.fire("QUEST_TURNED_IN", 8371, 0, 0)
			bg.reputation[889] = 5141
			game.fire("UPDATE_FACTION")
			runTimers()
			game.fire("PLAYER_ENTERING_WORLD")
			assert.are.same(before, char().matches[1])
		end)

		-- QUEST_COMPLETE fires for any quest: the match keeps every reading taken up to it,
		-- and only what arrives after it is no longer the match's (the accepted trade-off).
		it("keeps the late match reward read up to an unrelated QUEST_COMPLETE", function()
			bg.reputation = { [889] = 5000 }
			installReputation()
			enterBattleground()
			bg.reputation[889], bg.honor = 5035, 650
			win()
			-- The late bonus is in the game, its events not yet seen, when a quest window opens.
			bg.now, bg.honor, bg.reputation[889] = 1003, 700, 5070
			game.fire("QUEST_COMPLETE")
			assert.are.equal(700, char().matches[1].honorAfter)
			assert.are.same({ [889] = 70 }, char().matches[1].reputation)
			bg.now, bg.honor = 1010, 760
			game.fire("CURRENCY_DISPLAY_UPDATE")
			runTimers()
			assert.are.equal(700, char().matches[1].honorAfter)
		end)

		it("does not stop a match whose honor window is already over", function()
			game.global("BGLedgerDB").settings.debug = true
			enterBattleground()
			bg.winner = 0
			bg.scores = { { "Tester", 1, 1, 1 } }
			game.fire("UPDATE_BATTLEFIELD_SCORE")
			bg.now = 1000 + ns.Tracker.HONOR_WINDOW + 1
			game.fire("QUEST_COMPLETE")
			for _, line in ipairs(game.chat) do
				assert.falsy(line:find("stopped settling", 1, true))
			end
		end)

		it("settles the next match normally after a turn-in stopped the previous one", function()
			bg.reputation = { [889] = 5000 }
			installReputation()
			enterBattleground()
			win()
			game.fire("QUEST_COMPLETE")
			portOut()
			bg.map, bg.now = "Warsong Gulch", 2000
			enterBattleground()
			bg.reputation[889] = 5035
			win()
			bg.now, bg.honor, bg.reputation[889] = 2005, 900, 5070
			game.fire("CURRENCY_DISPLAY_UPDATE")
			assert.are.equal(900, char().matches[2].honorAfter)
			assert.are.same({ [889] = 70 }, char().matches[2].reputation)
		end)

		it("records the gain of a match left early once the reputation is read after leaving", function()
			bg.reputation = { [889] = 5000 }
			installReputation()
			enterBattleground()
			bg.now, bg.reputation[889] = 1200, 5010
			portOut()
			assert.are.equal("left", char().matches[1].result)
			assert.are.same({ [889] = 10 }, char().matches[1].reputation)
		end)

		it("records nothing for an unknown map", function()
			bg.map, bg.reputation = "Eye of the Storm", { [729] = 1, [730] = 1, [889] = 1, [890] = 1 }
			installReputation()
			enterBattleground()
			assert.is_nil(char().open.reputationBefore)
			bg.reputation[889] = 50
			win()
			assert.is_nil(char().matches[1].reputation)
		end)

		it("records nothing, never 0, when the reputation API is missing", function()
			enterBattleground()
			assert.is_nil(char().open.reputationBefore)
			win()
			game.fire("UPDATE_FACTION")
			runTimers()
			assert.is_nil(char().matches[1].reputation)
		end)

		it("logs the recorded gain in debug mode", function()
			game.global("BGLedgerDB").settings.debug = true
			bg.reputation = { [889] = 5000 }
			installReputation()
			enterBattleground()
			bg.reputation[889] = 5035
			win()
			local found = false
			for _, line in ipairs(game.chat) do
				if line:find("tracker: closed Warsong Gulch", 1, true) and line:find("reputation 889 35", 1, true) then
					found = true
				end
			end
			assert.is_true(found)
		end)
	end)

	describe("rank", function()
		-- C_MajorFactions as WoW Forever answers it for the PvP rank (faction 2800).
		local TOTALS = { [6] = 6750, [7] = 8400, [9] = 12150, [11] = 16600 }

		local function installRank()
			bg.rank = { level = 6, earned = 1410 }
			game.setGlobal("C_MajorFactions", {
				GetMajorFactionProgressionInfo = function(id)
					if id ~= 2800 or bg.rank == nil then
						return nil
					end
					return {
						renownLevel = bg.rank.level,
						renownReputationEarned = bg.rank.earned,
						renownLevelThreshold = 1650,
						maxLevel = 14,
						currentWeekProgressiveMaxLevel = 11,
						previousWeekProgressiveMaxLevel = 9,
						weekNumber = 6,
					}
				end,
				GetTotalReputationForRenownLevel = function(id, level)
					if id ~= 2800 then
						return nil
					end
					return TOTALS[level]
				end,
			})
		end

		local function win()
			bg.winner = bg.faction == "Horde" and 0 or 1
			bg.scores = { { "Tester", 1, 1, 1 } }
			game.fire("UPDATE_BATTLEFIELD_SCORE")
		end

		describe("ReadRank", function()
			it("reads the rank, the season total and the week's cap", function()
				installRank()
				assert.are.same({
					level = 6,
					earned = 1410,
					threshold = 1650,
					total = 8160,
					weekMaxLevel = 11,
					maxLevel = 14,
					weekCapTotal = 16600,
				}, ns.Tracker.ReadRank())
			end)

			it("is nil on a client without C_MajorFactions or without the rank's progress", function()
				assert.is_nil(ns.Tracker.ReadRank())
				game.setGlobal("C_MajorFactions", {})
				assert.is_nil(ns.Tracker.ReadRank())
				installRank()
				bg.rank = nil
				assert.is_nil(ns.Tracker.ReadRank())
			end)

			it("is nil when the progress raises or carries no numbers", function()
				game.setGlobal("C_MajorFactions", {
					GetMajorFactionProgressionInfo = function()
						error("boom")
					end,
				})
				assert.is_nil(ns.Tracker.ReadRank())
				game.setGlobal("C_MajorFactions", {
					GetMajorFactionProgressionInfo = function()
						return { renownLevel = "6", renownReputationEarned = 1410 }
					end,
				})
				assert.is_nil(ns.Tracker.ReadRank())
			end)

			it("reads the total of any level, nil when the game does not answer", function()
				assert.is_nil(ns.Tracker.ReadRankTotal(7))
				installRank()
				assert.are.equal(8400, ns.Tracker.ReadRankTotal(7))
				assert.are.equal(16600, ns.Tracker.ReadRankTotal(11))
				assert.is_nil(ns.Tracker.ReadRankTotal(13))
				assert.is_nil(ns.Tracker.ReadRankTotal("7"))
			end)

			it("keeps the reading without totals when GetTotalReputationForRenownLevel is missing", function()
				installRank()
				game.global("C_MajorFactions").GetTotalReputationForRenownLevel = nil
				local reading = ns.Tracker.ReadRank()
				assert.are.equal(6, reading.level)
				assert.are.equal(1410, reading.earned)
				assert.is_nil(reading.total)
				assert.is_nil(reading.weekCapTotal)
			end)
		end)

		it("records the rank on entering and after the end", function()
			installRank()
			enterBattleground()
			assert.are.same({ level = 6, earned = 1410, total = 8160 }, char().open.rankBefore)
			bg.rank.earned = 1600
			win()
			local match = char().matches[1]
			assert.are.same(
				{ level = 6, earned = 1600, total = 8350, weekMaxLevel = 11, weekCapTotal = 16600 },
				match.rankAfter
			)
			assert.are.equal(190, ns.Rank.MatchPoints(match))
		end)

		it("keeps the rank on entering across a /reload inside the battleground", function()
			installRank()
			enterBattleground()
			bg.rank.earned = 1500
			reload()
			game.fire("PLAYER_ENTERING_WORLD")
			game.fire("UPDATE_BATTLEFIELD_STATUS", 1)
			assert.are.equal(8160, char().open.rankBefore.total)
		end)

		it("records a match without rank fields on a client that reports no rank", function()
			enterBattleground()
			win()
			assert.is_nil(char().matches[1].rankBefore)
			assert.is_nil(char().matches[1].rankAfter)
		end)

		it("settles the rank after the end, across a level up, within the rank window only", function()
			assert.are.equal(ns.Tracker.HONOR_WINDOW, ns.Tracker.RANK_WINDOW)
			installRank()
			enterBattleground()
			bg.rank.earned = 1600
			win()
			bg.now, bg.rank.level, bg.rank.earned = 1005, 7, 50
			game.fire("UPDATE_FACTION")
			assert.are.equal(8450, char().matches[1].rankAfter.total)
			assert.are.equal(290, ns.Rank.MatchPoints(char().matches[1]))
			bg.now, bg.rank.earned = 1000 + ns.Tracker.HONOR_SETTLE, 80
			runTimers()
			assert.are.equal(8480, char().matches[1].rankAfter.total)
			bg.now, bg.rank.earned = 1000 + ns.Tracker.RANK_WINDOW + 1, 500
			game.fire("CURRENCY_DISPLAY_UPDATE")
			assert.are.equal(8480, char().matches[1].rankAfter.total)
		end)

		it("stops settling the rank at a quest turn-in right after the match", function()
			installRank()
			enterBattleground()
			bg.rank.earned = 1600
			win()
			bg.now = 1005
			game.fire("QUEST_COMPLETE")
			bg.rank.earned = 1650
			game.fire("UPDATE_FACTION")
			game.fire("CURRENCY_DISPLAY_UPDATE")
			assert.are.equal(8350, char().matches[1].rankAfter.total)
		end)
	end)
end)
