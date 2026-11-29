-- spec/helper.lua — shared by every spec: loads addon files the way the game does.
--
-- The game runs each file listed in BGLedger.toc as a chunk called with the addon name
-- and the addon's private table. Specs do the same, with a fresh table per test.
--
--   local helper = require("spec.helper")
--   local ns = helper.load("Logic/Schema.lua")
--   local ns = helper.load({ "Logic/Schema.lua", "Logic/Result.lua" })
local helper = {}

helper.ADDON_NAME = "BGLedger"

-- Loads one path or a list of paths, in order, into ns (a fresh table when omitted).
-- Returns ns.
function helper.load(paths, ns)
	ns = ns or {}
	if type(paths) == "string" then
		paths = { paths }
	end
	for _, path in ipairs(paths) do
		local chunk = assert(loadfile(path))
		chunk(helper.ADDON_NAME, ns)
	end
	return ns
end

-- Stand-ins for the few WoW API globals the game integration files touch, for specs
-- of Core.lua and Game/*.lua. Pure modules need none of this.
--
-- helper.stubGame() installs them and returns a handle:
--   game.frames      every frame CreateFrame returned
--   game.chat        every line printed to the default chat frame
--   game.fire(event, ...)  dispatches an event to every frame registered for it
--   game.global(name)      reads a real global (busted runs specs in their own environment,
--   game.setGlobal(name, v) so a plain assignment in a spec does not reach the addon files)
--   game.restore()   puts the previous globals back (call it in after_each)
local STUBBED = { "CreateFrame", "DEFAULT_CHAT_FRAME", "SlashCmdList", "SLASH_BGLEDGER1", "BGLedgerDB" }

function helper.stubGame()
	local saved = {}
	for _, name in ipairs(STUBBED) do
		saved[name] = rawget(_G, name)
	end

	local game = { frames = {}, chat = {} }

	rawset(_G, "CreateFrame", function()
		local frame = { events = {}, scripts = {} }
		function frame:RegisterEvent(event)
			self.events[event] = true
		end
		function frame:UnregisterEvent(event)
			self.events[event] = nil
		end
		function frame:SetScript(kind, fn)
			self.scripts[kind] = fn
		end
		game.frames[#game.frames + 1] = frame
		return frame
	end)
	rawset(_G, "DEFAULT_CHAT_FRAME", {
		AddMessage = function(_, text)
			game.chat[#game.chat + 1] = text
		end,
	})
	rawset(_G, "SlashCmdList", {})
	rawset(_G, "SLASH_BGLEDGER1", nil)
	rawset(_G, "BGLedgerDB", nil)

	function game.fire(event, ...)
		for _, frame in ipairs(game.frames) do
			if frame.events[event] and frame.scripts.OnEvent then
				frame.scripts.OnEvent(frame, event, ...)
			end
		end
	end

	function game.global(name)
		return rawget(_G, name)
	end

	function game.setGlobal(name, value)
		rawset(_G, name, value)
	end

	function game.restore()
		for _, name in ipairs(STUBBED) do
			rawset(_G, name, saved[name])
		end
	end

	return game
end

-- A deep copy, to compare a table before and after a call.
function helper.copy(value)
	if type(value) ~= "table" then
		return value
	end
	local out = {}
	for k, v in pairs(value) do
		out[helper.copy(k)] = helper.copy(v)
	end
	return out
end

return helper
