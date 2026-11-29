-- Game/Slash.lua — the /bgl command and its subcommand router.
--
-- Game integration layer. Other files add subcommands with ns.Slash.Register; the
-- default command ("/bgl" alone) is registered under the empty name.
local _, ns = ...

local Slash = {}
ns.Slash = Slash

local routes = {}
local withoutDb = {}

-- Registers fn(args) for "/bgl <name> <args>". Names are case-insensitive; "" (or nil)
-- is the default command. A second registration of the same name replaces the first.
-- worksWithoutDb = true exempts the route from the unusable-saved-data check in
-- Dispatch: its handler must then cope with ns.db being nil.
function Slash.Register(name, fn, worksWithoutDb)
	name = string.lower(name or "")
	routes[name] = fn
	withoutDb[name] = worksWithoutDb == true or nil
end

local function knownCommands()
	local names = {}
	for name in pairs(routes) do
		if name ~= "" then
			names[#names + 1] = name
		end
	end
	table.sort(names)
	return names
end

-- Runs the handler for a raw "/bgl" message: the first word picks the route, the rest
-- (trimmed) is passed to the handler.
function Slash.Dispatch(message)
	local name, args = string.match(message or "", "^%s*(%S*)%s*(.-)%s*$")
	name = string.lower(name)
	-- Checked before any route: every handler can rely on ns.db, unless it registered
	-- with worksWithoutDb (diagnostics that must still run on unusable saved data).
	if ns.dbError ~= nil and not withoutDb[name] then
		ns.Print("cannot use the saved data: " .. ns.dbError .. ".")
		return
	end
	local fn = routes[name]
	if fn ~= nil then
		fn(args)
		return
	end
	if name == "" then
		ns.Print("nothing recorded yet. Play a battleground and it is recorded automatically.")
		return
	end
	local names = knownCommands()
	if #names == 0 then
		ns.Print("unknown command '" .. name .. "'. Type /bgl for the summary.")
	else
		ns.Print("unknown command '" .. name .. "'. Commands: " .. table.concat(names, ", ") .. ".")
	end
end

SLASH_BGLEDGER1 = "/bgl"
SlashCmdList.BGLEDGER = Slash.Dispatch
