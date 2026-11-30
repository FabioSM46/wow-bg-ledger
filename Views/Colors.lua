-- Views/Colors.lua — the one colour table of the views (AGENTS.md: colour signals state).
--
-- Views layer, loaded first among the views: every view reads its colours from ns.Colors
-- and no other file writes a colour literal. Values are AARRGGBB hex strings, the part
-- after |c in a chat or font-string escape; ns.ColorRGBA turns one into the 0-1 numbers
-- that textures and SetTextColor take.
--
--   win, loss, neutral   the result states: green win, red loss, draws and early leaves
--   text, muted          plain text and secondary text (labels, hints)
--   background           the window's background
--   tabActive            the background of the selected tab button
--   highlight            a hovered row or button
--   track                the empty part of a bar (the chart toolkit)
local _, ns = ...

ns.Colors = {
	win = "ff1eff00",
	loss = "ffff2020",
	neutral = "ffb0b0b0",
	text = "ffffffff",
	muted = "ff9d9d9d",
	background = "e6101010",
	tabActive = "ff3a3a3a",
	highlight = "33ffffff",
	track = "ff2a2a2a",
}

-- r, g, b, a (each 0-1) of a colour of ns.Colors, by key. An unknown key, or a value that
-- is not eight hex digits, gives opaque white: a missing colour never makes a frame fail.
function ns.ColorRGBA(key)
	local hex = ns.Colors[key]
	if type(hex) ~= "string" or not string.find(hex, "^%x%x%x%x%x%x%x%x$") then
		return 1, 1, 1, 1
	end
	local function byte(from)
		return tonumber(string.sub(hex, from, from + 1), 16) / 255
	end
	return byte(3), byte(5), byte(7), byte(1)
end
