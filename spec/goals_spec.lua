local helper = require("spec.helper")

-- Game/Goals.lua: the pure Goals.Command / Goals.Describe pair, then /bgl goal against a
-- stubbed game, from the slash command to the saved variables.
describe("Goals", function()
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
		"Game/Goals.lua",
	}
	local API = { "C_CurrencyInfo", "C_Reputation", "GetRealmName", "UnitFactionGroup", "UnitName" }
	local KEY = "Tester-Realm"
	local NAMES = { [729] = "Frostwolf Clan", [889] = "Warsong Outriders", [510] = "The Defilers" }
	local game, ns, Goals

	-- A v5 store as a v5 build left it: a Horde character with Warsong Gulch reputation.
	local function v5Store()
		return {
			schemaVersion = 5,
			settings = {
				marks = { win = 3, draw = 1, loss = 1, left = 0 },
				winrateCountsDrawsAndLeaves = true,
				debug = false,
				window = { point = "CENTER", relativePoint = "CENTER", x = 0, y = 0, tab = "summary" },
				minimap = { angle = 225, hidden = false },
			},
			chars = {
				[KEY] = {
					matches = {
						{
							map = "Warsong Gulch",
							faction = "Horde",
							startedAt = 1767225600,
							endedAt = 1767226500,
							duration = 900,
							result = "win",
							honorBefore = 15230,
							honorAfter = 15580,
							score = { killingBlows = 11, honorableKills = 38, deaths = 5, honorGained = 350 },
							reputationBefore = { [889] = 4200 },
							reputation = { [889] = 35 },
						},
					},
				},
			},
		}
	end

	local function context(fields)
		local out = {
			factionName = function(id)
				return NAMES[id]
			end,
		}
		for key, value in pairs(fields or {}) do
			out[key] = value
		end
		return out
	end

	local function bgl(message)
		game.global("SlashCmdList").BGLEDGER(message)
	end

	before_each(function()
		game = helper.stubGame()
		game.setGlobal("UnitName", function()
			return "Tester"
		end)
		game.setGlobal("GetRealmName", function()
			return "Realm"
		end)
		game.setGlobal("UnitFactionGroup", function()
			return "Horde"
		end)
		game.setGlobal("C_CurrencyInfo", {
			GetCurrencyInfo = function(id)
				if id == 1792 then
					return { name = "Honor", quantity = 15580, maxQuantity = 25000 }
				end
				return nil
			end,
		})
		game.setGlobal("C_Reputation", {
			GetFactionDataByID = function(id)
				if NAMES[id] == nil then
					return nil
				end
				return { name = NAMES[id], reaction = 5, currentStanding = 4235 }
			end,
		})
		ns = helper.load(FILES)
		Goals = ns.Goals
	end)

	after_each(function()
		for _, name in ipairs(API) do
			game.setGlobal(name, nil)
		end
		game.restore()
	end)

	describe("Command", function()
		it("describes the goals with no arguments, creating them on an old store", function()
			local db = { settings = {}, chars = {} }
			local lines = Goals.Command(db, "", context({ side = "Horde", matches = {} }))
			assert.are.same({ "Goals: honor 25000, Frostwolf Clan (729, automatic) to Exalted, PvP rank next." }, lines)
			assert.are.same({ honorTarget = 25000, standing = "exalted" }, db.settings.goals)
		end)

		it("names the automatic faction from the recorded reputation", function()
			local db = v5Store()
			local lines = Goals.Command(db, "", context({ side = "Horde", matches = db.chars[KEY].matches }))
			assert.are.same(
				{ "Goals: honor 25000, Warsong Outriders (889, automatic) to Exalted, PvP rank next." },
				lines
			)
		end)

		it("says automatic when the side is unknown", function()
			local lines = Goals.Command({}, "", context())
			assert.are.same({ "Goals: honor 25000, the automatic faction to Exalted, PvP rank next." }, lines)
		end)

		it("sets the honor target", function()
			local db = {}
			local lines = Goals.Command(db, "honor 15000", context({ maxHonor = 25000 }))
			assert.are.equal(15000, db.settings.goals.honorTarget)
			assert.are.equal("honor target set to 15000.", lines[1])
			assert.truthy(lines[2]:find("Goals: honor 15000,", 1, true))

			Goals.Command(db, "HONOR   1234.9", context())
			assert.are.equal(1234, db.settings.goals.honorTarget)
		end)

		it("caps the honor target to the game's maximum", function()
			local db = {}
			local lines = Goals.Command(db, "honor 40000", context({ maxHonor = 25000 }))
			assert.are.equal(25000, db.settings.goals.honorTarget)
			assert.are.equal("honor target capped to the game's maximum, 25000.", lines[1])

			-- Without a known maximum the target is kept as typed.
			Goals.Command(db, "honor 40000", context())
			assert.are.equal(40000, db.settings.goals.honorTarget)
		end)

		it("refuses an honor target that is not a positive number and keeps the old one", function()
			local db = { settings = { goals = { honorTarget = 10000 } } }
			for _, value in ipairs({ "", "0", "-5", "0.5", "lots", "inf", "nan" }) do
				local lines = Goals.Command(db, "honor " .. value, context())
				assert.are.equal(1, #lines)
				assert.truthy(lines[1]:find("must be a number of at least 1", 1, true))
				assert.are.equal(10000, db.settings.goals.honorTarget)
			end
		end)

		it("sets a battleground faction and back to automatic", function()
			local db = {}
			local lines = Goals.Command(db, "faction 510", context({ side = "Horde" }))
			assert.are.equal(510, db.settings.goals.faction)
			assert.are.equal("reputation faction set to The Defilers (510).", lines[1])
			assert.are.equal("Goals: honor 25000, The Defilers (510) to Exalted, PvP rank next.", lines[2])

			lines = Goals.Command(db, "faction 730", context({ side = "Horde" }))
			assert.are.equal(730, db.settings.goals.faction)
			assert.are.equal("reputation faction set to faction 730.", lines[1])

			lines = Goals.Command(db, "faction AUTO", context({ side = "Horde" }))
			assert.is_nil(db.settings.goals.faction)
			assert.truthy(lines[1]:find("set to automatic", 1, true))
			assert.are.equal("Goals: honor 25000, Frostwolf Clan (729, automatic) to Exalted, PvP rank next.", lines[2])
		end)

		it("refuses a faction that is not a battleground faction and lists them", function()
			local db = { settings = { goals = { faction = 889 } } }
			for _, value in ipairs({ "", "72", "Stormpike", "730.5" }) do
				local lines = Goals.Command(db, "faction " .. value, context())
				assert.are.equal(1, #lines)
				assert.truthy(lines[1]:find("unknown battleground faction ID", 1, true))
				assert.truthy(
					lines[1]:find("Alliance 730 (Alterac Valley), 890 (Warsong Gulch), 509 (Arathi Basin)", 1, true)
				)
				assert.truthy(
					lines[1]:find("Horde 729 (Alterac Valley), 889 (Warsong Gulch), 510 (Arathi Basin)", 1, true)
				)
				assert.are.equal(889, db.settings.goals.faction)
			end
		end)

		it("sets the standing in any letter case", function()
			local db = {}
			local lines = Goals.Command(db, "standing Revered", context({ side = "Horde" }))
			assert.are.equal("revered", db.settings.goals.standing)
			assert.are.equal("reputation standing set to Revered.", lines[1])
			assert.truthy(lines[2]:find("to Revered, PvP rank next.", 1, true))
		end)

		it("sets the PvP rank goal, and next clears it", function()
			local db = {}
			local lines = Goals.Command(db, "rank 8", context())
			assert.are.equal(8, db.settings.goals.rankTarget)
			assert.are.equal("PvP rank goal set to rank 8.", lines[1])
			assert.truthy(lines[2]:find("PvP rank 8.", 1, true))
			lines = Goals.Command(db, "rank NEXT", context())
			assert.is_nil(db.settings.goals.rankTarget)
			assert.are.equal("PvP rank goal set to the next rank.", lines[1])
		end)

		it("refuses a PvP rank goal outside 1-14", function()
			local db = { settings = { goals = { rankTarget = 9 } } }
			for _, value in ipairs({ "", "0", "15", "7.5", "knight", "nan" }) do
				local lines = Goals.Command(db, "rank " .. value, context())
				assert.are.same({ "the PvP rank goal must be a rank from 1 to 14, or next." }, lines)
				assert.are.equal(9, db.settings.goals.rankTarget)
			end
		end)

		it("refuses an unknown standing and lists them", function()
			local db = { settings = { goals = { standing = "honored" } } }
			local lines = Goals.Command(db, "standing best friend", context())
			assert.are.same({
				"unknown standing. Standings: hated, hostile, unfriendly, neutral, friendly, honored, revered, exalted.",
			}, lines)
			assert.are.equal("honored", db.settings.goals.standing)
		end)

		it("prints the usage for an unknown goal", function()
			assert.are.same({ Goals.USAGE }, Goals.Command({}, "marks 30", context()))
		end)

		it("escapes a pipe in a faction name", function()
			local lines = Goals.Command({}, "faction 889", {
				factionName = function()
					return "Bad|cffName"
				end,
			})
			assert.are.equal("reputation faction set to Bad||cffName (889).", lines[1])
		end)

		it("does nothing on a store that is not a table", function()
			assert.are.same({ "the saved data is not loaded yet." }, Goals.Command(nil, "honor 5", context()))
		end)
	end)

	describe("/bgl goal", function()
		it("migrates a v5 store, prints the goals and changes nothing else", function()
			game.setGlobal("BGLedgerDB", v5Store())
			game.fire("ADDON_LOADED", "BGLedger")
			local before = #game.chat
			bgl("goal")
			assert.are.equal(before + 1, #game.chat)
			assert.truthy(
				game.chat[#game.chat]:find(
					"Goals: honor 25000, Warsong Outriders (889, automatic) to Exalted, PvP rank next.",
					1,
					true
				)
			)
			local saved = game.global("BGLedgerDB")
			assert.are.equal(8, saved.schemaVersion)
			-- The v7 step adds an empty turnins array to each character; the matches are kept.
			local expected = v5Store().chars
			for _, char in pairs(expected) do
				char.turnins = {}
			end
			assert.are.same(expected, saved.chars)
		end)

		it("sets every goal in the saved variables and prints it", function()
			game.setGlobal("BGLedgerDB", v5Store())
			game.fire("ADDON_LOADED", "BGLedger")
			bgl("goal honor 99999")
			bgl("goal faction 510")
			bgl("goal standing honored")
			local saved = game.global("BGLedgerDB")
			assert.are.same({ honorTarget = 25000, faction = 510, standing = "honored" }, saved.settings.goals)
			local text = table.concat(game.chat, "\n")
			assert.truthy(text:find("honor target capped to the game's maximum, 25000.", 1, true))
			assert.truthy(text:find("reputation faction set to The Defilers (510).", 1, true))
			assert.truthy(text:find("Goals: honor 25000, The Defilers (510) to Honored, PvP rank next.", 1, true))
		end)

		it("is refused with unusable saved data", function()
			game.setGlobal("BGLedgerDB", { schemaVersion = 99 })
			game.fire("ADDON_LOADED", "BGLedger")
			bgl("goal honor 100")
			assert.truthy(game.chat[#game.chat]:find("cannot use the saved data", 1, true))
			assert.is_nil(game.global("BGLedgerDB").settings)
		end)
	end)
end)
