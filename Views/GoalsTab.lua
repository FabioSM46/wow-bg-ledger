-- Views/GoalsTab.lua — the Goals tab of the /bgl show window: how far the honor target and
-- the reputation goal are, and when they are reached at the current pace.
--
-- Views layer: every number comes from Logic/Projection.lua (pace, remaining, estimate,
-- next standing) and the goal settings (Schema.GoalSettings, issue #80); the current honor
-- and reputation come from Game/Tracker.lua. This file picks the lines and lays them out.
-- GoalsTab.Data and the cycle helpers take plain data and are tested with busted; only
-- build and refresh at the bottom create frames and read the game.
--
--   two panels side by side, Honor on the left and Reputation on the right. Each one has
--   its own choice in its top right corner, so it is plain what the choice changes: the
--   honor target (the presets of GoalsTab.HONOR_PRESETS) and the reputation faction
--   (automatic, then the battleground factions the character can see). A click opens the
--   list of choices (Views/Menu.lua); both write through Schema.GoalSettings, so they
--   persist like /bgl goal. Under the title: a progress bar with its percentage, then the
--   current value, the goal, what is left, the pace and the estimate, and at the bottom the
--   basis of the pace. Without enough data a panel says so instead of showing a number.
--
-- The paces follow the window's scope (this character or the whole account); the current
-- honor and reputation are always the current character's, and each block says so.
-- The paces count the scope's mark turn-ins too (ctx.turnins, issue #97); the basis line
-- names them when any were counted.
--
-- The window shell (Views/Window.lua) handles unusable saved data, no match yet and the
-- match in progress. The tab registers with ownMatches: it reads ctx.matches, not the
-- filtered ones, so the filter bar neither changes the paces nor hides the tab; and with
-- filters = false, so the bar says the filters do not apply instead of offering them.
local _, ns = ...

local GoalsTab = {}
ns.GoalsTab = GoalsTab

local Projection = assert(ns.Projection, "Logic/Projection.lua must be loaded before Views/GoalsTab.lua")
local Reputation = assert(ns.Reputation, "Logic/Reputation.lua must be loaded before Views/GoalsTab.lua")
local Schema = assert(ns.Schema, "Logic/Schema.lua must be loaded before Views/GoalsTab.lua")
local Account = assert(ns.Account, "Logic/Account.lua must be loaded before Views/GoalsTab.lua")
local Window = assert(ns.Window, "Views/Window.lua must be loaded before Views/GoalsTab.lua")
local Widgets = assert(ns.Widgets, "Views/Widgets.lua must be loaded before Views/GoalsTab.lua")
local Menu = assert(ns.Menu, "Views/Menu.lua must be loaded before Views/GoalsTab.lua")

-- The honor targets the list offers, in order.
GoalsTab.HONOR_PRESETS = { 25000, 15000, 10000 }

-- The faction list's first choice: no faction set, Reputation.DefaultFaction picks it.
GoalsTab.AUTO = "auto"
GoalsTab.AUTO_LABEL = "Automatic"

-- Geometry (pixels). Two panels side by side, each half the content width; the longest
-- one is about 14 lines and the bar, well inside the content height with the filter bar.
GoalsTab.LINE_HEIGHT = 18
GoalsTab.NOTE_HEIGHT = 14
GoalsTab.BUTTON_HEIGHT = 20
GoalsTab.HONOR_WIDTH = 130
GoalsTab.FACTION_WIDTH = 220
GoalsTab.GAP = 8
GoalsTab.INSET = 12
GoalsTab.BAR_HEIGHT = 10
GoalsTab.PANEL_HEIGHT = 380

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

-- "42%" for a fraction of the progress bar, or nil without one.
local function percentText(value)
	if not isNumber(value) then
		return nil
	end
	return string.format("%d%%", math.floor(value * 100 + 0.5))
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
	local block = { title = "Honor", heading = "Honor", rows = {}, notes = {} }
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
	local block = { title = "Reputation: " .. name, heading = "Reputation", choice = name, rows = {}, notes = {} }
	if input.automatic then
		block.title = block.title .. " (automatic)"
		block.choice = name .. " (automatic)"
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
--   { title, heading, choice?, rows = { { label, text, color? } }, bar (0-1 or nil),
--     barText ("42%" or nil), message?, notes }
-- heading is the panel's title and choice what its dropdown shows (the reputation's faction);
-- message is the sentence a block shows when it cannot give a number (not enough data,
-- goal reached, nothing reported); notes are the muted basis lines.
function GoalsTab.Data(input)
	input = type(input) == "table" and input or {}
	local goals = type(input.goals) == "table" and input.goals or {}
	if not isNumber(goals.honorTarget) then
		goals = { honorTarget = Schema.DEFAULT_HONOR_TARGET, standing = goals.standing, faction = goals.faction }
	end
	local rate = Projection.MatchesPerDay(input.matches, input.now, Projection.DEFAULT_DAYS)
	local data = {
		honor = honorBlock(input, goals, rate),
		reputation = reputationBlock(input, goals, rate),
	}
	data.honor.choice = "Target: " .. whole(goals.honorTarget)
	data.honor.barText = percentText(data.honor.bar)
	data.reputation.barText = percentText(data.reputation.bar)
	return data
end

-- The choices of the faction list: GoalsTab.AUTO, then every battleground faction (both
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

-- The honor targets the list offers: the presets the game's cap allows (every one without a
-- readable cap; the cap itself when it is below them all), plus the current target when it
-- is none of them (set with /bgl goal honor), largest first. Pure.
function GoalsTab.HonorOptions(current, maxHonor)
	local capped = isNumber(maxHonor) and maxHonor >= 1
	local options, seen = {}, {}
	local function add(value)
		if isNumber(value) and value >= 1 and not seen[value] then
			seen[value] = true
			options[#options + 1] = value
		end
	end
	for _, preset in ipairs(GoalsTab.HONOR_PRESETS) do
		if not capped or preset <= maxHonor then
			add(preset)
		end
	end
	if #options == 0 and capped then
		add(math.floor(maxHonor))
	end
	add(current)
	table.sort(options, function(a, b)
		return a > b
	end)
	return options
end

-- The lines of the two lists, for Menu.Open: { { value, text, checked } }. nameOf(id) names
-- a faction (nil: "faction <id>"); a pipe in a name is escaped.
function GoalsTab.HonorItems(current, maxHonor)
	local items = {}
	for i, value in ipairs(GoalsTab.HonorOptions(current, maxHonor)) do
		items[i] = { value = value, text = whole(value), checked = value == current }
	end
	return items
end

function GoalsTab.FactionItems(options, current, nameOf)
	if current == nil then
		current = GoalsTab.AUTO
	end
	local items = {}
	for i, value in ipairs(options or { GoalsTab.AUTO }) do
		local text = GoalsTab.AUTO_LABEL
		if value ~= GoalsTab.AUTO then
			local name = type(nameOf) == "function" and nameOf(value) or nil
			if type(name) == "string" and name ~= "" then
				text = string.gsub(name, "|", "||")
			else
				text = "faction " .. tostring(value)
			end
		end
		items[i] = { value = value, text = text, checked = value == current }
	end
	return items
end

-- The choices write into db.settings.goals through Schema.GoalSettings, so they persist
-- like /bgl goal and are repaired (and the honor target capped to maxHonor) the same way.
-- Each returns the value the settings hold afterwards, or nil when db is not a table.
-- SetFaction takes GoalsTab.AUTO for the automatic faction and returns it for one.
function GoalsTab.SetHonor(db, value, maxHonor)
	local goals = Schema.GoalSettings(db, maxHonor)
	if goals == nil then
		return nil
	end
	if isNumber(value) then
		goals.honorTarget = value
	end
	goals = Schema.GoalSettings(db, maxHonor)
	return goals.honorTarget
end

function GoalsTab.SetFaction(db, choice, maxHonor)
	local goals = Schema.GoalSettings(db, maxHonor)
	if goals == nil then
		return nil
	end
	if choice == GoalsTab.AUTO or choice == nil then
		goals.faction = nil
	else
		goals.faction = choice
	end
	goals = Schema.GoalSettings(db, maxHonor)
	return goals.faction == nil and GoalsTab.AUTO or goals.faction
end

-- Drawing ------------------------------------------------------------------------------

-- frame -> { panels = { honor, reputation } }, each panel { frame, heading, choice (the
-- dropdown), track, bar, percent, lines = { { label, value } }, message, notes }. Kept per
-- frame so a second build on the same frame reuses what the first one made.
local states = {}

local function newText(parent, color, justify)
	local text = Window.FontString(parent, "GameFontHighlightSmall")
	text:SetJustifyH(justify or "LEFT")
	Widgets.NoWrap(text)
	Window.PaintText(text, color or "text")
	text:Hide()
	return text
end

local function at(region, parent, x, y)
	region:ClearAllPoints()
	region:SetPoint("TOPLEFT", parent, "TOPLEFT", x, -y)
end

local function newPanel(frame, x, width, choiceWidth)
	local panel = { width = width, inner = width - 2 * GoalsTab.INSET, lines = {}, notes = {} }
	panel.frame = CreateFrame("Frame", nil, frame)
	panel.frame:SetPoint("TOPLEFT", frame, "TOPLEFT", x, 0)
	panel.frame:SetSize(width, GoalsTab.PANEL_HEIGHT)
	Widgets.Fill(panel.frame, "BACKGROUND", "panel")
	Widgets.Border(panel.frame, "border")

	panel.heading = Window.FontString(panel.frame, "GameFontNormal")
	panel.heading:SetPoint("TOPLEFT", panel.frame, "TOPLEFT", GoalsTab.INSET, -(GoalsTab.INSET + 3))
	panel.choice = Widgets.Dropdown(panel.frame, choiceWidth, GoalsTab.BUTTON_HEIGHT, { small = true })
	panel.choice:SetPoint("TOPRIGHT", panel.frame, "TOPRIGHT", -GoalsTab.INSET, -GoalsTab.INSET)

	panel.track = panel.frame:CreateTexture(nil, "BORDER")
	Window.PaintTexture(panel.track, "track")
	panel.bar = panel.frame:CreateTexture(nil, "ARTWORK")
	Window.PaintTexture(panel.bar, "accent")
	panel.percent = newText(panel.frame, "text", "RIGHT")
	panel.percent:SetWidth(40)

	panel.message = Window.FontString(panel.frame, "GameFontHighlightSmall")
	panel.message:SetJustifyH("LEFT")
	panel.message:SetWidth(panel.inner)
	Window.PaintText(panel.message, "text")
	panel.message:Hide()
	return panel
end

local function drawPanel(panel, data)
	local parent, x = panel.frame, GoalsTab.INSET
	panel.heading:SetText(data.heading or data.title)
	panel.choice.label:SetText(data.choice or "")

	local y = GoalsTab.INSET + GoalsTab.BUTTON_HEIGHT + GoalsTab.GAP
	panel.track:Hide()
	panel.bar:Hide()
	panel.percent:Hide()
	if data.bar ~= nil then
		-- The bar leaves room for its percentage on the right.
		local length = panel.inner - 44
		at(panel.track, parent, x, y)
		panel.track:SetSize(length, GoalsTab.BAR_HEIGHT)
		panel.track:Show()
		local filled = math.floor(length * data.bar + 0.5)
		if filled > 0 then
			at(panel.bar, parent, x, y)
			panel.bar:SetSize(filled, GoalsTab.BAR_HEIGHT)
			panel.bar:Show()
		end
		at(panel.percent, parent, x + length + 4, y - 1)
		panel.percent:SetText(data.barText or "")
		panel.percent:Show()
		y = y + GoalsTab.BAR_HEIGHT + GoalsTab.GAP
	end

	for i, row in ipairs(data.rows) do
		local entry = panel.lines[i]
		if entry == nil then
			entry = { label = newText(parent, "muted"), value = newText(parent, "text", "RIGHT") }
			entry.label:SetWidth(panel.inner / 2)
			entry.value:SetWidth(panel.inner / 2)
			panel.lines[i] = entry
		end
		at(entry.label, parent, x, y)
		entry.label:SetText(row.label)
		entry.label:Show()
		at(entry.value, parent, x + panel.inner / 2, y)
		entry.value:SetText(row.text)
		Window.PaintText(entry.value, row.color or "text")
		entry.value:Show()
		y = y + GoalsTab.LINE_HEIGHT
	end
	for i = #data.rows + 1, #panel.lines do
		panel.lines[i].label:Hide()
		panel.lines[i].value:Hide()
	end

	if data.message ~= nil then
		y = y + GoalsTab.GAP / 2
		at(panel.message, parent, x, y)
		panel.message:SetText(data.message)
		panel.message:Show()
	else
		panel.message:Hide()
	end

	-- The basis of the pace: muted lines at the foot of the panel.
	local count = #data.notes
	for i, line in ipairs(data.notes) do
		local note = panel.notes[i]
		if note == nil then
			note = newText(parent, "muted")
			note:SetWidth(panel.inner)
			panel.notes[i] = note
		end
		note:ClearAllPoints()
		note:SetPoint("BOTTOMLEFT", parent, "BOTTOMLEFT", x, GoalsTab.INSET + (count - i) * GoalsTab.NOTE_HEIGHT)
		note:SetText(line)
		note:Show()
	end
	for i = count + 1, #panel.notes do
		panel.notes[i]:Hide()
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

local function factionName(id)
	local reading = readReputation(id)
	return type(reading) == "table" and reading.name or nil
end

-- Window.RegisterTab keeps a tab's frame when the tab registers again, so build can run
-- twice on the same frame: what the first build made is reused.
local function build(frame, ctx)
	if states[frame] ~= nil then
		return
	end
	local width = (ctx and ctx.width) or Window.ContentSize()
	local half = math.floor((width - GoalsTab.GAP) / 2)
	local state = {
		panels = {
			honor = newPanel(frame, 0, half, GoalsTab.HONOR_WIDTH),
			reputation = newPanel(frame, half + GoalsTab.GAP, width - half - GoalsTab.GAP, GoalsTab.FACTION_WIDTH),
		},
	}
	state.panels.honor.choice:SetScript("OnClick", function(self)
		local goals = Schema.GoalSettings(ns.db, maxHonor())
		if goals == nil then
			return
		end
		Menu.Toggle(self, GoalsTab.HonorItems(goals.honorTarget, maxHonor()), function(value)
			GoalsTab.SetHonor(ns.db, value, maxHonor())
			Window.Refresh()
		end, self.menuWidth)
	end)
	state.panels.reputation.choice:SetScript("OnClick", function(self)
		local goals = Schema.GoalSettings(ns.db, maxHonor())
		if goals == nil then
			return
		end
		Menu.Toggle(self, GoalsTab.FactionItems(factionOptions(), goals.faction, factionName), function(value)
			GoalsTab.SetFaction(ns.db, value, maxHonor())
			Window.Refresh()
		end, self.menuWidth)
	end)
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
		build(frame, ctx)
	end
	local state = states[frame]
	local db = ns.db
	if type(db) ~= "table" then
		state.panels.honor.frame:Hide()
		state.panels.reputation.frame:Hide()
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

	for key, panel in pairs(state.panels) do
		panel.frame:Show()
		drawPanel(panel, data[key])
	end
end

-- Exposed so a spec can register the tab again on the same frame.
GoalsTab.Build, GoalsTab.Refresh = build, refresh

Window.RegisterTab("goals", build, refresh, { ownMatches = true, filters = false })
