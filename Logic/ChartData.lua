-- Logic/ChartData.lua — per-map chart series, axis scale and tooltip lines (also used per
-- trends bucket, with the bucket as the summary).
--
-- Pure layer: no WoW API, no frame, no global. The input is the output of
-- Stats.ByMap(matches, settings), a dense array of { map, summary } with
-- summary = { games, wins, losses, draws, left, winrate, honor, marks }, honor being the sum
-- of Stats.MatchHonor (D11). The output is what
-- the chart toolkit draws (value, segments, Scale): it knows nothing about matches, and the
-- tooltip text is produced here, so the numbers on hover are the numbers in the table
-- (AGENTS.md: "A number shown anywhere is computed in layer 1 and has a spec").
local _, ns = ...

local ChartData = {}
ns.ChartData = ChartData

-- The summary field each bar metric reads.
local METRIC = { winrate = "winrate", honor = "honor", marks = "marks" }

-- A drawable number: not nil, not a string, not NaN, not infinite.
local function isNumber(value)
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

-- A count read from a summary: a finite number, or 0 when it is missing or not drawable.
local function count(summary, field)
	local value = summary[field]
	if isNumber(value) then
		return value
	end
	return 0
end

-- An exact number as text: whole numbers without a decimal point, others with one decimal.
local function exact(value)
	if value == math.floor(value) then
		return string.format("%d", value)
	end
	return string.format("%.1f", value)
end

-- The tooltip lines for one map: plain strings, the view applies the colour.
local function tooltip(map, summary)
	local winrate = summary.winrate
	local winrateText
	if isNumber(winrate) then
		winrateText = string.format("%.1f%%", winrate * 100)
	else
		winrateText = "no data"
	end
	return {
		map,
		"Games: " .. exact(count(summary, "games")),
		string.format(
			"W/L/D/Left: %s/%s/%s/%s",
			exact(count(summary, "wins")),
			exact(count(summary, "losses")),
			exact(count(summary, "draws")),
			exact(count(summary, "left"))
		),
		"Winrate: " .. winrateText,
		"Honor: " .. exact(count(summary, "honor")),
		"Marks: " .. exact(count(summary, "marks")),
	}
end

-- Calls fn(map, summary) for every well-formed row of byMap, in order.
local function eachRow(byMap, fn)
	if type(byMap) ~= "table" then
		return
	end
	for _, row in ipairs(byMap) do
		if type(row) == "table" and type(row.map) == "string" and type(row.summary) == "table" then
			fn(row.map, row.summary)
		end
	end
end

-- One bar per map for metric "winrate", "honor" or "marks".
--
-- Returns a dense array of { label = map, value = <number|nil>, tooltip = { <lines> } } in
-- the byMap order. A winrate value is a ratio in [0, 1]; a nil winrate stays nil (the view
-- draws it as "no data"). An unknown metric returns an empty array.
function ChartData.PerMap(byMap, metric)
	local bars = {}
	local field = METRIC[metric]
	if field == nil then
		return bars
	end
	eachRow(byMap, function(map, summary)
		local value = summary[field]
		if not isNumber(value) then
			if field == "winrate" then
				value = nil
			else
				value = 0
			end
		end
		bars[#bars + 1] = { label = map, value = value, tooltip = tooltip(map, summary) }
	end)
	return bars
end

-- One stacked bar per map: wins, losses, and draws plus early leaves as one neutral segment.
--
-- Returns a dense array of { label = map, segments = { { key = "win", value },
-- { key = "loss", value }, { key = "neutral", value } }, tooltip = { <lines> } } in the
-- byMap order. Each segment is the count the tooltip's W/L/D/Left line shows, so the bar
-- and the tooltip always agree. For a Stats.ByMap row the segments sum to the map's games
-- (Stats.Summarize counts a game and its result together); a row whose counts disagree with
-- its games is drawn from the counts, and no segment is invented to fill the gap.
function ChartData.StackedWL(byMap)
	local bars = {}
	eachRow(byMap, function(map, summary)
		bars[#bars + 1] = {
			label = map,
			segments = {
				{ key = "win", value = count(summary, "wins") },
				{ key = "loss", value = count(summary, "losses") },
				{ key = "neutral", value = count(summary, "draws") + count(summary, "left") },
			},
			tooltip = tooltip(map, summary),
		}
	end)
	return bars
end

-- The smallest readable step (1, 2 or 5 times a power of ten) that is at least value,
-- for value > 1.
local function readableCeiling(value)
	local power = 1
	while power * 10 <= value do
		power = power * 10
	end
	for _, factor in ipairs({ 1, 2, 5 }) do
		if factor * power >= value then
			return factor * power
		end
	end
	return 10 * power
end

-- The axis of a bar chart over values.
--
-- Returns { min = 0, max, mid = max / 2 }. max is the largest value rounded up to a readable
-- step (1, 2, 5 x 10^n), and at least 1. With opts.ratio = true max is 1 whatever the
-- values. Entries that are not finite numbers (nil included, holes allowed) are ignored; with no
-- number at all the axis is { min = 0, max = 1, mid = 0.5 }.
function ChartData.Scale(values, opts)
	local max = 1
	local ratio = type(opts) == "table" and opts.ratio == true
	if not ratio and type(values) == "table" then
		local largest
		for _, value in pairs(values) do
			if isNumber(value) and (largest == nil or value > largest) then
				largest = value
			end
		end
		if largest ~= nil and largest > 1 then
			max = readableCeiling(largest)
		end
	end
	return { min = 0, max = max, mid = max / 2 }
end

-- The tooltip lines of one point of a line that is not a map row (the rolling winrate, a
-- running total): { title, "<name>: <value>" }. With ratio the value is a percentage
-- ("55.0%"); a value that is not a finite number reads "no data".
function ChartData.PointTooltip(title, name, value, ratio)
	local text
	if not isNumber(value) then
		text = "no data"
	elseif ratio then
		text = string.format("%.1f%%", value * 100)
	else
		text = exact(value)
	end
	return { tostring(title), tostring(name) .. ": " .. text }
end

-- Rank points (issue #114) ----------------------------------------------------------------

-- A rate as text: a whole number, or "-" when there is none.
local function rate(value)
	if not isNumber(value) then
		return "-"
	end
	return string.format("%d", math.floor(value + 0.5))
end

-- The tooltip lines of one Rank.ByMap row.
local function rankTooltip(row)
	-- points, perMatch and perHour cover the counted matches only: the capped ones are named
	-- next to the count, so the divisor is on screen.
	local counted = "Matches counted: " .. exact(count(row, "counted"))
	if count(row, "capped") > 0 then
		counted = counted .. " (" .. exact(count(row, "capped")) .. " at the week's cap left out)"
	end
	return {
		row.map,
		counted,
		"Rank points: " .. exact(count(row, "points")),
		"Per match: " .. rate(row.perMatch),
		"Per hour: " .. rate(row.perHour),
	}
end

-- One bar per Rank.ByMap row: the rank points per hour (nil, drawn as "no data", for a map
-- without a timed match), in the rows' order. Returns { { label, value, tooltip } }.
function ChartData.RankPerMap(rows)
	local bars = {}
	for _, row in ipairs(type(rows) == "table" and rows or {}) do
		if type(row) == "table" and type(row.map) == "string" then
			local value = isNumber(row.perHour) and row.perHour or nil
			bars[#bars + 1] = { label = row.map, value = value, tooltip = rankTooltip(row) }
		end
	end
	return bars
end

-- The tooltip lines of one Rank.ByMap row for the table (the same numbers as the bar).
ChartData.RankTooltip = rankTooltip

-- The line chart of the season total over Rank.Progress points: two series for Charts.Line,
-- the total ("Total rank points", accent) and the week's cap at each match ("Week's cap",
-- muted; nil where the match did not record it). dateOf(ts) = date("*t", ts) labels the
-- points "MM-DD"; without it they are numbered. A point's tooltip names the match's map,
-- the total, the points it gave and a level up.
function ChartData.RankProgress(progress, dateOf)
	local totals, caps = {}, {}
	for i, point in ipairs(type(progress) == "table" and progress or {}) do
		local label = tostring(i)
		if type(dateOf) == "function" then
			local ok, t = pcall(dateOf, point.at)
			if ok and type(t) == "table" and isNumber(t.month) and isNumber(t.day) then
				label = string.format("%02d-%02d", t.month, t.day)
			end
		end
		local title = label .. (type(point.map) == "string" and (" " .. point.map) or "")
		local tip = { title, "Total rank points: " .. exact(point.total) }
		if isNumber(point.points) then
			tip[#tip + 1] = "This match: +" .. exact(point.points)
		end
		if isNumber(point.level) then
			tip[#tip + 1] = "Rank " .. exact(point.level) .. (point.levelUp and " (rank up)" or "")
		end
		if isNumber(point.cap) then
			tip[#tip + 1] = "Week's cap: " .. exact(point.cap)
		end
		totals[i] = { x = i, y = point.total, tooltip = tip, label = label }
		caps[i] = {
			x = i,
			y = isNumber(point.cap) and point.cap or nil,
			tooltip = ChartData.PointTooltip(title, "Week's cap", point.cap),
		}
	end
	return {
		{ key = "rankTotal", color = "accent", points = totals },
		{ key = "rankCap", color = "muted", points = caps },
	}
end
