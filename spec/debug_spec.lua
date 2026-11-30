local helper = require("spec.helper")

-- Game/Debug.lua against stubbed game globals, loaded after the files BGLedger.toc lists
-- before it. The battleground APIs are absent unless a test installs them.
describe("/bgl debug", function()
	local FILES = {
		"Core.lua",
		"Logic/Result.lua",
		"Logic/Stats.lua",
		"Logic/Scoreboard.lua",
		"Logic/Session.lua",
		"Logic/Schema.lua",
		"Game/Slash.lua",
		"Game/Debug.lua",
		"Game/Tracker.lua",
	}
	local game, ns
	local API = {
		"C_CurrencyInfo",
		"C_PvP",
		"GetBattlefieldInstanceRunTime",
		"GetBattlefieldScore",
		"GetBattlefieldStatus",
		"GetBattlefieldWinner",
		"GetHonorCurrency",
		"GetMaxBattlefieldID",
		"GetNumBattlefieldScores",
		"GetPVPLifetimeStats",
		"GetPVPSessionStats",
		"GetNormalizedRealmName",
		"GetRealmName",
		"IsInInstance",
		"UnitFullName",
		"UnitGUID",
		"UnitName",
	}

	local function bgl(message)
		game.global("SlashCmdList").BGLEDGER(message)
	end

	local function chatContains(text)
		for _, line in ipairs(game.chat) do
			if line:find(text, 1, true) then
				return true
			end
		end
		return false
	end

	before_each(function()
		game = helper.stubGame()
		for _, name in ipairs(API) do
			game.setGlobal(name, nil)
		end
		ns = helper.load(FILES)
	end)

	after_each(function()
		for _, name in ipairs(API) do
			game.setGlobal(name, nil)
		end
		game.restore()
	end)

	describe("toggle", function()
		it("flips settings.debug in the saved store and prints the new state", function()
			game.fire("ADDON_LOADED", "BGLedger")
			bgl("debug")
			assert.is_true(game.global("BGLedgerDB").settings.debug)
			assert.truthy(game.chat[1]:find("BGL debug", 1, true))
			assert.truthy(game.chat[1]:find("on$"))
			bgl("debug")
			assert.is_false(game.global("BGLedgerDB").settings.debug)
			assert.truthy(game.chat[2]:find("every event registered", 1, true))
			assert.truthy(game.chat[3]:find("off$"))
		end)

		it("keeps the setting across a reload", function()
			game.setGlobal("BGLedgerDB", nil)
			game.fire("ADDON_LOADED", "BGLedger")
			bgl("debug")
			local saved = game.global("BGLedgerDB")
			game.restore()
			game = helper.stubGame()
			game.setGlobal("BGLedgerDB", saved)
			ns = helper.load(FILES)
			game.fire("ADDON_LOADED", "BGLedger")
			assert.is_true(ns.Debug.IsOn())
		end)

		it("refuses to toggle with unusable saved data, but still dumps", function()
			game.setGlobal("BGLedgerDB", { schemaVersion = 99 })
			game.fire("ADDON_LOADED", "BGLedger")
			bgl("debug")
			assert.truthy(game.chat[2]:find("cannot toggle", 1, true))
			assert.are.same({ schemaVersion = 99 }, game.global("BGLedgerDB"))
			bgl("debug dump")
			assert.truthy(chatContains("dump winner="))
		end)

		it("refuses to toggle when settings is not a table, without raising", function()
			game.fire("ADDON_LOADED", "BGLedger")
			ns.db.settings = "broken"
			assert.has_no.errors(function()
				bgl("debug")
			end)
			assert.truthy(game.chat[1]:find("cannot toggle", 1, true))
		end)

		it("prints the usage for an unknown argument", function()
			game.fire("ADDON_LOADED", "BGLedger")
			bgl("debug nope")
			assert.truthy(game.chat[1]:find("usage", 1, true))
			assert.is_false(game.global("BGLedgerDB").settings.debug)
		end)
	end)

	describe("event lines", function()
		it("prints nothing while debug is off and does not read the game", function()
			game.fire("ADDON_LOADED", "BGLedger")
			local read = false
			game.setGlobal("GetBattlefieldWinner", function()
				read = true
			end)
			for _, event in ipairs(ns.Debug.EVENTS) do
				game.fire(event, 1)
			end
			assert.are.equal(0, #game.chat)
			assert.is_false(read)
		end)

		it("prints nothing before the saved data is loaded", function()
			game.fire("PLAYER_ENTERING_WORLD", true, false)
			assert.are.equal(0, #game.chat)
		end)

		it("prints one line per listed event with its arguments and the context", function()
			game.fire("ADDON_LOADED", "BGLedger")
			bgl("debug")
			game.setGlobal("GetBattlefieldWinner", function()
				return 1
			end)
			game.setGlobal("IsInInstance", function()
				return true, "pvp"
			end)
			game.setGlobal("GetBattlefieldInstanceRunTime", function()
				return 12345
			end)
			game.setGlobal("GetMaxBattlefieldID", function()
				return 2
			end)
			game.setGlobal("GetBattlefieldStatus", function(i)
				if i == 1 then
					return "active", "Warsong Gulch", 7, 10, 19
				end
				return "none", "", 0
			end)
			for _, event in ipairs(ns.Debug.EVENTS) do
				game.fire(event, "a", "", nil)
			end
			assert.are.equal(2 + #ns.Debug.EVENTS, #game.chat)
			local line = game.chat[3]
			assert.truthy(line:find('UPDATE_BATTLEFIELD_STATUS ["a"]', 1, true))
			assert.truthy(line:find("winner=(1)", 1, true))
			assert.truthy(line:find('inInstance=(true, "pvp")', 1, true))
			assert.truthy(line:find("runTime=(12345)", 1, true))
			assert.truthy(line:find('q1=("active", "Warsong Gulch", 7)', 1, true))
			assert.truthy(line:find('q2=("none", "", 0)', 1, true))
			assert.falsy(line:find("q3", 1, true))
		end)

		it("escapes chat markup and cuts long strings on a character boundary", function()
			game.fire("ADDON_LOADED", "BGLedger")
			bgl("debug")
			local long = string.rep("a", 59) .. "\195\169" .. "tail"
			game.fire("CHAT_MSG_BG_SYSTEM_NEUTRAL", "|cffff0000Red|r", long)
			local line = game.chat[3]
			assert.truthy(line:find('["||cffff0000Red||r", "' .. string.rep("a", 59) .. '"...]', 1, true))
		end)

		it("prints n/a for missing APIs and error for one that raises", function()
			game.fire("ADDON_LOADED", "BGLedger")
			bgl("debug")
			game.setGlobal("GetBattlefieldWinner", function()
				error("boom")
			end)
			assert.has_no.errors(function()
				game.fire("PLAYER_LEAVING_WORLD")
			end)
			local line = game.chat[3]
			assert.truthy(line:find("winner=error", 1, true))
			assert.truthy(line:find("inInstance=n/a", 1, true))
			assert.truthy(line:find("runTime=n/a", 1, true))
			assert.truthy(line:find("status=n/a", 1, true))
		end)
	end)

	describe("events the client does not know", function()
		it("are skipped at load, the addon keeps working and debug names them", function()
			game.restore()
			game = helper.stubGame()
			local createFrame = game.global("CreateFrame")
			game.setGlobal("CreateFrame", function(...)
				local frame = createFrame(...)
				local register = frame.RegisterEvent
				function frame:RegisterEvent(event)
					if event == "CURRENCY_DISPLAY_UPDATE" then
						error("Attempt to register unknown event")
					end
					register(self, event)
				end
				return frame
			end)
			assert.has_no.errors(function()
				ns = helper.load(FILES)
			end)
			assert.are.same({ "CURRENCY_DISPLAY_UPDATE" }, ns.skippedEvents)
			game.fire("ADDON_LOADED", "BGLedger")
			assert.is_table(ns.db)
			bgl("debug")
			assert.truthy(
				game.chat[2]:find("events skipped (unknown to this client): CURRENCY_DISPLAY_UPDATE", 1, true)
			)
			bgl("debug dump")
			assert.truthy(chatContains("events skipped (unknown to this client): CURRENCY_DISPLAY_UPDATE"))
			game.fire("PLAYER_LEAVING_WORLD")
			assert.truthy(chatContains("PLAYER_LEAVING_WORLD"))
		end)
	end)

	describe("dump", function()
		it("works with every API missing and never raises", function()
			game.fire("ADDON_LOADED", "BGLedger")
			assert.has_no.errors(function()
				bgl("debug dump")
			end)
			assert.truthy(chatContains("scoreboard: GetNumBattlefieldScores n/a"))
			assert.truthy(chatContains("C_CurrencyInfo.GetCurrencyInfo(392) n/a"))
			assert.truthy(chatContains("GetHonorCurrency n/a"))
			assert.truthy(chatContains("GetPVPSessionStats n/a"))
			assert.truthy(chatContains("GetPVPLifetimeStats n/a"))
			assert.truthy(chatContains("CreateLine: n/a"))
			assert.is_false(game.global("BGLedgerDB").settings.debug)
		end)

		it("prints the own scoreboard row, the honor values and CreateLine", function()
			game.fire("ADDON_LOADED", "BGLedger")
			game.setGlobal("UnitName", function()
				return "Me"
			end)
			game.setGlobal("GetNumBattlefieldScores", function()
				return 2
			end)
			game.setGlobal("GetBattlefieldScore", function(i)
				if i == 1 then
					return "Other-Realm", 1, 2, 3
				end
				return "Me", 4, 5, 6, 120
			end)
			game.setGlobal("C_CurrencyInfo", {
				GetCurrencyInfo = function(id)
					if id == 1901 then
						return { name = "Honor", quantity = 50 }
					end
					return nil
				end,
				GetCurrencyListSize = function()
					return 2
				end,
				GetCurrencyListInfo = function(i)
					return i == 2 and { name = "Honor Points", quantity = 50 } or { name = "Gold" }
				end,
				GetCurrencyListLink = function(i)
					return "currency:1901:" .. i
				end,
			})
			game.setGlobal("GetPVPSessionStats", function()
				return 3, 40
			end)
			local createFrame = game.global("CreateFrame")
			game.setGlobal("CreateFrame", function(...)
				local frame = createFrame(...)
				frame.CreateLine = function() end
				frame.CreateTexture = function() end
				return frame
			end)
			bgl("debug dump")
			assert.truthy(chatContains("scoreboard: 2 rows; C_PvP.GetScoreInfo n/a, UnitGUID n/a"))
			assert.truthy(chatContains('scoreboard: GetBattlefieldScore(1) ("Other-Realm", 1, 2, 3)'))
			assert.truthy(chatContains("scoreboard: C_PvP.GetScoreInfo(1) n/a"))
			assert.truthy(
				chatContains(
					"scoreboard: own row 2 of 2 found by GetBattlefieldScore (name): 4, 5, 6, honor 120, row guid nil"
				)
			)
			assert.truthy(chatContains('GetCurrencyInfo(1901) ({name="Honor", quantity=50})'))
			assert.truthy(chatContains("GetCurrencyInfo(392) ()"))
			assert.truthy(chatContains('currency list 2 {name="Honor Points", quantity=50} link=("currency:1901:2")'))
			assert.truthy(chatContains("1 of 2 currency list entries match 'honor'"))
			assert.truthy(chatContains("GetPVPSessionStats (3, 40)"))
			assert.truthy(chatContains("CreateLine: present, CreateTexture: present"))
		end)

		it("prints the character key and the realm source that answered", function()
			game.fire("ADDON_LOADED", "BGLedger")
			game.setGlobal("UnitName", function()
				return "Me"
			end)
			game.setGlobal("GetRealmName", function()
				return ""
			end)
			bgl("debug dump")
			assert.truthy(chatContains('character: key "Me" (realm source: none)'))
			game.setGlobal("UnitFullName", function()
				return "Me", "SomeRealm"
			end)
			bgl("debug dump")
			assert.truthy(chatContains('character: key "Me-SomeRealm" (realm source: UnitFullName)'))
		end)

		it("prints no key while the game names no character", function()
			game.fire("ADDON_LOADED", "BGLedger")
			bgl("debug dump")
			assert.truthy(chatContains("character: key nil (realm source: none)"))
		end)

		it("reports a scoreboard reader that raises as error, not present", function()
			game.fire("ADDON_LOADED", "BGLedger")
			game.setGlobal("UnitName", function()
				return "Me"
			end)
			game.setGlobal("GetNumBattlefieldScores", function()
				return 2
			end)
			game.setGlobal("GetBattlefieldScore", function()
				error("boom")
			end)
			bgl("debug dump")
			assert.truthy(
				chatContains("own row not found among 2 rows (C_PvP.GetScoreInfo n/a, GetBattlefieldScore error)")
			)
		end)

		it("prints row 1 of C_PvP.GetScoreInfo and the GUID match, and no other row", function()
			game.fire("ADDON_LOADED", "BGLedger")
			game.setGlobal("UnitName", function()
				return "Me"
			end)
			game.setGlobal("UnitGUID", function()
				return "Player-1-0001"
			end)
			game.setGlobal("GetNumBattlefieldScores", function()
				return 3
			end)
			local infos = {
				{
					name = "First-Realm",
					guid = "Player-1-0009",
					killingBlows = 1,
					honorableKills = 2,
					deaths = 3,
					extra = 9,
				},
				{ name = "Second-Realm", guid = "Player-1-0008", killingBlows = 0, honorableKills = 0, deaths = 0 },
				{
					name = "Renamed",
					guid = "Player-1-0001",
					killingBlows = 7,
					honorableKills = 8,
					deaths = 9,
					honorGained = 400,
				},
			}
			game.setGlobal("C_PvP", {
				GetScoreInfo = function(i)
					return infos[i]
				end,
			})
			bgl("debug dump")
			assert.truthy(chatContains('scoreboard: 3 rows; C_PvP.GetScoreInfo present, UnitGUID ("Player-1-0001")'))
			assert.truthy(chatContains("scoreboard: GetBattlefieldScore(1) n/a"))
			assert.truthy(
				chatContains(
					'C_PvP.GetScoreInfo(1) {name="First-Realm", guid="Player-1-0009", '
						.. "killingBlows=1, honorableKills=2, deaths=3, honorGained=nil}"
				)
			)
			assert.truthy(
				chatContains(
					'own row 3 of 3 found by C_PvP.GetScoreInfo (guid): 7, 8, 9, honor 400, row guid "Player-1-0001"'
				)
			)
			assert.is_false(chatContains("Second-Realm"))
			assert.is_false(chatContains("extra"))
		end)

		it("says when the own scoreboard row is missing", function()
			game.fire("ADDON_LOADED", "BGLedger")
			game.setGlobal("UnitName", function()
				return "Me"
			end)
			game.setGlobal("GetNumBattlefieldScores", function()
				return 0
			end)
			bgl("debug dump")
			assert.truthy(
				chatContains("own row not found among 0 rows (C_PvP.GetScoreInfo n/a, GetBattlefieldScore n/a)")
			)
			assert.is_false(chatContains("GetBattlefieldScore(1)"))
		end)
	end)
end)
