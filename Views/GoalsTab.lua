-- Views/GoalsTab.lua — the Goals tab of the /bgl show window: how far the honor target and
-- the reputation goal are, and when they are reached at the current pace.
--
-- Views layer: every number comes from Logic/Projection.lua (pace, remaining, estimate,
-- next standing) and the goal settings (Schema.GoalSettings, issue #80); the current honor
-- and reputation come from Game/Tracker.lua. This file picks the lines and lays them out.
-- GoalsTab.Data and the cycle helpers take plain data and are tested with busted; only
-- build and refresh at the bottom create frames and read the game.
--
--   top     two cycle buttons: the honor target (the presets of GoalsTab.HONOR_PRESETS) and
--           the reputation faction (automatic, then the battleground factions the character
--           can see). Both write through Schema.GoalSettings, so they persist like
--           /bgl goal; a right click goes back one choice
--   left    the Honor block      right   the Reputation block
--           each: the current value, the goal, a thin progress bar, what is left, the pace,
--           the estimate and the basis of the pace. Without enough data a block says so
--           instead of showing a number.
--
-- The paces follow the window's scope (this character or the whole account); the current
-- honor and reputation are always the current character's, and each block says so.
-- The paces count the scope's mark turn-ins too (ctx.turnins, issue #97); the basis line
-- names them when any were counted.
--
-- The window shell (Views/Window.lua) handles unusable saved data, no match yet and the
-- match in progress. The tab registers with ownMatches: it reads ctx.matches, not the
-- filtered ones, so the filter bar neither changes the paces nor hides the tab.
local _, ns = ...

local GoalsTab = {}
ns.GoalsTab = GoalsTab

local Projection = assert(ns.Projection, "Logic/Projection.lua must be loaded before Views/GoalsTab.lua")
local Reputation = assert(ns.Reputation, "Logic/Reputation.lua must be loaded before Views/GoalsTab.lua")
local Schema = assert(ns.Schema, "Logic/Schema.lua must be loaded before Views/GoalsTab.lua")
local Account = assert(ns.Account, "Logic/Account.lua must be loaded before Views/GoalsTab.lua")
local Window = assert(ns.Window, "Views/Window.lua must be loaded before Views/GoalsTab.lua")
local Filters = assert(ns.Filters, "Views/Filters.lua must be loaded before Views/GoalsTab.lua")

-- The honor targets the cycle button goes through, in order.
GoalsTab.HONOR_PRESETS = { 25000, 15000, 10000 }

-- The faction cycle's first choice: no faction set, Reputation.DefaultFaction picks it.
GoalsTab.AUTO = "auto"

GoalsTab.NOTE = "Filter bar: not used here"

-- Geometry (pixels). Two blocks side by side, each half the content width; the longest
-- block is about 14 lines and the bar, well inside the content height with the filter bar.
GoalsTab.LINE_HEIGHT = 14
GoalsTab.BUTTON_HEIGHT = 18
GoalsTab.HONOR_WIDTH = 150
GoalsTab.FACTION_WIDTH = 230
GoalsTab.GAP = 6
GoalsTab.BAR_HEIGHT = 6
GoalsTab.LABEL_WIDTH = 150

local SCOPE_WORDS = { character = "this character", account = "every character of the account" }

local function isNumber(value)
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

-- A standing name with a capital first letter, by standing ID: 7 -> "Revered".
local function standingName(id)
	local name = Schema.STANDINGS[id]
	if name == nil then
		return "?"
	end
	return (string.gsub(name, "^%l", string.upper))
end

local function whole(value)
	return string.format("%d", math.floor(value + 0.5))
end

local function decimal(value)
	return string.format("%.1f", value)
end

-- "2026-12-04" through dateOf(ts) = date("*t", ts), or nil when it cannot be read.
local function day(dateOf, ts)
	if type(dateOf) ~= "function" or not isNumber(ts) then
		return nil
	end
	local ok, t = pcall(dateOf, ts)
	if not ok or type(t) ~= "table" or not (isNumber(t.year) and isNumber(t.month) and isNumber(t.day)) then
		return nil
	end
	return string.format("%04d-%02d-%02d", t.year, t.month, t.day)
end

-- A fraction in [0, 1] for the progress bar, or nil when it cannot be read.
local function fraction(part, total)
	if not isNumber(part) or not isNumber(total) or total <= 0 then
		return nil
	end
	return math.max(0, math.min(1, part / total))
end

-- "Based on the last 20 matches (17 with honor)." or "Based on the last 7 days (...)",
-- with " + 3 turn-ins" before the full stop when the pace counted mark turn-ins.
local function basisLine(basis, what)
	if type(basis) ~= "table" then
		return nil
	end
	local span
	if basis.kind == "days" then
		span = string.format("the last %d days", basis.days or 0)
	else
		span = string.format("the last %d matches", basis.n or 0)
	end
	local turnins = ""
	if isNumber(basis.turnins) and basis.turnins > 0 then
		turnins = string.format(" + %d turn-in%s", basis.turnins, basis.turnins == 1 and "" or "s")
	end
	return string.format("Based on %s (%d with %s)%s.", span, basis.matches or 0, what, turnins)
end

-- The options of a pace: the last DEFAULT_LAST_N matches and the turn-ins of the scope.
local function paceOptions(input)
	return { kind = "lastN", n = Projection.DEFAULT_LAST_N, now = input.now, turnins = input.turnins }
end

local function scopeLine(scope)
	return "Pace of " .. (SCOPE_WORDS[scope] or SCOPE_WORDS.character) .. "."
end

-- The estimate rows shared by both blocks: matches left, hours left (honor only) and the
-- date, the date saying why it is missing when there is no matches-a-day rate.
local function estimateRows(rows, estimate, rate, withHours, dateOf)
	rows[#rows + 1] = { label = "Matches left", text = estimate.matches and whole(estimate.matches) or "-" }
	if withHours then
		local hours = estimate.hours and decimal(estimate.hours) or "too few timed matches"
		rows[#rows + 1] = { label = "Hours left", text = hours, color = estimate.hours and "text" or "muted" }
	end
	if isNumber(rate.perDay) then
		rows[#rows + 1] = { label = "Matches a day", text = decimal(rate.perDay) }
	end
	local date = day(dateOf, estimate.date)
	if date ~= nil then
		rows[#rows + 1] = { label = "Estimated date", text = date }
	elseif not isNumber(rate.perDay) then
		local days = type(rate.basis) == "table" and rate.basis.days or Projection.DEFAULT_DAYS
		rows[#rows + 1] = {
			label = "Estimated date",
			text = string.format("needs %d matches in %d days", Projection.MIN_MATCHES, days),
			color = "muted",
		}
	else
		-- The rate is known: the clock or the calendar could not be read.
		rows[#rows + 1] = { label = "Estimated date", text = "date unavailable", color = "muted" }
	end
end

local function notEnough(count, what)
	return string.format(
		"Not enough data for a pace: %d of %d matches with %s.",
		count or 0,
		Projection.MIN_MATCHES,
		what
	)
end

-- The Honor block. input as in GoalsTab.Data.
local function honorBlock(input, goals, rate)
	local block = { title = "Honor", rows = {}, notes = {} }
	local current, target = input.honor, goals.honorTarget
	if not isNumber(current) then
		block.message = "The game reports no honor value yet."
		block.rows[1] = { label = "Target", text = whole(target) }
		return block
	end
	local remaining = Projection.Remaining(current, target)
	block.bar = fraction(current, target)
	local rows = block.rows
	rows[#rows + 1] = { label = "Current (this character)", text = whole(current) }
	rows[#rows + 1] = { label = "Target", text = whole(target) }
	rows[#rows + 1] = { label = "Remaining", text = whole(remaining) }
	if remaining == 0 then
		block.message = "Target reached."
		return block
	end

	local pace = Projection.HonorPace(input.matches, paceOptions(input))
	local basis = type(pace.basis) == "table" and pace.basis or nil
	block.notes[#block.notes + 1] = basisLine(basis, "honor")
	block.notes[#block.notes + 1] = scopeLine(input.scope)
	if pace.perMatch == nil then
		block.message = notEnough(basis and basis.matches, "honor")
		return block
	end
	rows[#rows + 1] = { label = "Per match", text = whole(pace.perMatch) }
	rows[#rows + 1] = {
		label = "Per hour",
		text = pace.perHour and whole(pace.perHour) or "too few timed matches",
		color = pace.perHour and "text" or "muted",
	}
	if pace.perMatch <= 0 then
		block.message = "No honor gained per match: no estimate."
		return block
	end
	local estimate = Projection.Estimate(remaining, pace, rate.perDay, input.now)
	estimateRows(rows, estimate, rate, true, input.dateOf)
	return block
end

-- The Reputation block. input as in GoalsTab.Data.
local function reputationBlock(input, goals, rate)
	local id, reading = input.factionId, input.reputation
	local name
	if type(reading) == "table" and type(reading.name) == "string" and reading.name ~= "" then
		name = string.gsub(reading.name, "|", "||")
	elseif id ~= nil then
		name = "faction " .. tostring(id)
	else
		name = "no faction"
	end
	local block = { title = "Reputation: " .. name, rows = {}, notes = {} }
	if input.automatic then
		block.title = block.title .. " (automatic)"
	end
	if id == nil then
		block.message = "No battleground faction for this character."
		return block
	end
	if type(reading) ~= "table" or not isNumber(reading.value) then
		block.message = "This character cannot see this faction."
		return block
	end

	local rows = block.rows
	local goalId = Schema.StandingId(goals.standing) or #Schema.STANDINGS
	local thresholds = Projection.STANDING_THRESHOLDS
	local standing = Projection.NextStanding(reading.value, reading.min, reading.max, reading.reaction)
	local exalted = (isNumber(reading.reaction) and reading.reaction >= #thresholds)
		or (standing ~= nil and standing.exalted)
		or (standing == nil and reading.value >= thresholds[#thresholds])

	local reaction = isNumber(reading.reaction) and reading.reaction or nil
	rows[#rows + 1] = {
		label = "Standing (this character)",
		text = reaction and standingName(reaction) or (exalted and standingName(#thresholds) or "?"),
	}
	if standing ~= nil and not exalted then
		rows[#rows + 1] = {
			label = "In standing",
			text = whole(standing.current) .. " / " .. whole(standing.span),
		}
		block.bar = fraction(standing.current, standing.span)
		rows[#rows + 1] = { label = "To " .. standingName(standing.nextReaction), text = whole(standing.toNext) }
		rows[#rows + 1] = { label = "To Exalted", text = whole(standing.toExalted) }
	elseif exalted then
		block.bar = 1
	else
		block.message = "The game reports no range for this standing."
		return block
	end

	local remaining = Projection.Remaining(reading.value, thresholds[goalId])
	if goalId ~= #thresholds then
		rows[#rows + 1] = { label = "To goal (" .. standingName(goalId) .. ")", text = whole(remaining) }
	end
	if remaining == 0 then
		block.message = string.format("Goal reached: %s.", standingName(goalId))
		return block
	end

	local pace = Projection.ReputationPace(input.matches, id, paceOptions(input))
	local basis = type(pace.basis) == "table" and pace.basis or nil
	block.notes[#block.notes + 1] = basisLine(basis, "this reputation")
	block.notes[#block.notes + 1] = scopeLine(input.scope)
	if pace.perMatch == nil then
		block.message = notEnough(basis and basis.matches, "this reputation")
		return block
	end
	rows[#rows + 1] = { label = "Per match", text = decimal(pace.perMatch) }
	if pace.perMatch <= 0 then
		block.message = "No reputation gained per match: no estimate."
		return block
	end
	local estimate = Projection.Estimate(remaining, pace, rate.perDay, input.now)
	estimateRows(rows, estimate, rate, false, input.dateOf)
	return block
end

-- The faction the reputation block shows: goals.faction, or the automatic one
-- (Reputation.DefaultFaction over the current character's matches and side). Returns id,
-- automatic (true when picked automatically); id is nil when there is none.
function GoalsTab.Faction(goals, charMatches, side)
	if type(goals) == "table" and goals.faction ~= nil then
		return goals.faction, false
	end
	return Reputation.DefaultFaction(charMatches, side), true
end

-- What the tab shows. Pure. input = {
--   matches      the matches of the window's scope (ctx.matches): the paces
--   turnins      the mark turn-ins of the same scope (ctx.turnins), added to the paces
--                inside their window (Logic/Projection.lua); nil counts none
--   now          the clock;  dateOf(ts) = date("*t", ts), for the estimated date
--   goals        Schema.GoalSettings(db, maxHonor)
--   honor        the current character's honor (Tracker.ReadHonor), or nil
--   factionId    the faction of the reputation block (GoalsTab.Faction), or nil
--   automatic    true when factionId was picked automatically
--   reputation   Tracker.ReadReputation(factionId), or nil
--   scope        "character" or "account", for the basis line
-- }
-- Returns { honor = block, reputation = block }, each
--   { title, rows = { { label, text, color? } }, bar (0-1 or nil), message?, notes }
-- message is the sentence a block shows when it cannot give a number (not enough data,
-- goal reached, nothing reported); notes are the muted basis lines.
function GoalsTab.Data(input)
	input = type(input) == "table" and input or {}
	local goals = type(input.goals) == "table" and input.goals or {}
	if not isNumber(goals.honorTarget) then
		goals = { honorTarget = Schema.DEFAULT_HONOR_TARGET, standing = goals.standing, faction = goals.faction }
	end
	local rate = Projection.MatchesPerDay(input.matches, input.now, Projection.DEFAULT_DAYS)
	return {
		honor = honorBlock(input, goals, rate),
		reputation = reputationBlock(input, goals, rate),
	}
end

-- The choices of the faction cycle: GoalsTab.AUTO, then every battleground faction (both
-- sides, Reputation.MAPS order) for which visible(id) is true, the ones the character can
-- see. Pure.
function GoalsTab.FactionOptions(visible)
	local options = { GoalsTab.AUTO }
	for _, side in ipairs({ "Alliance", "Horde" }) do
		for _, map in ipairs(Reputation.MAPS) do
			local id = Reputation.FactionFor(map, side)
			if id ~= nil and type(visible) == "function" and visible(id) then
				options[#options + 1] = id
			end
		end
	end
	return options
end

-- The cycle buttons: each writes the next choice into db.settings.goals through
-- Schema.GoalSettings, so it persists like /bgl goal and is repaired (and the honor target
-- capped to maxHonor) the same way. step < 0 goes back one choice. A current value outside
-- the choices goes to the first one. Each returns the new value, or nil when db is not a
-- table. CycleFaction takes the choices of GoalsTab.FactionOptions and returns GoalsTab.AUTO
-- for the automatic faction.
function GoalsTab.CycleHonor(db, step, maxHonor)
	local goals = Schema.GoalSettings(db, maxHonor)
	if goals == nil then
		return nil
	end
	-- The presets above the game's cap are left out, so the cycle never stalls on the cap;
	-- with a cap below every preset, the cap itself is the only choice.
	local presets = {}
	for _, preset in ipairs(GoalsTab.HONOR_PRESETS) do
		if not isNumber(maxHonor) or maxHonor < 1 or preset <= maxHonor then
			presets[#presets + 1] = preset
		end
	end
	if #presets == 0 then
		presets = { math.floor(maxHonor) }
	end
	goals.honorTarget = Filters.Next(presets, goals.honorTarget, step)
	goals = Schema.GoalSettings(db, maxHonor)
	return goals.honorTarget
end

function GoalsTab.CycleFaction(db, step, options, maxHonor)
	local goals = Schema.GoalSettings(db, maxHonor)
	if goals == nil then
		return nil
	end
	local current = goals.faction == nil and GoalsTab.AUTO or goals.faction
	local choice = Filters.Next(options or { GoalsTab.AUTO }, current, step)
	if choice == GoalsTab.AUTO then
		goals.faction = nil
	else
		goals.faction = choice
	end
	goals = Schema.GoalSettings(db, maxHonor)
	return goals.faction == nil and GoalsTab.AUTO or goals.faction
end

-- Drawing ------------------------------------------------------------------------------

-- frame -> { honorButton, factionButton, note, blocks = { honor, reputation } }, each block
-- { title, lines = { { label, value } }, track, bar, message, notes }. Kept per frame so a
-- second build on the same frame reuses what the first one made.
local states = {}

local function noWrap(fontString)
	if type(fontString.SetWordWrap) == "function" then
		fontString:SetWordWrap(false)
	end
end

local function newButton(frame, width)
	local button = CreateFrame("Button", nil, frame)
	button:SetSize(width, GoalsTab.BUTTON_HEIGHT)
	local background = button:CreateTexture(nil, "BACKGROUND")
	background:SetAllPoints(button)
	Window.PaintTexture(background, "tabActive")
	local highlight = button:CreateTexture(nil, "HIGHLIGHT")
	highlight:SetAllPoints(button)
	Window.PaintTexture(highlight, "highlight")
	button.label = Window.FontString(button, "GameFontHighlightSmall")
	button.label:SetPoint("CENTER", button, "CENTER", 0, 0)
	Window.PaintText(button.label, "text")
	button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	return button
end

local function newText(frame, color)
	local text = Window.FontString(frame, "GameFontHighlightSmall")
	text:SetJustifyH("LEFT")
	noWrap(text)
	Window.PaintText(text, color or "text")
	text:Hide()
	return text
end

local function newBlock(frame, x, width)
	local block = { x = x, width = width, lines = {}, notes = {} }
	block.title = Window.FontString(frame, "GameFontNormal")
	block.title:SetJustifyH("LEFT")
	block.title:SetWidth(width)
	noWrap(block.title)
	block.title:Hide()
	block.track = frame:CreateTexture(nil, "BACKGROUND")
	Window.PaintTexture(block.track, "track")
	block.track:Hide()
	block.bar = frame:CreateTexture(nil, "ARTWORK")
	Window.PaintTexture(block.bar, "neutral")
	block.bar:Hide()
	block.message = Window.FontString(frame, "GameFontHighlightSmall")
	block.message:SetJustifyH("LEFT")
	block.message:SetWidth(width)
	Window.PaintText(block.message, "muted")
	block.message:Hide()
	return block
end

local function hideBlock(block)
	block.title:Hide()
	block.track:Hide()
	block.bar:Hide()
	block.message:Hide()
	for _, entry in ipairs(block.lines) do
		entry.label:Hide()
		entry.value:Hide()
	end
	for _, note in ipairs(block.notes) do
		note:Hide()
	end
end

local function hideAll(state)
	state.honorButton:Hide()
	state.factionButton:Hide()
	state.note:Hide()
	hideBlock(state.blocks.honor)
	hideBlock(state.blocks.reputation)
end

local function at(text, frame, x, y)
	text:ClearAllPoints()
	text:SetPoint("TOPLEFT", frame, "TOPLEFT", x, -y)
end

local function drawBlock(frame, block, data, top)
	local y = top
	at(block.title, frame, block.x, y)
	block.title:SetText(data.title)
	block.title:Show()
	y = y + GoalsTab.LINE_HEIGHT + 2

	for i, row in ipairs(data.rows) do
		local entry = block.lines[i]
		if entry == nil then
			entry = { label = newText(frame, "muted"), value = newText(frame) }
			entry.label:SetWidth(GoalsTab.LABEL_WIDTH)
			entry.value:SetWidth(block.width - GoalsTab.LABEL_WIDTH)
			block.lines[i] = entry
		end
		at(entry.label, frame, block.x, y)
		entry.label:SetText(row.label)
		entry.label:Show()
		at(entry.value, frame, block.x + GoalsTab.LABEL_WIDTH, y)
		entry.value:SetText(row.text)
		Window.PaintText(entry.value, row.color or "text")
		entry.value:Show()
		y = y + GoalsTab.LINE_HEIGHT
		-- The bar sits under the line that holds the goal's range: after the first two lines
		-- (after the only one at Exalted).
		if i == math.min(2, #data.rows) and data.bar ~= nil then
			y = y + 2
			block.track:ClearAllPoints()
			block.track:SetPoint("TOPLEFT", frame, "TOPLEFT", block.x, -y)
			block.track:SetSize(block.width - GoalsTab.GAP, GoalsTab.BAR_HEIGHT)
			block.track:Show()
			local filled = math.floor((block.width - GoalsTab.GAP) * data.bar + 0.5)
			if filled > 0 then
				block.bar:ClearAllPoints()
				block.bar:SetPoint("TOPLEFT", frame, "TOPLEFT", block.x, -y)
				block.bar:SetSize(filled, GoalsTab.BAR_HEIGHT)
				block.bar:Show()
			end
			y = y + GoalsTab.BAR_HEIGHT + 4
		end
	end

	if data.message ~= nil then
		y = y + 2
		at(block.message, frame, block.x, y)
		block.message:SetText(data.message)
		block.message:Show()
		y = y + 2 * GoalsTab.LINE_HEIGHT
	end
	y = y + 2
	for i, line in ipairs(data.notes) do
		local note = block.notes[i]
		if note == nil then
			note = newText(frame, "muted")
			note:SetWidth(block.width - GoalsTab.GAP)
			block.notes[i] = note
		end
		at(note, frame, block.x, y)
		note:SetText(line)
		note:Show()
		y = y + GoalsTab.LINE_HEIGHT
	end
end

-- What the game reports, read once per refresh.
local function tracker()
	return ns.Tracker
end

local function maxHonor()
	local t = tracker()
	return t and t.ReadHonorMax() or nil
end

local function side()
	if type(UnitFactionGroup) ~= "function" then
		return nil
	end
	local ok, value = pcall(UnitFactionGroup, "player")
	if ok and (value == "Alliance" or value == "Horde") then
		return value
	end
	return nil
end

local function readReputation(id)
	local t = tracker()
	if t == nil or id == nil then
		return nil
	end
	return t.ReadReputation(id)
end

local function factionOptions()
	return GoalsTab.FactionOptions(function(id)
		return readReputation(id) ~= nil
	end)
end

local function showHint(button)
	if type(GameTooltip) ~= "table" or type(GameTooltip.SetOwner) ~= "function" then
		return
	end
	GameTooltip:SetOwner(button, "ANCHOR_BOTTOM")
	GameTooltip:SetText(Filters.HINT)
	GameTooltip:Show()
end

local function hideHint()
	if type(GameTooltip) == "table" and type(GameTooltip.Hide) == "function" then
		GameTooltip:Hide()
	end
end

-- Window.RegisterTab keeps a tab's frame when the tab registers again, so build can run
-- twice on the same frame: what the first build made is hidden and reused.
local function build(frame)
	local state = states[frame]
	if state ~= nil then
		hideAll(state)
		return
	end
	state = {}

	state.honorButton = newButton(frame, GoalsTab.HONOR_WIDTH)
	state.honorButton:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
	state.honorButton:SetScript("OnClick", function(_, mouseButton)
		GoalsTab.CycleHonor(ns.db, mouseButton == "RightButton" and -1 or 1, maxHonor())
		Window.Refresh()
	end)
	state.honorButton:SetScript("OnEnter", showHint)
	state.honorButton:SetScript("OnLeave", hideHint)
	state.honorButton:Hide()

	state.factionButton = newButton(frame, GoalsTab.FACTION_WIDTH)
	state.factionButton:SetPoint("TOPLEFT", frame, "TOPLEFT", GoalsTab.HONOR_WIDTH + 4, 0)
	state.factionButton:SetScript("OnClick", function(_, mouseButton)
		GoalsTab.CycleFaction(ns.db, mouseButton == "RightButton" and -1 or 1, factionOptions(), maxHonor())
		Window.Refresh()
	end)
	state.factionButton:SetScript("OnEnter", showHint)
	state.factionButton:SetScript("OnLeave", hideHint)
	state.factionButton:Hide()

	state.note = newText(frame, "muted")
	state.note:SetPoint("TOPLEFT", frame, "TOPLEFT", GoalsTab.HONOR_WIDTH + GoalsTab.FACTION_WIDTH + 12, -3)
	state.note:SetText(GoalsTab.NOTE)

	local width = Window.ContentSize()
	local half = math.floor(width / 2)
	state.blocks = {
		honor = newBlock(frame, 0, half),
		reputation = newBlock(frame, half, width - half),
	}
	states[frame] = state
end

local function dateOf(ts)
	if type(date) ~= "function" then
		return nil
	end
	return date("*t", ts)
end

local function refresh(frame, ctx)
	if states[frame] == nil then
		build(frame)
	end
	local state = states[frame]
	hideAll(state)
	local db = ns.db
	if type(db) ~= "table" then
		return
	end
	local goals = Schema.GoalSettings(db, maxHonor())
	local charMatches = Account.Scope(db, "character", ns.CurrentCharKey())
	local factionId, automatic = GoalsTab.Faction(goals, charMatches, side())
	local t = tracker()
	local data = GoalsTab.Data({
		matches = ctx.matches,
		turnins = ctx.turnins,
		now = ctx.now,
		dateOf = dateOf,
		goals = goals,
		honor = t and t.ReadHonor() or nil,
		factionId = factionId,
		automatic = automatic,
		reputation = readReputation(factionId),
		scope = ctx.scope,
	})

	state.honorButton.label:SetText("Honor target: " .. goals.honorTarget)
	state.honorButton:Show()
	local factionText = string.gsub(data.reputation.title, "^Reputation: ", "")
	state.factionButton.label:SetText("Faction: " .. factionText)
	state.factionButton:Show()
	state.note:Show()

	local top = GoalsTab.BUTTON_HEIGHT + GoalsTab.GAP * 2
	drawBlock(frame, state.blocks.honor, data.honor, top)
	drawBlock(frame, state.blocks.reputation, data.reputation, top)
end

-- Exposed so a spec can register the tab again on the same frame.
GoalsTab.Build, GoalsTab.Refresh = build, refresh

Window.RegisterTab("goals", build, refresh, { ownMatches = true })
