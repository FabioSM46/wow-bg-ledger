-- Logic/Result.lua — the result of a match and the marks it is worth.
--
-- Pure layer: no WoW API, no frame, no global. The game integration reads the raw
-- winner and the player's faction and hands them here as plain values.
--
-- A match ends with one of four results (D4): "win", "loss", "draw", "left". Marks are
-- derived from the result and configurable (D3); they are never stored in a match
-- record, so changing a rule here needs no migration.
local _, ns = ...

local Result = {}
ns.Result = Result

-- The D3 defaults. Logic/Schema.lua builds the settings.marks defaults from this table,
-- so the values are written in one place only. Readers must not modify it.
Result.DEFAULT_MARKS = { win = 3, draw = 1, loss = 1, left = 0 }

-- The raw winner reported by the game for each faction. Any other non-nil value is a
-- draw: provisional until the draw value is verified in game (issue #3). The raw value
-- is stored in the match, so a different draw value changes only this rule.
local WINNER_FACTION = { [0] = "Horde", [1] = "Alliance" }

-- Classifies a match. Returns "win", "loss", "draw" or "left", or nil when the match
-- cannot be classified (no winner, no early leave and no end, or an unknown faction): the
-- caller must not record it.
-- ended == true says the match ended (the instance is closing) although the game reported
-- no winner: that is a draw, whatever the faction (issue #103). A reported winner always
-- takes precedence over it, and an early leave over both.
function Result.Classify(winnerRaw, playerFaction, leftEarly, ended)
	if leftEarly == true then
		return "left"
	end
	if winnerRaw == nil then
		if ended == true then
			return "draw"
		end
		return nil
	end
	if playerFaction ~= "Horde" and playerFaction ~= "Alliance" then
		return nil
	end
	local winner = WINNER_FACTION[winnerRaw]
	if winner == nil then
		return "draw"
	end
	if winner == playerFaction then
		return "win"
	end
	return "loss"
end

-- The marks a result is worth under marksSettings (settings.marks). A missing or
-- non-numeric entry, or a missing settings table, falls back to the D3 default.
-- Returns nil for a value that is not one of the four results.
function Result.Marks(result, marksSettings)
	local default = Result.DEFAULT_MARKS[result]
	if default == nil then
		return nil
	end
	if type(marksSettings) == "table" then
		local value = marksSettings[result]
		-- value == value rejects NaN, a number no count can use.
		if type(value) == "number" and value == value then
			return value
		end
	end
	return default
end
