local helper = require("spec.helper")

-- Core.lua, Logic/Result.lua, Logic/Schema.lua and Game/Slash.lua against stubbed game globals, in the
-- order BGLedger.toc loads them.
describe("Core and Slash", function()
	local game, ns

	before_each(function()
		game = helper.stubGame()
		ns = helper.load({ "Core.lua", "Logic/Result.lua", "Logic/Schema.lua", "Game/Slash.lua" })
	end)

	after_each(function()
		game.restore()
	end)

	describe("ns.On", function()
		it("runs every handler of an event in order with its arguments", function()
			local calls = {}
			ns.On("PLAYER_LOGIN", function(event, a, b)
				calls[#calls + 1] = { "first", event, a, b }
			end)
			ns.On("PLAYER_LOGIN", function(event)
				calls[#calls + 1] = { "second", event }
			end)
			game.fire("PLAYER_LOGIN", 1, 2)
			assert.are.same({ { "first", "PLAYER_LOGIN", 1, 2 }, { "second", "PLAYER_LOGIN" } }, calls)
		end)

		it("skips an event the client refuses to register and keeps the others", function()
			local frame = game.frames[1]
			local register = frame.RegisterEvent
			function frame:RegisterEvent(event)
				if event == "NOT_AN_EVENT" then
					error("Attempt to register unknown event")
				end
				register(self, event)
			end
			local ran = false
			assert.is_false(ns.On("NOT_AN_EVENT", function() end))
			assert.is_false(ns.On("NOT_AN_EVENT", function() end))
			assert.is_true(ns.On("PLAYER_LOGIN", function()
				ran = true
			end))
			assert.are.same({ "NOT_AN_EVENT" }, ns.skippedEvents)
			game.fire("PLAYER_LOGIN")
			assert.is_true(ran)
		end)

		it("ignores events with no handler", function()
			assert.has_no.errors(function()
				game.frames[1].scripts.OnEvent(game.frames[1], "UNKNOWN_EVENT")
			end)
		end)
	end)

	describe("ADDON_LOADED", function()
		it("creates a store at the current schema version on first install", function()
			game.fire("ADDON_LOADED", "BGLedger")
			assert.are.equal(ns.Schema.VERSION, game.global("BGLedgerDB").schemaVersion)
			assert.are.equal(2, ns.Schema.VERSION)
			assert.are.equal(game.global("BGLedgerDB"), ns.db)
		end)

		it("ignores another addon", function()
			game.fire("ADDON_LOADED", "SomeOtherAddon")
			assert.is_nil(game.global("BGLedgerDB"))
			assert.is_nil(ns.db)
		end)

		it("keeps a newer store untouched, reports it once and leaves ns.db unset", function()
			local saved = { schemaVersion = 99, chars = {} }
			game.setGlobal("BGLedgerDB", saved)
			game.fire("ADDON_LOADED", "BGLedger")
			game.fire("ADDON_LOADED", "BGLedger")
			assert.are.equal(saved, game.global("BGLedgerDB"))
			assert.are.same({ schemaVersion = 99, chars = {} }, game.global("BGLedgerDB"))
			assert.is_nil(ns.db)
			assert.is_string(ns.dbError)
			assert.are.equal(1, #game.chat)
		end)
	end)

	describe("/bgl", function()
		it("registers the slash command", function()
			assert.are.equal("/bgl", game.global("SLASH_BGLEDGER1"))
			assert.are.equal(ns.Slash.Dispatch, game.global("SlashCmdList").BGLEDGER)
		end)

		it("says nothing is recorded yet when no default handler exists", function()
			game.global("SlashCmdList").BGLEDGER("")
			assert.are.equal(1, #game.chat)
			assert.truthy(game.chat[1]:find("nothing recorded yet", 1, true))
		end)

		it("routes the first word, case-insensitively, with the trimmed rest", function()
			local got
			ns.Slash.Register("debug", function(args)
				got = args
			end)
			game.global("SlashCmdList").BGLEDGER("  DEBUG   dump now  ")
			assert.are.equal("dump now", got)
		end)

		it("routes an empty message to the default handler", function()
			local called = false
			ns.Slash.Register("", function()
				called = true
			end)
			game.global("SlashCmdList").BGLEDGER("   ")
			assert.is_true(called)
			assert.are.equal(0, #game.chat)
		end)

		it("reports unusable saved data before running any handler", function()
			game.setGlobal("BGLedgerDB", { schemaVersion = 99 })
			game.fire("ADDON_LOADED", "BGLedger")
			local called = false
			ns.Slash.Register("", function()
				called = true
			end)
			game.global("SlashCmdList").BGLEDGER("")
			assert.is_false(called)
			assert.are.equal(2, #game.chat)
			assert.truthy(game.chat[2]:find("cannot use the saved data", 1, true))
		end)

		it("names the known commands for an unknown one", function()
			ns.Slash.Register("debug", function() end)
			game.global("SlashCmdList").BGLEDGER("nope")
			assert.are.equal(1, #game.chat)
			assert.truthy(game.chat[1]:find("debug", 1, true))
		end)
	end)
end)
