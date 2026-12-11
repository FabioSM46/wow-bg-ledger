local helper = require("spec.helper")

-- Game/Debug.lua against stubbed game globals, loaded after the files BGLedger.toc lists
-- before it. The battleground APIs are absent unless a test installs them.
describe("/bgl debug", function()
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
	local game, ns
	local API = {
		"issecretvalue",
		"C_Container",
		"C_CurrencyInfo",
		"C_Item",
		"C_MajorFactions",
		"C_PvP",
		"C_Reputation",
		"GetContainerItemLink",
		"GetContainerNumSlots",
		"GetFactionInfo",
		"GetFactionInfoByID",
		"GetItemCount",
		"GetItemInfo",
		"GetNumFactions",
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

		-- Seen in game (issue in v0.7.0): inside a battleground other players' scoreboard names
		-- are secret strings; measuring one raised and stopped the dump before the rank lines.
		it("prints a secret value as <secret> and goes on with the rest of the dump", function()
			game.fire("ADDON_LOADED", "BGLedger")
			game.setGlobal("issecretvalue", function(value)
				return value == "Hidden-Name"
			end)
			game.setGlobal("GetNumBattlefieldScores", function()
				return 1
			end)
			game.setGlobal("GetBattlefieldScore", function()
				return "Hidden-Name", 1, 2, 3, 40
			end)
			game.setGlobal("C_MajorFactions", {
				GetMajorFactionProgressionInfo = function()
					return { renownLevel = 6, renownReputationEarned = 1410 }
				end,
			})
			bgl("debug dump")
			assert.truthy(chatContains("scoreboard: GetBattlefieldScore(1) (<secret>, 1, 2, 3, 40)"))
			assert.falsy(chatContains("Hidden-Name"))
			assert.truthy(chatContains("rank: C_MajorFactions.GetMajorFactionProgressionInfo(2800)"))
			assert.are.same({}, game.errors)
		end)

		it("prints a secret value inside a table as <secret>", function()
			game.fire("ADDON_LOADED", "BGLedger")
			game.setGlobal("issecretvalue", function(value)
				return value == "Hidden-Name"
			end)
			game.setGlobal("GetNumBattlefieldScores", function()
				return 1
			end)
			game.setGlobal("C_PvP", {
				GetScoreInfo = function()
					return { name = "Hidden-Name", killingBlows = 1 }
				end,
			})
			bgl("debug dump")
			assert.truthy(chatContains("scoreboard: C_PvP.GetScoreInfo(1) {name=<secret>,"))
		end)

		it("prints the raw rank progress and the reading the tracker records", function()
			game.fire("ADDON_LOADED", "BGLedger")
			game.setGlobal("C_MajorFactions", {
				GetMajorFactionProgressionInfo = function(id)
					assert.are.equal(2800, id)
					return {
						renownLevel = 6,
						renownReputationEarned = 1410,
						renownLevelThreshold = 1650,
						maxLevel = 14,
						currentWeekProgressiveMaxLevel = 11,
					}
				end,
				GetTotalReputationForRenownLevel = function(_, level)
					return ({ [6] = 6750, [11] = 16600 })[level]
				end,
			})
			bgl("debug dump")
			assert.truthy(chatContains("rank: C_MajorFactions.GetMajorFactionProgressionInfo(2800) ({"))
			assert.truthy(chatContains("renownReputationEarned=1410"))
			assert.truthy(
				chatContains("rank: level=6 earned=1410 threshold=1650 total=8160 weekMax=11 weekCapTotal=16600 max=14")
			)
		end)

		it("says when the client reports no rank", function()
			game.fire("ADDON_LOADED", "BGLedger")
			bgl("debug dump")
			assert.truthy(chatContains("rank: C_MajorFactions.GetMajorFactionProgressionInfo(2800) n/a"))
			assert.truthy(chatContains("rank: no reading (GetTotalReputationForRenownLevel n/a)"))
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

	describe("turn-in events", function()
		local function installTurnInApis()
			game.setGlobal("GetItemCount", function(id)
				return id == 20560 and 3 or 0
			end)
			game.setGlobal("C_CurrencyInfo", {
				GetCurrencyInfo = function(id)
					return id == 1792 and { name = "Honor Points", quantity = 1075 } or nil
				end,
			})
		end

		it("print nothing while debug is off and do not read the game", function()
			game.fire("ADDON_LOADED", "BGLedger")
			local read = false
			game.setGlobal("GetItemCount", function()
				read = true
			end)
			for _, event in ipairs(ns.Debug.TURN_IN_EVENTS) do
				game.fire(event, 1)
			end
			assert.are.equal(0, #game.chat)
			assert.is_false(read)
		end)

		it("print one line each with the arguments, and the marks and honor at a quest turn-in", function()
			game.fire("ADDON_LOADED", "BGLedger")
			bgl("debug")
			installTurnInApis()
			game.fire("QUEST_TURNED_IN", 8371, 0, 0)
			game.fire("CHAT_MSG_COMBAT_FACTION_CHANGE", "Reputation with Frostwolf Clan increased by 100.")
			game.fire("UPDATE_FACTION")
			game.fire("BAG_UPDATE_DELAYED")
			game.fire("QUEST_COMPLETE")
			assert.are.equal(2 + #ns.Debug.TURN_IN_EVENTS, #game.chat)
			assert.truthy(
				game.chat[3]:find("QUEST_TURNED_IN [8371, 0, 0] marks 20560=3, 20558=0, 20559=0; honor 1075", 1, true)
			)
			assert.truthy(
				game.chat[4]:find('CHAT_MSG_COMBAT_FACTION_CHANGE ["Reputation with Frostwolf Clan increased', 1, true)
			)
			assert.truthy(game.chat[5]:find("UPDATE_FACTION []", 1, true))
			assert.falsy(game.chat[5]:find("winner=", 1, true))
		end)

		it("print n/a for missing readers and error for raising ones, without raising", function()
			game.fire("ADDON_LOADED", "BGLedger")
			bgl("debug")
			game.setGlobal("GetItemCount", function()
				error("boom")
			end)
			assert.has_no.errors(function()
				game.fire("QUEST_TURNED_IN", 8371)
			end)
			assert.truthy(chatContains("marks 20560=error, 20558=error, 20559=error; honor nil"))
		end)
	end)

	describe("dump of marks and factions", function()
		it("prints n/a for every missing API", function()
			game.fire("ADDON_LOADED", "BGLedger")
			assert.has_no.errors(function()
				bgl("debug dump")
			end)
			assert.truthy(chatContains("mark: 20560 name n/a count n/a"))
			assert.truthy(chatContains("marks: bag scan n/a (no container API)"))
			assert.truthy(chatContains("faction: 730 C_Reputation n/a, GetFactionInfoByID n/a"))
			assert.truthy(chatContains("faction: reputation list n/a"))
		end)

		it("prints error for APIs that raise and never raises itself", function()
			game.fire("ADDON_LOADED", "BGLedger")
			local function boom()
				error("boom")
			end
			for _, name in ipairs({ "GetItemCount", "GetItemInfo", "GetFactionInfoByID", "GetNumFactions" }) do
				game.setGlobal(name, boom)
			end
			game.setGlobal("C_Container", { GetContainerNumSlots = boom })
			game.setGlobal("C_Reputation", { GetFactionDataByID = boom })
			assert.has_no.errors(function()
				bgl("debug dump")
			end)
			assert.truthy(chatContains("mark: 20558 name error count error"))
			assert.truthy(chatContains("marks: bag scan via C_Container, 0 slots, 0 other marks"))
			assert.truthy(chatContains("faction: 889 C_Reputation error, GetFactionInfoByID error"))
			assert.truthy(chatContains("faction: reputation list error"))
		end)

		it("reads the modern APIs and finds other marks and battleground factions", function()
			game.fire("ADDON_LOADED", "BGLedger")
			local names = { [20560] = "Alterac Valley Mark of Honor", [99001] = "Example Mark of Honor" }
			game.setGlobal("C_Item", {
				GetItemNameByID = function(id)
					return names[id]
				end,
				GetItemCount = function(id)
					return id == 99001 and 2 or 0
				end,
			})
			local bags = {
				[0] = { { itemID = 20560, hyperlink = "|Hitem:20560|h[Alterac Valley Mark of Honor]|h" }, {} },
				[1] = { { itemID = 99001 }, { itemID = 4540, hyperlink = "|Hitem:4540|h[Tough Hunk of Bread]|h" } },
			}
			game.setGlobal("C_Container", {
				GetContainerNumSlots = function(bag)
					return bags[bag] and #bags[bag] or 0
				end,
				GetContainerItemInfo = function(bag, slot)
					local info = bags[bag][slot]
					return info.itemID and info or nil
				end,
			})
			local list = {
				{ name = "Alliance Forces", isHeader = true },
				{ name = "Stormpike Guard", factionID = 730, reaction = 5, currentStanding = 3100 },
				{ name = "Example Islands Expedition", factionID = 99002, reaction = 4, currentStanding = 100 },
				{ name = "Cities", isHeader = true },
				{ name = "Stormwind", factionID = 72, reaction = 6, currentStanding = 9000 },
			}
			game.setGlobal("C_Reputation", {
				GetFactionDataByID = function(id)
					if id == 730 then
						return {
							name = "Stormpike Guard",
							reaction = 5,
							currentStanding = 3100,
							currentReactionThreshold = 3000,
							nextReactionThreshold = 9000,
						}
					end
				end,
				GetNumFactions = function()
					return #list
				end,
				GetFactionDataByIndex = function(i)
					return list[i]
				end,
			})
			bgl("debug dump")
			assert.truthy(chatContains('mark: 20560 "Alterac Valley Mark of Honor" count 0'))
			assert.truthy(chatContains("mark: 20558 name nil count 0"))
			assert.truthy(chatContains('mark: 99001 "Example Mark of Honor" count 2 (bag scan)'))
			assert.truthy(chatContains("marks: bag scan via C_Container, 4 slots, 1 other marks"))
			assert.is_false(chatContains("Bread"))
			assert.truthy(
				chatContains('faction: 730 C_Reputation "Stormpike Guard" reaction 5 standing 3100 (3000-9000)')
			)
			assert.truthy(chatContains("faction: 729 C_Reputation nil, GetFactionInfoByID n/a"))
			assert.truthy(
				chatContains('faction: list 3 "Example Islands Expedition" id 99002 under "Alliance Forces" (4, 100)')
			)
			assert.is_false(chatContains("Stormwind"))
			assert.truthy(chatContains("faction: reputation list via C_Reputation, 5 entries, 1 other matches"))
		end)

		it("falls back to the legacy APIs", function()
			game.fire("ADDON_LOADED", "BGLedger")
			game.setGlobal("GetItemInfo", function(id)
				return id == 20558 and "Warsong Gulch Mark of Honor" or nil
			end)
			game.setGlobal("GetItemCount", function()
				return 1
			end)
			game.setGlobal("GetContainerNumSlots", function(bag)
				return bag == 0 and 1 or 0
			end)
			game.setGlobal("GetContainerItemLink", function()
				return "|cffffffff|Hitem:99003::::|h[Other Mark of Honor]|h|r"
			end)
			game.setGlobal("GetFactionInfoByID", function(id)
				return "Faction " .. id, "description", 4, 0, 3000, 250
			end)
			game.setGlobal("GetNumFactions", function()
				return 3
			end)
			game.setGlobal("GetFactionInfo", function(i)
				if i == 1 then
					return "Horde Forces", "", 4, 0, 0, 0, false, false, true
				elseif i == 2 then
					-- An older signature with no factionID: the candidate is excluded by name.
					return "Faction 510", "", 4, 0, 3000, 250, false, false, false, false
				end
				return "Example Outriders",
					"",
					5,
					3000,
					9000,
					4000,
					false,
					false,
					false,
					false,
					true,
					false,
					true,
					99004
			end)
			bgl("debug dump")
			assert.truthy(chatContains('mark: 20558 "Warsong Gulch Mark of Honor" count 1'))
			assert.truthy(chatContains('mark: 99003 "Other Mark of Honor" count 1 (bag scan)'))
			assert.truthy(chatContains("marks: bag scan via GetContainerNumSlots, 1 slots, 1 other marks"))
			assert.truthy(chatContains('faction: 510 GetFactionInfoByID ("Faction 510", 4, 0, 3000, 250)'))
			assert.truthy(chatContains('faction: list 3 "Example Outriders" id 99004 under "Horde Forces" (5, 4000)'))
			assert.truthy(chatContains("faction: reputation list via GetNumFactions, 3 entries, 1 other matches"))
			assert.is_false(chatContains("faction: list 2"))
		end)
	end)
end)
