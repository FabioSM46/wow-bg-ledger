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
--   game.errors      every error passed to the handler geterrorhandler() returns
--
-- Frames are minimal widgets for the views: they keep their global name (frame.name),
-- their points, shown state, text,
-- scripts, size and texture colour, and every other method (SetFrameStrata, EnableMouse,
-- SetFont...) is a no-op (Create* methods excepted). Frames are shown when created, as in the game; IsVisible also
-- needs every parent shown. CreateTexture and CreateFontString return the same kind of
-- object, listed in frame.regions and not in game.frames. UIParent is such a frame.
local STUBBED = {
	"CreateFrame",
	"DEFAULT_CHAT_FRAME",
	"SlashCmdList",
	"SLASH_BGLEDGER1",
	"BGLedgerDB",
	"UIParent",
	"geterrorhandler",
}

local function noop() end

-- Unknown methods (a capitalised key) are no-ops; unknown fields stay nil. Create* methods
-- other than CreateTexture and CreateFontString stay missing, so a spec can tell a client
-- without CreateLine from one with it.
local WIDGET = {
	__index = function(_, key)
		if type(key) == "string" and string.find(key, "^%u") and not string.find(key, "^Create") then
			return noop
		end
		return nil
	end,
}

local function newWidget(kind, parent)
	local widget = setmetatable({
		kind = kind,
		parent = parent,
		events = {},
		scripts = {},
		points = {},
		regions = {},
		children = {},
		shown = true,
	}, WIDGET)
	if parent ~= nil and parent.children ~= nil then
		parent.children[#parent.children + 1] = widget
	end
	function widget:RegisterEvent(event)
		self.events[event] = true
	end
	function widget:UnregisterEvent(event)
		self.events[event] = nil
	end
	function widget:SetScript(name, fn)
		self.scripts[name] = fn
	end
	function widget:GetScript(name)
		return self.scripts[name]
	end
	function widget:Show()
		self.shown = true
	end
	function widget:Hide()
		self.shown = false
	end
	function widget:IsShown()
		return self.shown
	end
	function widget:IsVisible()
		local current = self
		while current ~= nil do
			if not current.shown then
				return false
			end
			current = current.parent
		end
		return true
	end
	function widget:GetParent()
		return self.parent
	end
	function widget:SetPoint(point, relativeTo, relativePoint, x, y)
		self.points[#self.points + 1] = { point, relativeTo, relativePoint, x, y }
	end
	function widget:ClearAllPoints()
		self.points = {}
	end
	function widget:GetPoint(i)
		local p = self.points[i or 1]
		if p == nil then
			return nil
		end
		return p[1], p[2], p[3], p[4], p[5]
	end
	function widget:SetSize(width, height)
		self.width, self.height = width, height
	end
	function widget:SetText(text)
		self.text = text
	end
	function widget:GetText()
		return self.text
	end
	function widget:SetColorTexture(r, g, b, a)
		self.color = { r, g, b, a }
	end
	local function region(regionKind)
		return function(self)
			local child = newWidget(regionKind, self)
			self.regions[#self.regions + 1] = child
			return child
		end
	end
	widget.CreateTexture = region("Texture")
	widget.CreateFontString = region("FontString")
	return widget
end

function helper.stubGame()
	local saved = {}
	for _, name in ipairs(STUBBED) do
		saved[name] = rawget(_G, name)
	end

	local game = { frames = {}, chat = {}, errors = {} }

	rawset(_G, "CreateFrame", function(kind, name, parent, template)
		local frame = newWidget(kind or "Frame", parent)
		frame.name = name
		frame.template = template
		game.frames[#game.frames + 1] = frame
		return frame
	end)
	rawset(_G, "UIParent", newWidget("Frame", nil))
	rawset(_G, "geterrorhandler", function()
		return function(err)
			game.errors[#game.errors + 1] = err
		end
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
