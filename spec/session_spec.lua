local helper = require("spec.helper")

describe("Session", function()
	local Session, store

	-- Stands for a field the game did not report: a nil in a table literal is no entry.
	local NONE = {}

	local function enter(overrides)
		local snap = { map = "Warsong Gulch", instanceId = 7, faction = "Horde", now = 1000, honor = 500 }
		for k, v in pairs(overrides or {}) do
			if v == NONE then
				snap[k] = nil
			else
				snap[k] = v
			end
		end
		return snap
	end

	-- A simulated /reload: SavedVariables are written and read back, so the store is a copy.
	local function reload(s)
		return helper.copy(s)
	end

	before_each(function()
		Session =
			helper.load({ "Logic/Result.lua", "Logic/Reputation.lua", "Logic/Rank.lua", "Logic/Session.lua" }).Session
		store = { matches = {} }
	end)

	it("needs Logic/Result.lua loaded first", function()
		assert.has_error(function()
			helper.load("Logic/Session.lua")
		end)
	end)

	it("needs Logic/Reputation.lua loaded first", function()
		assert.has_error(function()
			helper.load({ "Logic/Result.lua", "Logic/Rank.lua", "Logic/Session.lua" })
		end)
	end)

	it("needs Logic/Rank.lua loaded first", function()
		assert.has_error(function()
			helper.load({ "Logic/Result.lua", "Logic/Reputation.lua", "Logic/Session.lua" })
		end)
	end)

	describe("OnEnterBattleground", function()
		it("opens a match when none is open", function()
			local action, match = Session.OnEnterBattleground(store, enter())
			assert.are.equal("opened", action)
			assert.are.equal(match, store.open)
			assert.are.same({
				map = "Warsong Gulch",
				instanceId = 7,
				faction = "Horde",
				startedAt = 1000,
				honorBefore = 500,
			}, store.open)
			assert.are.same({}, store.matches)
		end)

		it("leaves unknown fields nil, never 0", function()
			Session.OnEnterBattleground(store, enter({ honor = "x", faction = 3 }))
			assert.is_nil(store.open.honorBefore)
			assert.is_nil(store.open.faction)
			assert.is_nil(store.open.endedAt)
			assert.is_nil(store.open.duration)
			assert.is_nil(store.open.result)
		end)

		it("continues the open match after a /reload in the same battleground", function()
			Session.OnEnterBattleground(store, enter())
			store = reload(store)
			local action, match = Session.OnEnterBattleground(store, enter({ now = 1300, honor = 650 }))
			assert.are.equal("continued", action)
			assert.are.equal(store.open, match)
			assert.are.equal(1000, match.startedAt)
			assert.are.equal(500, match.honorBefore)
			assert.are.same({}, store.matches)
		end)

		it("continues without a time and fills in a faction unknown so far", function()
			Session.OnEnterBattleground(store, enter({ faction = NONE }))
			local action = Session.OnEnterBattleground(store, enter({ now = NONE, faction = "Horde" }))
			assert.are.equal("continued", action)
			assert.are.equal("Horde", store.open.faction)
		end)

		it("does not change a known faction on continue", function()
			Session.OnEnterBattleground(store, enter())
			Session.OnEnterBattleground(store, enter({ faction = "Alliance" }))
			assert.are.equal("Horde", store.open.faction)
		end)

		it("closes a different battleground as left and opens the new one", function()
			Session.OnEnterBattleground(store, enter())
			local action, match, previous =
				Session.OnEnterBattleground(store, enter({ map = "Arathi Basin", instanceId = 3, now = 1600 }))
			assert.are.equal("opened", action)
			assert.are.equal(store.open, match)
			assert.are.equal("Arathi Basin", match.map)
			assert.are.equal(1600, match.startedAt)
			assert.are.equal(1, #store.matches)
			assert.are.equal(previous, store.matches[1])
			assert.are.equal("left", previous.result)
			assert.are.equal(1600, previous.endedAt)
			assert.are.equal(600, previous.duration)
			assert.is_nil(previous.winnerRaw)
			assert.is_nil(previous.honorAfter)
		end)

		it("treats another instance of the same map as a different battleground", function()
			Session.OnEnterBattleground(store, enter())
			local action = Session.OnEnterBattleground(store, enter({ instanceId = 8, now = 2000 }))
			assert.are.equal("opened", action)
			assert.are.equal(8, store.open.instanceId)
			assert.are.equal("left", store.matches[1].result)
		end)

		it("matches on the map alone when neither side has an instance ID", function()
			store.open = { map = "Warsong Gulch", startedAt = 900, faction = "Horde" }
			local action = Session.OnEnterBattleground(store, enter({ instanceId = NONE }))
			assert.are.equal("continued", action)
			assert.are.equal(900, store.open.startedAt)
		end)

		it("ignores a snapshot without a map", function()
			Session.OnEnterBattleground(store, enter())
			local before = helper.copy(store)
			for _, map in ipairs({ false, "", 5 }) do
				assert.is_nil(Session.OnEnterBattleground(store, enter({ map = map })))
			end
			assert.is_nil(Session.OnEnterBattleground(store, { instanceId = 7, now = 1 }))
			assert.are.same(before, store)
		end)

		it("opens a match without an instance ID", function()
			local action, match = Session.OnEnterBattleground(store, enter({ instanceId = NONE }))
			assert.are.equal("opened", action)
			assert.are.equal(match, store.open)
			assert.are.equal("Warsong Gulch", match.map)
			assert.is_nil(match.instanceId)
			assert.are.equal(1000, match.startedAt)
		end)

		it("continues when either side lacks the instance ID", function()
			Session.OnEnterBattleground(store, enter())
			assert.are.equal("continued", Session.OnEnterBattleground(store, enter({ instanceId = NONE })))
			assert.are.equal(7, store.open.instanceId)

			store = { matches = {} }
			Session.OnEnterBattleground(store, enter({ instanceId = NONE }))
			assert.are.equal("continued", Session.OnEnterBattleground(store, enter({ now = 1100 })))
			assert.are.equal(7, store.open.instanceId)
			assert.are.equal(1000, store.open.startedAt)
			assert.are.same({}, store.matches)
		end)

		it("closes a different map as left even without instance IDs", function()
			Session.OnEnterBattleground(store, enter({ instanceId = NONE }))
			local action, _, previous =
				Session.OnEnterBattleground(store, enter({ map = "Arathi Basin", instanceId = NONE, now = 1500 }))
			assert.are.equal("opened", action)
			assert.are.equal("left", previous.result)
			assert.are.equal("Arathi Basin", store.open.map)
			assert.is_nil(store.open.instanceId)
		end)

		it("reads an instance ID that is not a number as missing", function()
			for _, bad in ipairs({ false, "7", {} }) do
				store = { matches = {} }
				Session.OnEnterBattleground(store, enter({ instanceId = bad }))
				assert.is_nil(store.open.instanceId)
			end
			-- false must not make two enters with a bad instance ID look like a stored key.
			store = { matches = {} }
			Session.OnEnterBattleground(store, enter())
			assert.are.equal("continued", Session.OnEnterBattleground(store, enter({ instanceId = false })))
			assert.are.equal(7, store.open.instanceId)
		end)

		describe("after the end of a match", function()
			before_each(function()
				Session.OnEnterBattleground(store, enter())
				Session.OnMatchEnd(store, { winnerRaw = 0, now = 2000 })
			end)

			it("does not reopen a battleground that already ended", function()
				local before = helper.copy(store)
				assert.is_nil(Session.OnEnterBattleground(store, enter({ now = 2030, ended = true })))
				assert.is_nil(
					Session.OnEnterBattleground(store, enter({ instanceId = NONE, now = 2030, ended = true }))
				)
				-- However long after the end: the game's winner decides, not the clock.
				assert.is_nil(Session.OnEnterBattleground(store, enter({ now = 9000, ended = true })))
				assert.are.same(before, store)
				-- And the queue slot going away afterwards records nothing more.
				assert.is_nil(Session.OnQueueSlotGone(store, { now = 2100 }))
				assert.are.equal(1, #store.matches)
			end)

			it("opens a new match on the same map right after the end (issue #43)", function()
				local action, match =
					Session.OnEnterBattleground(store, enter({ instanceId = NONE, now = 2030, honor = 700 }))
				assert.are.equal("opened", action)
				assert.are.equal(match, store.open)
				assert.are.equal(2030, match.startedAt)
				assert.are.equal(700, match.honorBefore)
				-- The finished match is untouched.
				assert.are.equal(1, #store.matches)
				assert.are.equal(2000, store.matches[1].endedAt)
				assert.are.equal("win", store.matches[1].result)
			end)

			it("opens a new match on the same map at the very second of the end", function()
				assert.are.equal("opened", Session.OnEnterBattleground(store, enter({ now = 2000 })))
			end)

			it("reads an ended flag that is not true as a battleground in play", function()
				for _, flag in ipairs({ false, "yes", 1, {} }) do
					local s = helper.copy(store)
					assert.are.equal("opened", Session.OnEnterBattleground(s, enter({ now = 2030, ended = flag })))
				end
			end)

			it("records back-to-back matches on the same map as separate entries", function()
				Session.OnEnterBattleground(store, enter({ instanceId = NONE, now = 2030 }))
				Session.OnMatchEnd(store, { winnerRaw = 1, now = 3000 })
				Session.OnEnterBattleground(store, enter({ instanceId = NONE, now = 3020 }))
				Session.OnMatchEnd(store, { winnerRaw = 0, now = 4000 })
				assert.are.equal(3, #store.matches)
				assert.are.same({ 1000, 2030, 3020 }, {
					store.matches[1].startedAt,
					store.matches[2].startedAt,
					store.matches[3].startedAt,
				})
				assert.are.same({ "win", "loss", "win" }, {
					store.matches[1].result,
					store.matches[2].result,
					store.matches[3].result,
				})
				assert.is_nil(store.open)
			end)

			it("opens a different battleground at once", function()
				assert.are.equal("opened", Session.OnEnterBattleground(store, enter({ instanceId = 8, now = 2010 })))
				store.open = nil
				assert.are.equal(
					"opened",
					Session.OnEnterBattleground(store, enter({ map = "Arathi Basin", now = 2010 }))
				)
			end)

			it("still continues an open match on a rejoin", function()
				Session.OnEnterBattleground(store, enter({ now = 2030 }))
				local open = store.open
				local action, match = Session.OnEnterBattleground(store, enter({ now = 2200 }))
				assert.are.equal("continued", action)
				assert.are.equal(open, match)
				assert.are.equal(2030, store.open.startedAt)
				-- A winner already set for the open match continues it too (the faction fill).
				assert.are.equal("continued", Session.OnEnterBattleground(store, enter({ now = 2300, ended = true })))
				assert.are.equal(1, #store.matches)
			end)

			it("opens again after a match closed as left", function()
				store = { matches = {} }
				Session.OnEnterBattleground(store, enter())
				Session.OnQueueSlotGone(store, { now = 1200 })
				assert.are.equal("opened", Session.OnEnterBattleground(store, enter({ now = 1210 })))
			end)
		end)

		it("does not open without a time", function()
			assert.is_nil(Session.OnEnterBattleground(store, enter({ now = "soon" })))
			assert.is_nil(store.open)
		end)

		it("rejects a bad store or snapshot", function()
			assert.is_nil(Session.OnEnterBattleground(nil, enter()))
			assert.is_nil(Session.OnEnterBattleground({}, enter()))
			assert.is_nil(Session.OnEnterBattleground(store, nil))
			assert.is_nil(store.open)
		end)
	end)

	describe("re-entering the world outside a battleground", function()
		it("keeps the open match: only the session functions close it", function()
			Session.OnEnterBattleground(store, enter())
			-- A disconnect or /reload outside the instance: the tracker has no map to pass.
			store = reload(store)
			assert.is_nil(Session.OnEnterBattleground(store, { now = 1200 }))
			assert.is_not_nil(store.open)
			assert.are.same({}, store.matches)
		end)
	end)

	describe("OnMatchEnd", function()
		local score = { killingBlows = 4, honorableKills = 21, deaths = 3 }

		it("closes the open match with the game's run time", function()
			Session.OnEnterBattleground(store, enter())
			local action, match = Session.OnMatchEnd(store, {
				winnerRaw = 0,
				now = 2000,
				runTime = 950,
				honor = 700,
				score = score,
			})
			assert.are.equal("closed", action)
			assert.is_nil(store.open)
			assert.are.equal(1, #store.matches)
			assert.are.equal(match, store.matches[1])
			assert.are.same({
				map = "Warsong Gulch",
				instanceId = 7,
				faction = "Horde",
				startedAt = 1000,
				endedAt = 2000,
				duration = 950,
				winnerRaw = 0,
				result = "win",
				honorBefore = 500,
				honorAfter = 700,
				score = { killingBlows = 4, honorableKills = 21, deaths = 3 },
			}, match)
		end)

		it("uses now - startedAt without a run time", function()
			Session.OnEnterBattleground(store, enter())
			Session.OnMatchEnd(store, { winnerRaw = 1, now = 1800 })
			local match = store.matches[1]
			assert.are.equal(800, match.duration)
			assert.are.equal("loss", match.result)
			assert.is_nil(match.honorAfter)
			assert.is_nil(match.score)
		end)

		it("ignores a negative or non-numeric run time", function()
			Session.OnEnterBattleground(store, enter())
			Session.OnMatchEnd(store, { winnerRaw = 2, now = 1500, runTime = -1 })
			assert.are.equal(500, store.matches[1].duration)
			assert.are.equal("draw", store.matches[1].result)

			Session.OnEnterBattleground(store, enter({ instanceId = 9, now = 3000 }))
			Session.OnMatchEnd(store, { winnerRaw = 0, now = 3100, runTime = "90" })
			assert.are.equal(100, store.matches[2].duration)
		end)

		it("closes a match continued after a /reload with its original start", function()
			Session.OnEnterBattleground(store, enter())
			store = reload(store)
			Session.OnEnterBattleground(store, enter({ now = 1400, honor = 600 }))
			Session.OnMatchEnd(store, { winnerRaw = 0, now = 2000, honor = 800 })
			assert.are.equal(1, #store.matches)
			assert.are.equal(1000, store.matches[1].duration)
			assert.are.equal(500, store.matches[1].honorBefore)
		end)

		it("stores the scoreboard honor with the score line", function()
			Session.OnEnterBattleground(store, enter())
			local raw = { killingBlows = 11, honorableKills = 38, deaths = 5, honorGained = 400 }
			Session.OnMatchEnd(store, { winnerRaw = 0, now = 2000, score = raw })
			assert.are.same(raw, store.matches[1].score)
			assert.are_not.equal(raw, store.matches[1].score)
		end)

		it("stores no scoreboard honor that is not a number", function()
			Session.OnEnterBattleground(store, enter())
			local raw = { killingBlows = 1, honorableKills = 2, deaths = 3, honorGained = "400" }
			Session.OnMatchEnd(store, { winnerRaw = 0, now = 2000, score = raw })
			assert.is_nil(store.matches[1].score.honorGained)
		end)

		it("copies only the numeric score fields", function()
			Session.OnEnterBattleground(store, enter())
			local raw = { killingBlows = 2, honorableKills = "x", extra = 1 }
			Session.OnMatchEnd(store, { winnerRaw = 0, now = 2000, score = raw })
			assert.are.same({ killingBlows = 2 }, store.matches[1].score)
			assert.are_not.equal(raw, store.matches[1].score)
		end)

		it("changes nothing with no open match", function()
			local before = helper.copy(store)
			assert.is_nil(Session.OnMatchEnd(store, { winnerRaw = 0, now = 2000 }))
			assert.are.same(before, store)
		end)

		it("changes nothing when the result cannot be classified", function()
			Session.OnEnterBattleground(store, enter())
			local before = helper.copy(store)
			assert.is_nil(Session.OnMatchEnd(store, { winnerRaw = nil, now = 2000 }))
			assert.are.same(before, store)

			store.open.faction = nil
			before = helper.copy(store)
			assert.is_nil(Session.OnMatchEnd(store, { winnerRaw = 0, now = 2000 }))
			assert.are.same(before, store)
		end)

		it("reads a winner that is not a number as no winner", function()
			Session.OnEnterBattleground(store, enter())
			local before = helper.copy(store)
			for _, bad in ipairs({ "0", false, {} }) do
				assert.is_nil(Session.OnMatchEnd(store, { winnerRaw = bad, now = 2000 }))
			end
			assert.are.same(before, store)
		end)

		it("changes nothing without a time or a snapshot", function()
			Session.OnEnterBattleground(store, enter())
			local before = helper.copy(store)
			assert.is_nil(Session.OnMatchEnd(store, { winnerRaw = 0 }))
			assert.is_nil(Session.OnMatchEnd(store, nil))
			assert.are.same(before, store)
		end)
	end)

	describe("OnQueueSlotGone", function()
		it("closes the open match as left before the end", function()
			Session.OnEnterBattleground(store, enter({ honor = NONE }))
			local action, match = Session.OnQueueSlotGone(store, { now = 1300 })
			assert.are.equal("closed", action)
			assert.is_nil(store.open)
			assert.are.same({
				map = "Warsong Gulch",
				instanceId = 7,
				faction = "Horde",
				startedAt = 1000,
				endedAt = 1300,
				duration = 300,
				result = "left",
			}, match)
			assert.are.equal(match, store.matches[1])
		end)

		it("closes as left even when the faction is unknown", function()
			Session.OnEnterBattleground(store, enter({ faction = NONE }))
			Session.OnQueueSlotGone(store, { now = 1300 })
			assert.are.equal("left", store.matches[1].result)
		end)

		it("does not close a match twice after its end", function()
			Session.OnEnterBattleground(store, enter())
			Session.OnMatchEnd(store, { winnerRaw = 0, now = 2000 })
			local before = helper.copy(store)
			assert.is_nil(Session.OnQueueSlotGone(store, { now = 2010 }))
			assert.are.same(before, store)
			assert.are.equal("win", store.matches[1].result)
		end)

		it("changes nothing without a time", function()
			Session.OnEnterBattleground(store, enter())
			local before = helper.copy(store)
			assert.is_nil(Session.OnQueueSlotGone(store, {}))
			assert.is_nil(Session.OnQueueSlotGone(store, nil))
			assert.are.same(before, store)
		end)
	end)

	describe("UpdateLastHonor", function()
		before_each(function()
			Session.OnEnterBattleground(store, enter())
			Session.OnMatchEnd(store, { winnerRaw = 0, now = 2000, honor = 600 })
		end)

		it("updates the last match within the window", function()
			local action, match = Session.UpdateLastHonor(store, 750, 2005, 10)
			assert.are.equal("updated", action)
			assert.are.equal(store.matches[1], match)
			assert.are.equal(750, match.honorAfter)
		end)

		it("accepts the edge of the window", function()
			assert.are.equal("updated", Session.UpdateLastHonor(store, 760, 2010, 10))
			assert.are.equal(760, store.matches[1].honorAfter)
		end)

		it("ignores an update outside the window", function()
			assert.is_nil(Session.UpdateLastHonor(store, 750, 2011, 10))
			assert.is_nil(Session.UpdateLastHonor(store, 750, 1999, 10))
			assert.are.equal(600, store.matches[1].honorAfter)
		end)

		it("only touches the last match", function()
			Session.OnEnterBattleground(store, enter({ instanceId = 8, now = 2001 }))
			Session.OnMatchEnd(store, { winnerRaw = 1, now = 2002, honor = 610 })
			Session.UpdateLastHonor(store, 900, 2003, 10)
			assert.are.equal(600, store.matches[1].honorAfter)
			assert.are.equal(900, store.matches[2].honorAfter)
		end)

		it("ignores non-numeric values and an empty history", function()
			assert.is_nil(Session.UpdateLastHonor(store, nil, 2005, 10))
			assert.is_nil(Session.UpdateLastHonor(store, 750, nil, 10))
			assert.is_nil(Session.UpdateLastHonor(store, 750, 2005, nil))
			assert.is_nil(Session.UpdateLastHonor({ matches = {} }, 750, 2005, 10))
			assert.is_nil(Session.UpdateLastHonor(nil, 750, 2005, 10))
			assert.are.equal(600, store.matches[1].honorAfter)
		end)
	end)

	describe("reputation", function()
		local function finish(overrides)
			local snap = { winnerRaw = 0, now = 2000, honor = 600 }
			for k, v in pairs(overrides or {}) do
				snap[k] = v
			end
			return snap
		end

		it("stores the reading on entering as reputationBefore of a new match", function()
			Session.OnEnterBattleground(store, enter({ reputation = { [889] = 4200 } }))
			assert.are.same({ [889] = 4200 }, store.open.reputationBefore)
			assert.is_nil(store.open.reputation)
		end)

		it("keeps the first reading when the match is continued", function()
			Session.OnEnterBattleground(store, enter({ reputation = { [889] = 4200 } }))
			Session.OnEnterBattleground(store, enter({ now = 1500, reputation = { [889] = 4300 } }))
			assert.are.same({ [889] = 4200 }, store.open.reputationBefore)
		end)

		it("stores no reputationBefore, never 0, without a usable reading", function()
			for _, readings in ipairs({ NONE, {}, { [889] = "4200" }, { [889] = 0 / 0 }, { x = 5 }, { [-1] = 5 } }) do
				store = { matches = {} }
				Session.OnEnterBattleground(store, enter({ reputation = readings }))
				assert.is_nil(store.open.reputationBefore)
			end
		end)

		it("records the gain at the end", function()
			Session.OnEnterBattleground(store, enter({ reputation = { [889] = 4200 } }))
			local _, match = Session.OnMatchEnd(store, finish({ reputation = { [889] = 4335 } }))
			assert.are.same({ [889] = 135 }, match.reputation)
			assert.are.same({ [889] = 4200 }, match.reputationBefore)
		end)

		it("records no gain when either reading is missing", function()
			Session.OnEnterBattleground(store, enter({ reputation = { [889] = 4200 } }))
			local _, match = Session.OnMatchEnd(store, finish())
			assert.is_nil(match.reputation)

			store = { matches = {} }
			Session.OnEnterBattleground(store, enter())
			_, match = Session.OnMatchEnd(store, finish({ reputation = { [889] = 4335 } }))
			assert.is_nil(match.reputation)
			assert.is_nil(match.reputationBefore)
		end)

		it("ignores a reading of another faction at the end", function()
			Session.OnEnterBattleground(store, enter({ reputation = { [889] = 4200 } }))
			local _, match = Session.OnMatchEnd(store, finish({ reputation = { [730] = 9000 } }))
			assert.is_nil(match.reputation)
		end)

		describe("UpdateLastReputation", function()
			before_each(function()
				Session.OnEnterBattleground(store, enter({ reputation = { [889] = 4200 } }))
				Session.OnMatchEnd(store, finish({ reputation = { [889] = 4300 } }))
			end)

			it("replaces the gain within the window after the end", function()
				local action, match = Session.UpdateLastReputation(store, { [889] = 4335 }, 2030, 60)
				assert.are.equal("updated", action)
				assert.are.same({ [889] = 135 }, match.reputation)
			end)

			it("changes nothing after the window, before the end or with the same gain", function()
				assert.is_nil(Session.UpdateLastReputation(store, { [889] = 4335 }, 2061, 60))
				assert.is_nil(Session.UpdateLastReputation(store, { [889] = 4335 }, 1999, 60))
				assert.is_nil(Session.UpdateLastReputation(store, { [889] = 4300 }, 2030, 60))
				assert.are.same({ [889] = 100 }, store.matches[1].reputation)
			end)

			it("changes nothing without a usable reading or store", function()
				assert.is_nil(Session.UpdateLastReputation(store, nil, 2030, 60))
				assert.is_nil(Session.UpdateLastReputation(store, { [889] = "x" }, 2030, 60))
				assert.is_nil(Session.UpdateLastReputation(store, { [889] = 4335 }, nil, 60))
				assert.is_nil(Session.UpdateLastReputation(nil, { [889] = 4335 }, 2030, 60))
				assert.are.same({ [889] = 100 }, store.matches[1].reputation)
			end)

			it("fills the gain of a match left early", function()
				Session.OnEnterBattleground(store, enter({ now = 3000, reputation = { [889] = 4400 } }))
				Session.OnQueueSlotGone(store, { now = 3100 })
				local action, match = Session.UpdateLastReputation(store, { [889] = 4410 }, 3110, 60)
				assert.are.equal("updated", action)
				assert.are.equal("left", match.result)
				assert.are.same({ [889] = 10 }, match.reputation)
			end)
		end)
	end)

	describe("rank", function()
		local function reading(earned, total)
			return {
				level = 6,
				earned = earned,
				threshold = 1650,
				total = total,
				weekMaxLevel = 11,
				maxLevel = 14,
				weekCapTotal = 16600,
			}
		end

		it("stores the rank on entering a new match and keeps it on a rejoin", function()
			local _, match = Session.OnEnterBattleground(store, enter({ rank = reading(1410, 8160) }))
			assert.are.same({ level = 6, earned = 1410, total = 8160 }, match.rankBefore)
			Session.OnEnterBattleground(store, enter({ now = 1100, rank = reading(1500, 8250) }))
			assert.are.same({ level = 6, earned = 1410, total = 8160 }, store.open.rankBefore)
		end)

		it("stores no rank, never zeros, when the game reported none", function()
			local _, match = Session.OnEnterBattleground(store, enter({ rank = { level = "6" } }))
			assert.is_nil(match.rankBefore)
			Session.OnMatchEnd(store, { winnerRaw = 0, now = 2000 })
			assert.is_nil(store.matches[1].rankAfter)
		end)

		it("stores the rank after the end", function()
			Session.OnEnterBattleground(store, enter({ rank = reading(1410, 8160) }))
			Session.OnMatchEnd(store, { winnerRaw = 0, now = 2000, rank = reading(1600, 8350) })
			assert.are.same(
				{ level = 6, earned = 1600, total = 8350, weekMaxLevel = 11, weekCapTotal = 16600 },
				store.matches[1].rankAfter
			)
		end)

		describe("UpdateLastRank", function()
			before_each(function()
				Session.OnEnterBattleground(store, enter({ rank = reading(1410, 8160) }))
				Session.OnMatchEnd(store, { winnerRaw = 0, now = 2000, rank = reading(1500, 8250) })
			end)

			it("replaces the rank after the end within the window", function()
				local action, match = Session.UpdateLastRank(store, reading(1600, 8350), 2010, 60)
				assert.are.equal("updated", action)
				assert.are.equal(store.matches[1], match)
				assert.are.equal(8350, match.rankAfter.total)
			end)

			it("changes nothing for the same reading, outside the window or without a reading", function()
				assert.is_nil(Session.UpdateLastRank(store, reading(1500, 8250), 2010, 60))
				assert.is_nil(Session.UpdateLastRank(store, reading(1600, 8350), 2061, 60))
				assert.is_nil(Session.UpdateLastRank(store, reading(1600, 8350), 1999, 60))
				assert.is_nil(Session.UpdateLastRank(store, nil, 2010, 60))
				assert.is_nil(Session.UpdateLastRank(store, reading(1600, 8350), nil, 60))
				assert.is_nil(Session.UpdateLastRank({}, reading(1600, 8350), 2010, 60))
				assert.are.equal(8250, store.matches[1].rankAfter.total)
			end)

			it("gives a match left early its rank after the end", function()
				Session.OnEnterBattleground(store, enter({ now = 3000, rank = reading(1500, 8250) }))
				Session.OnQueueSlotGone(store, { now = 3100 })
				assert.is_nil(store.matches[2].rankAfter)
				assert.are.equal("updated", Session.UpdateLastRank(store, reading(1520, 8270), 3105, 60))
				assert.are.equal(8270, store.matches[2].rankAfter.total)
			end)

			it("survives a /reload", function()
				store = reload(store)
				assert.are.equal("updated", Session.UpdateLastRank(store, reading(1600, 8350), 2010, 60))
			end)
		end)
	end)
end)
