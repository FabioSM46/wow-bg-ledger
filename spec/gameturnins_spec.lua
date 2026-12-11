local helper = require("spec.helper")

-- Game/TurnIns.lua against a stubbed client: the bags, the honor and the reputations live in
-- `game state`, and C_Timer.After queues its callbacks until a test runs them. The events
-- follow the order verified on WoW Forever (issue #69): QUEST_COMPLETE, the honor update,
-- QUEST_TURNED_IN with the marks already gone, then the reputation update.
describe("mark turn-in recorder", function()
	local FILES = {
		"Core.lua",
		"Logic/Result.lua",
		"Logic/Stats.lua",
		"Logic/Scoreboard.lua",
		"Logic/Reputation.lua",
		"Logic/TurnIns.lua",
		"Logic/Rank.lua",
		"Logic/Session.lua",
		"Logic/Schema.lua",
		"Game/Slash.lua",
		"Game/Debug.lua",
		"Game/Tracker.lua",
		"Game/TurnIns.lua",
	}
	local API = {
		"C_CurrencyInfo",
		"C_Item",
		"C_Reputation",
		"C_Timer",
		"GetItemCount",
		"GetItemInfo",
		"GetRealmName",
		"UnitName",
		"time",
	}
	local KEY = "Tester-Realm"
	local AV_MARK, STORMPIKE = 20560, 730
	local game, ns, state, timers

	local function install()
		game.setGlobal("UnitName", function()
			return state.name
		end)
		game.setGlobal("GetRealmName", function()
			return "Realm"
		end)
		game.setGlobal("time", function()
			return state.now
		end)
		game.setGlobal("GetItemCount", function(id)
			if state.marks == nil then
				return nil
			end
			return state.marks[id] or 0
		end)
		game.setGlobal("C_CurrencyInfo", {
			GetCurrencyInfo = function(id)
				if state.honor ~= nil and id == 1792 then
					return { name = "Honor Points", quantity = state.honor }
				end
				return nil
			end,
		})
		game.setGlobal("C_Reputation", {
			GetFactionDataByID = function(id)
				local value = state.reputation[id]
				if value == nil then
					return nil
				end
				return { name = "Faction " .. id, reaction = 7, currentStanding = value }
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

	local function char()
		return game.global("BGLedgerDB").chars[KEY]
	end

	-- The recorded turn-ins: none when the character entry was never created.
	local function recorded()
		local entry = char()
		return entry and entry.turnins or {}
	end

	-- One turn-in in the verified order. spent marks of AV_MARK, honor and reputation gains.
	local function turnIn(questId, spent, honor, reputation)
		game.fire("QUEST_COMPLETE")
		state.now = state.now + 1
		if honor ~= nil and state.honor ~= nil then
			state.honor = state.honor + honor
			game.fire("CURRENCY_DISPLAY_UPDATE", 1792, state.honor, honor)
		end
		if state.marks ~= nil then
			state.marks[AV_MARK] = state.marks[AV_MARK] - spent
		end
		game.fire("QUEST_TURNED_IN", questId, 0, 0)
		if reputation ~= nil and state.reputation[STORMPIKE] ~= nil then
			state.reputation[STORMPIKE] = state.reputation[STORMPIKE] + reputation
			game.fire("CHAT_MSG_COMBAT_FACTION_CHANGE", "Reputation with Stormpike Guard increased.")
			game.fire("UPDATE_FACTION")
		end
		game.fire("BAG_UPDATE_DELAYED")
	end

	before_each(function()
		game = helper.stubGame()
		timers = {}
		state = {
			name = "Tester",
			now = 1767500000,
			marks = { [AV_MARK] = 6 },
			honor = 13410,
			reputation = { [STORMPIKE] = 40000 },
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

	it("uses the mark items the debug probe reads", function()
		assert.are.same(ns.Debug.MARK_ITEM_IDS, ns.TurnIns.MARK_ITEM_IDS)
	end)

	it("records a 3-mark turn-in with the honor and reputation read from the game", function()
		turnIn(8383, 3, 75, 106)
		assert.are.same({}, recorded())
		assert.are.equal(ns.GameTurnIns.TURN_IN_SETTLE, timers[1].seconds)
		runTimers()
		assert.are.same({
			{
				at = 1767500001,
				questId = 8383,
				marks = { [AV_MARK] = 3 },
				honor = 75,
				reputation = { [STORMPIKE] = 106 },
			},
		}, char().turnins)
	end)

	it("records nothing for a quest that spends no mark", function()
		turnIn(1234, 0, 250, 50)
		runTimers()
		assert.are.same({}, recorded())
	end)

	it("records nothing when the turn-in window was never seen", function()
		state.marks[AV_MARK] = 3
		game.fire("QUEST_TURNED_IN", 8383, 0, 0)
		runTimers()
		assert.are.same({}, recorded())
	end)

	it("records nothing on a reading taken too long before the turn-in", function()
		game.fire("QUEST_COMPLETE")
		state.now = state.now + ns.GameTurnIns.BEFORE_MAX_AGE + 1
		state.marks[AV_MARK] = 3
		game.fire("QUEST_TURNED_IN", 8383, 0, 0)
		runTimers()
		assert.are.same({}, recorded())
	end)

	it("keeps the honor nil and the reputation empty, never 0, when the game reports neither", function()
		state.honor = nil
		state.reputation = {}
		turnIn(8383, 3, 75, 106)
		runTimers()
		local record = char().turnins[1]
		assert.are.same({ [AV_MARK] = 3 }, record.marks)
		assert.is_nil(record.honor)
		assert.are.same({}, record.reputation)
	end)

	it("records nothing when the bags cannot be read", function()
		state.marks = nil
		turnIn(8383, 3, 75, 106)
		runTimers()
		assert.are.same({}, recorded())
	end)

	it("reads the marks through C_Item when GetItemCount is missing", function()
		local marks = state.marks
		game.setGlobal("GetItemCount", nil)
		game.setGlobal("C_Item", {
			GetItemCount = function(id)
				return marks[id] or 0
			end,
		})
		turnIn(8383, 3, 75, 106)
		runTimers()
		assert.are.same({ [AV_MARK] = 3 }, char().turnins[1].marks)
	end)

	it("records two quick turn-ins apart when the second starts before the first settles", function()
		turnIn(8383, 3, 75, 106)
		turnIn(8383, 3, 75, 106)
		runTimers()
		local turnins = char().turnins
		assert.are.equal(2, #turnins)
		for _, record in ipairs(turnins) do
			assert.are.same({ [AV_MARK] = 3 }, record.marks)
			assert.are.equal(75, record.honor)
			assert.are.same({ [STORMPIKE] = 106 }, record.reputation)
		end
	end)

	it("records at once on a client without C_Timer", function()
		game.setGlobal("C_Timer", nil)
		turnIn(8383, 3, 75, nil)
		assert.are.equal(1, #char().turnins)
		assert.are.equal(75, char().turnins[1].honor)
	end)

	it("notifies turninsChanged once per recorded turn-in", function()
		local heard = 0
		ns.Listen("turninsChanged", function()
			heard = heard + 1
		end)
		turnIn(1234, 0, 250, nil)
		runTimers()
		assert.are.equal(0, heard)
		turnIn(8383, 3, 75, 106)
		runTimers()
		assert.are.equal(1, heard)
	end)

	it("logs each recorded turn-in only in debug mode", function()
		turnIn(8383, 3, 75, 106)
		runTimers()
		for _, line in ipairs(game.chat) do
			assert.falsy(line:find("turn-in:", 1, true))
		end
		game.global("BGLedgerDB").settings.debug = true
		turnIn(8383, 3, 75, 106)
		runTimers()
		local found = false
		for _, line in ipairs(game.chat) do
			if line:find("turn-in: recorded quest 8383, marks 20560=3, honor 75, reputation 730=106", 1, true) then
				found = true
			end
		end
		assert.is_true(found)
	end)

	it("records nothing while the saved data is unusable", function()
		ns.db = nil
		turnIn(8383, 3, 75, 106)
		assert.has_no.errors(runTimers)
	end)

	describe("Names", function()
		it("reads the mark names through C_Item, then GetItemInfo, and the visible factions", function()
			game.setGlobal("C_Item", {
				GetItemNameByID = function(id)
					if id == AV_MARK then
						return "Alpha Mark"
					end
					return nil
				end,
			})
			game.setGlobal("GetItemInfo", function(id)
				if id == 20558 then
					return "Beta Mark"
				end
				return nil
			end)
			local names = ns.GameTurnIns.Names()
			assert.are.same({ [AV_MARK] = "Alpha Mark", [20558] = "Beta Mark" }, names.marks)
			-- Only Stormpike reads in the stubbed client: the other factions are absent.
			assert.are.same({ [STORMPIKE] = "Faction 730" }, names.factions)
		end)

		it("leaves every name absent on a client that answers nothing, or raises", function()
			state.reputation = {}
			game.setGlobal("GetItemInfo", function()
				error("item not cached")
			end)
			assert.are.same({ marks = {}, factions = {} }, ns.GameTurnIns.Names())
		end)
	end)
end)
