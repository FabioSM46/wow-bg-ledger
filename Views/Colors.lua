-- Views/Colors.lua — the one colour table of the views (AGENTS.md: colour signals state).
--
-- Views layer, loaded first among the views: every view reads its colours from ns.Colors
-- and no other file writes a colour literal. Values are AARRGGBB hex strings, the part
-- after |c in a chat or font-string escape; ns.ColorRGBA turns one into the 0-1 numbers
-- that textures and SetTextColor take.
--
--   win, loss, neutral   the result states: green win, red loss, draws and early leaves
--   text, muted          plain text and secondary text (labels, hints)
--   accent               what is selected or titled: the active tab's underline, section
--                        titles, the current choice of a menu, a progress bar
--   background           the window's background
--   header               the title bar
--   panel                a tile or block laid on the background
--   border               the window's edge, the edge of a button or panel, a separator line
--   button               the background of a button
--   tabActive            the background of the selected choice of a button group
--   highlight            a hovered row or button
--   stripe               every other row of a long table
--   track                the empty part of a bar (the chart toolkit, a progress bar)
local _, ns = ...

ns.Colors = {
	win = "ff1eff00",
	loss = "ffff2020",
	neutral = "ffb0b0b0",
	text = "ffffffff",
	muted = "ff9d9d9d",
	accent = "ffffd100",
	background = "f0101010",
	header = "ff1d1d1d",
	panel = "ff1a1a1a",
	border = "ff454545",
	button = "ff262626",
	tabActive = "ff4a4a4a",
	highlight = "33ffffff",
	stripe = "0affffff",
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
