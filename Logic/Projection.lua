-- Logic/Projection.lua — honor, reputation and rank projections: pace, remaining, estimate
-- and the next reputation standing.
--
-- Pure layer: no WoW API, no frame, no global, and no date() or time() call. The caller
-- reads the clock and the game (current honor, the faction's standing and range) and
-- hands them in, so every function here is testable outside the game. The Goals tab reads
-- these numbers; it computes nothing itself.
--
-- Matches are the records of Logic/Session.lua; any field may be nil. A match may carry
-- reputation = { [factionId] = delta }, the reputation it gave by faction ID. They are
-- read, never modified, and every function returns new tables.
--
-- Every pace carries its basis, so a view can say what a projection is based on:
--   basis = { kind, n, days, matches, seconds, turnins, turninValue }
--     kind     "lastN" (the last n matches that carry the value) or "days" (the matches
--              that ended in the last `days` days before now)
--     n        the number of matches asked for (kind "lastN"), nil otherwise
--     days     the number of days asked for (kind "days"), nil otherwise
--     matches  how many matches the pace was computed from
--     seconds  the match time the hourly pace was computed from (honor only), 0 when none
--     turnins      how many mark turn-ins were counted (HonorPace and ReputationPace with
--                  opts.turnins), 0 otherwise
--     turninValue  their summed honor or reputation, 0 when none were counted
--
-- Mark turn-ins (issue #97). HonorPace and ReputationPace take opts.turnins, the turn-in
-- records of Logic/TurnIns.lua ({ at, questId, marks, honor, reputation = { [factionId] =
-- n } }), read, never modified. The turn-ins counted are those whose numeric at falls in
-- the sample window, both edges inclusive: from the earliest time of the picked matches
-- (startedAt, else endedAt) to opts.now when it is a number, else to the latest time of
-- the picked matches (endedAt, else startedAt). Without a picked match there is no window
-- and no turn-in is counted. Their value is added to the match value before dividing: the
-- number of matches and the match time stay those of the matches, and MIN_MATCHES still
-- counts matches only, so turn-ins never make a pace appear. Known effect: a large batch
-- of turn-ins inside the window raises the pace until the window moves past it.
local _, ns = ...

local Projection = {}
ns.Projection = Projection

-- Logic/Stats.lua owns the honor of a match (D11) and the time window, Logic/Form.lua the
-- time order of matches; BGLedger.toc loads both before this file.
local Stats = assert(ns.Stats, "Logic/Stats.lua must be loaded before Logic/Projection.lua")
local Form = assert(ns.Form, "Logic/Form.lua must be loaded before Logic/Projection.lua")
local Rank = assert(ns.Rank, "Logic/Rank.lua must be loaded before Logic/Projection.lua")

local SECONDS_PER_DAY = 86400
local SECONDS_PER_HOUR = 3600

-- The defaults of a pace: the last 20 matches, or the last 7 days.
Projection.DEFAULT_LAST_N = 20
Projection.DEFAULT_DAYS = 7

-- Below this many matches a pace is not given: nil, not a guess.
Projection.MIN_MATCHES = 3

-- The standard reputation thresholds: the lowest value of each standing, indexed by the
-- game's standing ID (1 Hated .. 8 Exalted). NextStanding uses them only to reach Exalted;
-- the range of the current standing always comes from the game.
Projection.STANDING_THRESHOLDS = { -42000, -6000, -3000, 0, 3000, 9000, 21000, 42000 }

-- A real number: not nil, not a string, not NaN.
local function isNumber(value)
	return type(value) == "number" and value == value
end

-- A count option as a whole number of at least 1, or the default when it is not usable.
local function count(value, default)
	if not isNumber(value) or value < 1 then
		return default
	end
	return math.floor(value)
end

-- The seconds a match lasted: its duration, or endedAt - startedAt; nil when neither is a
-- positive number.
local function matchSeconds(match)
	if isNumber(match.duration) and match.duration > 0 then
		return match.duration
	end
	if isNumber(match.endedAt) and isNumber(match.startedAt) and match.endedAt > match.startedAt then
		return match.endedAt - match.startedAt
	end
	return nil
end

-- The matches a pace reads, in time order, each paired with its value from valueOf (the
-- matches whose value is nil are skipped), and the basis without its counts.
--
-- opts = { kind = "lastN" | "days", n, days, now }; a missing or unknown kind is "lastN".
-- Kind "days" keeps the matches that ended at or after now - days * 86400 (Stats.Filter);
-- without a numeric now no match is kept.
local function sample(matches, opts, valueOf)
	if type(opts) ~= "table" then
		opts = {}
	end
	local basis
	local candidates
	if opts.kind == "days" then
		local days = count(opts.days, Projection.DEFAULT_DAYS)
		basis = { kind = "days", days = days }
		if isNumber(opts.now) then
			candidates = Form.Ordered(Stats.Filter(matches, opts.now - days * SECONDS_PER_DAY, nil))
		else
			candidates = {}
		end
	else
		basis = { kind = "lastN", n = count(opts.n, Projection.DEFAULT_LAST_N) }
		candidates = Form.Ordered(matches)
	end

	local picked = {}
	for _, match in ipairs(candidates) do
		local value = valueOf(match)
		if isNumber(value) then
			picked[#picked + 1] = { match = match, value = value }
		end
	end
	if basis.kind == "lastN" and #picked > basis.n then
		local tail = {}
		for i = #picked - basis.n + 1, #picked do
			tail[#tail + 1] = picked[i]
		end
		picked = tail
	end
	return picked, basis
end

-- The first numeric value among the given ones, or nil.
local function firstNumber(a, b)
	if isNumber(a) then
		return a
	end
	if isNumber(b) then
		return b
	end
	return nil
end

-- The turn-ins of the sample window (see the top of this file) and the sum of their
-- values. valueOf(turnin) gives a turn-in's value; a turn-in whose value is not a number,
-- or whose at is not a number, is skipped. Returns count, total; 0, 0 without a window.
local function turnInsOf(picked, turnins, now, valueOf)
	if type(turnins) ~= "table" then
		return 0, 0
	end
	local from, to
	for _, entry in ipairs(picked) do
		local m = entry.match
		local first = firstNumber(m.startedAt, m.endedAt)
		local last = firstNumber(m.endedAt, m.startedAt)
		if first ~= nil and (from == nil or first < from) then
			from = first
		end
		if last ~= nil and (to == nil or last > to) then
			to = last
		end
	end
	if isNumber(now) then
		to = now
	end
	if from == nil or to == nil then
		return 0, 0
	end
	local counted, total = 0, 0
	for _, turnin in ipairs(turnins) do
		if type(turnin) == "table" and isNumber(turnin.at) and turnin.at >= from and turnin.at <= to then
			local value = valueOf(turnin)
			if isNumber(value) then
				counted = counted + 1
				total = total + value
			end
		end
	end
	return counted, total
end

-- The honor pace over recent matches.
--
-- opts = { kind = "lastN" | "days", n = 20, days = 7, now }: kind "lastN" (the default)
-- reads the last n finished matches whose honor is known (Stats.MatchHonor); kind "days"
-- reads those that ended in the last `days` days before now, and needs now. opts.turnins
-- adds the honor of the mark turn-ins in the sample window (see the top of this file).
--
-- Returns { perMatch, perHour, basis }:
--   perMatch  the honor earned per match (turn-in honor included), nil with fewer than
--             MIN_MATCHES matches
--   perHour   the honor earned per hour of match time, over the matches whose duration
--             is known (duration, or endedAt - startedAt), turn-in honor included; nil
--             with fewer than MIN_MATCHES such matches
--   basis     see the top of this file; basis.matches counts the matches with honor,
--             basis.seconds the match time perHour divides by
function Projection.HonorPace(matches, opts)
	local picked, basis = sample(matches, opts, Stats.MatchHonor)
	local now, turnins
	if type(opts) == "table" then
		now, turnins = opts.now, opts.turnins
	end
	local counted, extra = turnInsOf(picked, turnins, now, function(turnin)
		return turnin.honor
	end)
	local honor, timedHonor, seconds, timed = extra, extra, 0, 0
	for _, entry in ipairs(picked) do
		honor = honor + entry.value
		local length = matchSeconds(entry.match)
		if length then
			timedHonor = timedHonor + entry.value
			seconds = seconds + length
			timed = timed + 1
		end
	end
	basis.matches = #picked
	basis.seconds = seconds
	basis.turnins = counted
	basis.turninValue = extra

	local pace = { basis = basis }
	if #picked >= Projection.MIN_MATCHES then
		pace.perMatch = honor / #picked
	end
	if timed >= Projection.MIN_MATCHES and seconds > 0 then
		pace.perHour = timedHonor / seconds * SECONDS_PER_HOUR
	end
	return pace
end

-- The reputation pace with one faction over recent matches: the mean of
-- match.reputation[factionId] over the matches that carry a number for that faction (a
-- match without one is skipped, so it does not dilute the pace). opts as in HonorPace;
-- opts.turnins adds turnin.reputation[factionId] of the turn-ins in the sample window.
--
-- Returns { perMatch, basis }: perMatch nil with fewer than MIN_MATCHES matches or a nil
-- factionId; it may be zero or negative (a reputation loss). basis.seconds is always 0.
function Projection.ReputationPace(matches, factionId, opts)
	local picked, basis = sample(matches, opts, function(match)
		local reputation = match.reputation
		if factionId == nil or type(reputation) ~= "table" then
			return nil
		end
		return reputation[factionId]
	end)
	local now, turnins
	if type(opts) == "table" then
		now, turnins = opts.now, opts.turnins
	end
	local counted, extra = turnInsOf(picked, turnins, now, function(turnin)
		if factionId == nil or type(turnin.reputation) ~= "table" then
			return nil
		end
		return turnin.reputation[factionId]
	end)
	local total = extra
	for _, entry in ipairs(picked) do
		total = total + entry.value
	end
	basis.matches = #picked
	basis.seconds = 0
	basis.turnins = counted
	basis.turninValue = extra

	local pace = { basis = basis }
	if #picked >= Projection.MIN_MATCHES then
		pace.perMatch = total / #picked
	end
	return pace
end

-- The rank points pace over recent matches (issue #114): the matches whose rank points are
-- known (Rank.MatchPoints), picked like HonorPace's (opts.kind "lastN" or "days"; turn-ins
-- are not counted: they give no rank points). Of the picked matches, those that ended at the
-- week's cap (Rank.EndedAtCap) are left out of the pace, since they gave fewer points than
-- they earned, and counted in basis.capped.
--
-- Returns { perMatch, perHour, basis } as HonorPace; basis.matches counts the matches the
-- pace read (capped ones excluded), basis.capped the ones left out, basis.turnins is 0.
function Projection.RankPace(matches, opts)
	local sampled, basis = sample(matches, opts, Rank.MatchPoints)
	local picked, capped = {}, 0
	for _, entry in ipairs(sampled) do
		if Rank.EndedAtCap(entry.match) then
			capped = capped + 1
		else
			picked[#picked + 1] = entry
		end
	end
	local points, timedPoints, seconds, timed = 0, 0, 0, 0
	for _, entry in ipairs(picked) do
		points = points + entry.value
		local length = matchSeconds(entry.match)
		if length then
			timedPoints = timedPoints + entry.value
			seconds = seconds + length
			timed = timed + 1
		end
	end
	basis.matches = #picked
	basis.capped = capped
	basis.seconds = seconds
	basis.turnins = 0
	basis.turninValue = 0

	local pace = { basis = basis }
	if #picked >= Projection.MIN_MATCHES then
		pace.perMatch = points / #picked
	end
	if timed >= Projection.MIN_MATCHES and seconds > 0 then
		pace.perHour = timedPoints / seconds * SECONDS_PER_HOUR
	end
	return pace
end

-- How many finished matches a day were played over the last `days` days before now
-- (default DEFAULT_DAYS), the input of Estimate's days.
--
-- Returns { perDay, basis }: perDay nil with fewer than MIN_MATCHES matches in the window
-- or without a numeric now; basis = { kind = "days", days, matches, seconds = 0 }.
function Projection.MatchesPerDay(matches, now, days)
	local picked, basis = sample(matches, { kind = "days", days = days, now = now }, function()
		return 0
	end)
	basis.matches = #picked
	basis.seconds = 0

	local rate = { basis = basis }
	if #picked >= Projection.MIN_MATCHES then
		rate.perDay = #picked / basis.days
	end
	return rate
end

-- What is left to a goal: max(0, target - current), or nil when either is not a number.
function Projection.Remaining(current, target)
	if not isNumber(current) or not isNumber(target) then
		return nil
	end
	return math.max(0, target - current)
end

-- An estimate of how long a goal takes at a pace.
--
-- remaining      the amount left (Remaining)
-- pace           a HonorPace or ReputationPace result: { perMatch, perHour, basis }
-- matchesPerDay  matches played a day (MatchesPerDay(...).perDay)
-- now            the current timestamp, for date
--
-- Returns { matches, hours, days, date, basis }, each nil when its input is missing:
--   matches  ceil(remaining / perMatch); nil when perMatch is not positive
--   hours    remaining / perHour, not rounded; nil when perHour is not positive
--   days     matches / matchesPerDay, not rounded; nil without matches or when
--            matchesPerDay is not positive
--   date     now + days * 86400, a timestamp; nil without days or now
--   basis    pace.basis, so the view can say what the estimate is based on
-- A remaining of 0 (the goal is met) gives 0 matches, 0 hours, 0 days and date = now,
-- whenever the corresponding pace is positive.
function Projection.Estimate(remaining, pace, matchesPerDay, now)
	local estimate = {}
	if type(pace) == "table" then
		estimate.basis = pace.basis
	end
	if not isNumber(remaining) or remaining < 0 or type(pace) ~= "table" then
		return estimate
	end

	local perMatch, perHour = pace.perMatch, pace.perHour
	if isNumber(perMatch) and perMatch > 0 then
		estimate.matches = math.ceil(remaining / perMatch)
	end
	if isNumber(perHour) and perHour > 0 then
		estimate.hours = remaining / perHour
	end
	if estimate.matches ~= nil and isNumber(matchesPerDay) and matchesPerDay > 0 then
		estimate.days = estimate.matches / matchesPerDay
		if isNumber(now) then
			estimate.date = now + estimate.days * SECONDS_PER_DAY
		end
	end
	return estimate
end

-- The reputation left to the next standing and to Exalted.
--
-- value, min, max  the faction's current reputation and the range of the current
--                  standing, as the game reports them (the bottom and top of the bar)
-- reaction         the current standing ID, 1 Hated .. 8 Exalted
-- thresholds       the lowest value of each standing by standing ID; STANDING_THRESHOLDS
--                  when nil. The last entry is Exalted.
--
-- Returns { toNext, nextReaction, toExalted, exalted, current, span }, or nil when value,
-- min, max or reaction is not a number:
--   toNext        max - value, at least 0; nil at Exalted
--   nextReaction  reaction + 1; nil at Exalted
--   toExalted     the Exalted threshold - value, at least 0
--   exalted       true when reaction is the last standing (or beyond)
--   current       value - min, the progress inside the current standing
--   span          max - min, the size of the current standing
function Projection.NextStanding(value, min, max, reaction, thresholds)
	if not (isNumber(value) and isNumber(min) and isNumber(max) and isNumber(reaction)) then
		return nil
	end
	if type(thresholds) ~= "table" or #thresholds == 0 then
		thresholds = Projection.STANDING_THRESHOLDS
	end
	local top = #thresholds
	local standing = {
		current = value - min,
		span = max - min,
		exalted = reaction >= top,
	}
	local exaltedAt = thresholds[top]
	if isNumber(exaltedAt) then
		standing.toExalted = math.max(0, exaltedAt - value)
	end
	if standing.exalted then
		standing.toExalted = 0
	else
		standing.toNext = math.max(0, max - value)
		standing.nextReaction = math.floor(reaction) + 1
	end
	return standing
end
