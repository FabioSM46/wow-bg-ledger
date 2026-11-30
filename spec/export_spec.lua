local helper = require("spec.helper")

-- A minimal JSON parser, for these specs only: it reads what Export writes back into Lua
-- values (objects and arrays as tables, null as the NULL sentinel) and fails on anything
-- that is not valid JSON, so a round trip also checks the syntax.
local NULL = setmetatable({}, {
	__tostring = function()
		return "null"
	end,
})

local function parseJson(text)
	local pos = 1

	local function fail(message)
		error(string.format("JSON parse error at %d: %s", pos, message), 0)
	end

	local function skip()
		pos = string.find(text, "[^ \t\r\n]", pos) or #text + 1
	end

	local value

	local function parseString()
		pos = pos + 1
		local parts = {}
		while true do
			local char = string.sub(text, pos, pos)
			if char == "" then
				fail("unterminated string")
			elseif char == '"' then
				pos = pos + 1
				return table.concat(parts)
			elseif char == "\\" then
				local escape = string.sub(text, pos + 1, pos + 1)
				local simple =
					{ ['"'] = '"', ["\\"] = "\\", ["/"] = "/", n = "\n", r = "\r", t = "\t", b = "\b", f = "\f" }
				if simple[escape] then
					parts[#parts + 1] = simple[escape]
					pos = pos + 2
				elseif escape == "u" then
					local hex = string.sub(text, pos + 2, pos + 5)
					if not string.find(hex, "^%x%x%x%x$") then
						fail("bad \\u escape")
					end
					local code = tonumber(hex, 16)
					if code > 127 then
						fail("non-ASCII \\u escape not supported by this test parser")
					end
					parts[#parts + 1] = string.char(code)
					pos = pos + 6
				else
					fail("bad escape")
				end
			elseif string.byte(char) < 32 then
				fail("raw control character in string")
			else
				parts[#parts + 1] = char
				pos = pos + 1
			end
		end
	end

	local function parseNumber()
		local s, e = string.find(text, "^-?%d+%.?%d*[eE]?[-+]?%d*", pos)
		if not s then
			fail("bad number")
		end
		local literal = string.sub(text, s, e)
		pos = e + 1
		return assert(tonumber(literal), "bad number literal"), literal
	end

	value = function()
		skip()
		local char = string.sub(text, pos, pos)
		if char == "{" then
			pos = pos + 1
			local object = {}
			skip()
			if string.sub(text, pos, pos) == "}" then
				pos = pos + 1
				return object
			end
			while true do
				skip()
				if string.sub(text, pos, pos) ~= '"' then
					fail("expected key")
				end
				local key = parseString()
				skip()
				if string.sub(text, pos, pos) ~= ":" then
					fail("expected colon")
				end
				pos = pos + 1
				object[key] = value()
				skip()
				local sep = string.sub(text, pos, pos)
				pos = pos + 1
				if sep == "}" then
					return object
				elseif sep ~= "," then
					fail("expected , or }")
				end
			end
		elseif char == "[" then
			pos = pos + 1
			local array = {}
			skip()
			if string.sub(text, pos, pos) == "]" then
				pos = pos + 1
				return array
			end
			while true do
				array[#array + 1] = value()
				skip()
				local sep = string.sub(text, pos, pos)
				pos = pos + 1
				if sep == "]" then
					return array
				elseif sep ~= "," then
					fail("expected , or ]")
				end
			end
		elseif char == '"' then
			return parseString()
		elseif string.sub(text, pos, pos + 3) == "true" then
			pos = pos + 4
			return true
		elseif string.sub(text, pos, pos + 4) == "false" then
			pos = pos + 5
			return false
		elseif string.sub(text, pos, pos + 3) == "null" then
			pos = pos + 4
			return NULL
		end
		return (parseNumber())
	end

	local result = value()
	skip()
	if pos <= #text then
		fail("trailing text")
	end
	return result
end

-- Splits a CSV text into rows of fields, per RFC 4180 (quoted fields may hold commas,
-- quotes doubled, CR and LF). For these specs only.
local function parseCsv(text)
	local rows, row, field = {}, {}, {}
	local pos, quoted = 1, false
	while pos <= #text do
		local char = string.sub(text, pos, pos)
		if quoted then
			if char == '"' then
				if string.sub(text, pos + 1, pos + 1) == '"' then
					field[#field + 1] = '"'
					pos = pos + 1
				else
					quoted = false
				end
			else
				field[#field + 1] = char
			end
		elseif char == '"' then
			quoted = true
		elseif char == "," then
			row[#row + 1] = table.concat(field)
			field = {}
		elseif char == "\n" then
			row[#row + 1] = table.concat(field)
			rows[#rows + 1] = row
			row, field = {}, {}
		else
			field[#field + 1] = char
		end
		pos = pos + 1
	end
	row[#row + 1] = table.concat(field)
	rows[#rows + 1] = row
	return rows
end

local function deepCopy(value)
	if type(value) ~= "table" then
		return value
	end
	local copy = {}
	for k, v in pairs(value) do
		copy[k] = deepCopy(v)
	end
	return copy
end

describe("Export", function()
	local ns, Export

	before_each(function()
		ns = helper.load({
			"Logic/Result.lua",
			"Logic/Stats.lua",
			"Logic/Reputation.lua",
			"Logic/Export.lua",
		})
		Export = ns.Export
	end)

	-- An override value that removes the field (pairs never sees a nil value).
	local NONE = {}

	-- A finished match record (Logic/Session.lua), with overrides.
	local function match(fields)
		local m = {
			map = "Warsong Gulch",
			faction = "Horde",
			startedAt = 1000,
			endedAt = 2200,
			duration = 1200,
			result = "win",
			winnerRaw = 0,
			honorBefore = 100,
			honorAfter = 160,
			score = { killingBlows = 3, honorableKills = 10, deaths = 2, honorGained = 40 },
			reputationBefore = { [889] = 3000 },
			reputation = { [889] = 35 },
		}
		for k, v in pairs(fields or {}) do
			if v == NONE then
				m[k] = nil
			else
				m[k] = v
			end
		end
		return m
	end

	-- A turn-in record (Logic/TurnIns.lua), with overrides.
	local function turnin(fields)
		local t = { at = 5000, questId = 8293, marks = { [20558] = 3 }, honor = 75, reputation = { [889] = 100 } }
		for k, v in pairs(fields or {}) do
			t[k] = v
		end
		return t
	end

	-- The CSV rows as tables keyed by column name.
	local function csvRecords(text)
		local rows = parseCsv(text)
		local header = table.remove(rows, 1)
		local records = {}
		for i, row in ipairs(rows) do
			assert.are.equal(#header, #row)
			local record = {}
			for c, name in ipairs(header) do
				record[name] = row[c]
			end
			records[i] = record
		end
		return records
	end

	local HEADER = "character,ended,map,faction,result,duration,honor,honor_scoreboard,honor_before,honor_after,"
		.. "killing_blows,honorable_kills,deaths,marks,reputation_faction,reputation_gain"

	describe("Csv", function()
		it("writes the header with the columns in order", function()
			assert.are.equal(HEADER, Export.Csv({}, {}, {}))
			assert.are.equal(HEADER, table.concat(Export.CSV_COLUMNS, ","))
		end)

		it("returns a header-only CSV for an empty or missing list", function()
			assert.are.equal(HEADER, Export.Csv({}))
			assert.are.equal(HEADER, Export.Csv(nil, nil, nil))
		end)

		it("writes one line per match, in the given order, separated by LF", function()
			local a = match({ map = "Arathi Basin", endedAt = 3000 })
			local b = match({ map = "Alterac Valley", endedAt = 1000 })
			local text = Export.Csv({ a, b }, { [a] = "Alpha-Realm", [b] = "Beta-Realm" })
			local lines = {}
			for line in string.gmatch(text, "[^\n]+") do
				lines[#lines + 1] = line
			end
			assert.are.equal(3, #lines)
			assert.is_nil(string.find(text, "\r"))
			assert.is_nil(string.find(text, "\n$"))
			assert.are.equal("Alpha-Realm,3000,Arathi Basin,Horde,win,1200,60,40,100,160,3,10,2,3,889,35", lines[2])
			assert.are.equal("Beta-Realm", parseCsv(lines[3])[1][1])
		end)

		it("fills every column of a full match", function()
			local m = match()
			local record = csvRecords(Export.Csv({ m }, { [m] = "Alpha-Realm" }))[1]
			assert.are.same({
				character = "Alpha-Realm",
				ended = "2200",
				map = "Warsong Gulch",
				faction = "Horde",
				result = "win",
				duration = "1200",
				honor = "60",
				honor_scoreboard = "40",
				honor_before = "100",
				honor_after = "160",
				killing_blows = "3",
				honorable_kills = "10",
				deaths = "2",
				marks = "3",
				reputation_faction = "889",
				reputation_gain = "35",
			}, record)
		end)

		it("formats ended with the injected formatter, from endedAt then startedAt", function()
			local seen = {}
			local function formatTime(at)
				seen[#seen + 1] = at
				return "T" .. at
			end
			local ended = match({ endedAt = 2200 })
			local open = match({ endedAt = NONE, startedAt = 900 })
			local records = csvRecords(Export.Csv({ ended, open }, {}, { formatTime = formatTime }))
			assert.are.equal("T2200", records[1].ended)
			assert.are.equal("T900", records[2].ended)
			assert.are.same({ 2200, 900 }, seen)
		end)

		it("quotes a formatted time that holds a comma", function()
			local m = match()
			local text = Export.Csv({ m }, {}, {
				formatTime = function()
					return "Jan 2, 2026"
				end,
			})
			assert.is_truthy(string.find(text, ',"Jan 2, 2026",', 1, true))
		end)

		it("leaves ended empty when the match has no time", function()
			local m = match({ endedAt = NONE, startedAt = NONE })
			local called = false
			local record = csvRecords(Export.Csv({ m }, {}, {
				formatTime = function()
					called = true
					return "x"
				end,
			}))[1]
			assert.are.equal("", record.ended)
			assert.is_false(called)
		end)

		it("writes the duration in whole seconds", function()
			local m = match({ duration = 1234.75 })
			assert.are.equal("1234", csvRecords(Export.Csv({ m }))[1].duration)
		end)

		it("uses Stats.MatchHonor for honor (D11) and the scoreboard value for honor_scoreboard", function()
			local currency = match()
			local scoreboardOnly = match({ honorBefore = NONE, honorAfter = NONE })
			local neither = match({ honorBefore = NONE, honorAfter = NONE, score = { killingBlows = 1 } })
			local dropped = match({ honorBefore = 500, honorAfter = 100 })
			local list = { currency, scoreboardOnly, neither, dropped }
			local records = csvRecords(Export.Csv(list))
			for i, m in ipairs(list) do
				local expected = ns.Stats.MatchHonor(m)
				assert.are.equal(expected == nil and "" or tostring(expected), records[i].honor)
			end
			assert.are.equal("60", records[1].honor)
			assert.are.equal("40", records[2].honor)
			assert.are.equal("", records[3].honor)
			assert.are.equal("", records[3].honor_scoreboard)
			assert.are.equal("40", records[4].honor)
			assert.are.equal("500", records[4].honor_before)
		end)

		it("writes the marks of the result under the given settings", function()
			local win, loss, left = match({ result = "win" }), match({ result = "loss" }), match({ result = "left" })
			local draw, odd = match({ result = "draw" }), match({ result = "unknown" })
			local list = { win, loss, left, draw, odd }

			local defaults = csvRecords(Export.Csv(list))
			assert.are.same({ "3", "1", "0", "1", "" }, {
				defaults[1].marks,
				defaults[2].marks,
				defaults[3].marks,
				defaults[4].marks,
				defaults[5].marks,
			})

			local custom = csvRecords(Export.Csv(list, {}, { marks = { win = 2, loss = 0, left = 0, draw = 5 } }))
			assert.are.same({ "2", "0", "0", "5", "" }, {
				custom[1].marks,
				custom[2].marks,
				custom[3].marks,
				custom[4].marks,
				custom[5].marks,
			})
		end)

		it("writes the battleground faction and its gain from match.reputation", function()
			local alliance = match({ faction = "Alliance", map = "Alterac Valley", reputation = { [730] = 120 } })
			local negative = match({ reputation = { [889] = -10 } })
			local single = match({ map = "Unknown Map", reputation = { [510] = 7 } })
			local absent = match({ reputation = NONE })
			local empty = match({ reputation = {} })
			local records = csvRecords(Export.Csv({ alliance, negative, single, absent, empty }))
			assert.are.equal("730", records[1].reputation_faction)
			assert.are.equal("120", records[1].reputation_gain)
			assert.are.equal("889", records[2].reputation_faction)
			assert.are.equal("-10", records[2].reputation_gain)
			assert.are.equal("510", records[3].reputation_faction)
			assert.are.equal("7", records[3].reputation_gain)
			for i = 4, 5 do
				assert.are.equal("", records[i].reputation_faction)
				assert.are.equal("", records[i].reputation_gain)
			end
		end)

		it("prefers the match's own battleground faction over a lower faction ID", function()
			-- Warsong Gulch as Horde is 889; the lowest key, 730, must not win.
			local mixed = match({ map = "Warsong Gulch", faction = "Horde", reputation = { [730] = 5, [889] = 35 } })
			local record = csvRecords(Export.Csv({ mixed }))[1]
			assert.are.equal("889", record.reputation_faction)
			assert.are.equal("35", record.reputation_gain)
		end)

		it("leaves the reputation columns empty rather than guess among several other factions", function()
			local unknownMap = match({ map = "Unknown Map", reputation = { [999] = 5, [510] = 7 } })
			local otherSide = match({ map = "Warsong Gulch", faction = "Horde", reputation = { [730] = 5, [890] = 9 } })
			local records = csvRecords(Export.Csv({ unknownMap, otherSide }))
			for i = 1, 2 do
				assert.are.equal("", records[i].reputation_faction)
				assert.are.equal("", records[i].reputation_gain)
			end
		end)

		it("writes a missing or non-numeric value as an empty field, never 0", function()
			local m = {
				map = "Warsong Gulch",
				result = "loss",
				duration = "long",
				honorBefore = 0 / 0,
				honorAfter = math.huge,
				score = { killingBlows = "3", deaths = 0 },
			}
			local record = csvRecords(Export.Csv({ m }))[1]
			assert.are.same({
				character = "",
				ended = "",
				map = "Warsong Gulch",
				faction = "",
				result = "loss",
				duration = "",
				honor = "",
				honor_scoreboard = "",
				honor_before = "",
				honor_after = "",
				killing_blows = "",
				honorable_kills = "",
				deaths = "0",
				marks = "1",
				reputation_faction = "",
				reputation_gain = "",
			}, record)
		end)

		it("writes integers without a decimal point and keeps fractions", function()
			local m = match({ honorBefore = 100.5, honorAfter = 1e12, duration = -0.0 })
			local record = csvRecords(Export.Csv({ m }))[1]
			assert.are.equal("100.5", record.honor_before)
			assert.are.equal("1000000000000", record.honor_after)
			assert.are.equal("0", record.duration)
		end)

		it("quotes a character key holding a comma or a quote, per RFC 4180", function()
			local a, b, c = match(), match(), match()
			local keyOf = { [a] = "Comma,Name-Realm", [b] = 'Quote"Name-Realm', [c] = "Line\nBreak\rName" }
			local text = Export.Csv({ a, b, c }, keyOf)
			assert.is_truthy(string.find(text, '\n"Comma,Name-Realm",', 1, true))
			assert.is_truthy(string.find(text, '\n"Quote""Name-Realm",', 1, true))
			assert.is_truthy(string.find(text, '\n"Line\nBreak\rName",', 1, true))
			local records = csvRecords(text)
			assert.are.equal("Comma,Name-Realm", records[1].character)
			assert.are.equal('Quote"Name-Realm', records[2].character)
			assert.are.equal("Line\nBreak\rName", records[3].character)
		end)

		it("leaves a plain field unquoted", function()
			local m = match({ map = "Warsong Gulch" })
			local text = Export.Csv({ m }, { [m] = "Plain-Realm" })
			assert.is_nil(string.find(text, '"', 1, true))
		end)

		it("skips an entry that is not a table", function()
			local m = match()
			local text = Export.Csv({ m, "junk", 5 })
			assert.are.equal(2, #parseCsv(text))
		end)

		it("does not modify its input", function()
			local a, b = match(), match({ result = "loss" })
			local list, keyOf = { a, b }, { [a] = "Alpha-Realm", [b] = "Beta-Realm" }
			local opts = { marks = { win = 2 } }
			local before = deepCopy({ list, opts })
			Export.Csv(list, keyOf, opts)
			assert.are.same(before, { list, opts })
			assert.are.equal("Alpha-Realm", keyOf[a])
		end)
	end)

	describe("EncodeJson", function()
		it("writes scalars", function()
			assert.are.equal("null", Export.EncodeJson(nil))
			assert.are.equal("true", Export.EncodeJson(true))
			assert.are.equal("false", Export.EncodeJson(false))
			assert.are.equal('"text"', Export.EncodeJson("text"))
		end)

		it("writes integers without a decimal point and floats with one", function()
			assert.are.equal("0", Export.EncodeJson(0))
			assert.are.equal("0", Export.EncodeJson(-0.0))
			assert.are.equal("42", Export.EncodeJson(42))
			assert.are.equal("-7", Export.EncodeJson(-7))
			assert.are.equal("1700000000", Export.EncodeJson(1700000000))
			assert.are.equal("10000000000000", Export.EncodeJson(1e13))
			assert.are.equal("0.5", Export.EncodeJson(0.5))
			assert.are.equal("-12.25", Export.EncodeJson(-12.25))
		end)

		it("writes NaN and infinities as null", function()
			assert.are.equal("null", Export.EncodeJson(0 / 0))
			assert.are.equal("null", Export.EncodeJson(math.huge))
			assert.are.equal("null", Export.EncodeJson(-math.huge))
			assert.are.equal("[1,null,null]", Export.EncodeJson({ 1, 0 / 0, math.huge }))
		end)

		it("escapes strings per RFC 8259", function()
			assert.are.equal('"a\\"b"', Export.EncodeJson('a"b'))
			assert.are.equal('"a\\\\b"', Export.EncodeJson("a\\b"))
			assert.are.equal('"\\u000a\\u000d\\u0009\\u0000\\u001f"', Export.EncodeJson("\n\r\t\0\31"))
			assert.are.equal('"/ é ~\127"', Export.EncodeJson("/ é ~\127"))
		end)

		it("round-trips every control character", function()
			local chars = {}
			for byte = 0, 31 do
				chars[#chars + 1] = string.char(byte)
			end
			local text = table.concat(chars) .. '"\\'
			assert.are.equal(text, parseJson(Export.EncodeJson(text)))
		end)

		it("writes dense 1..n tables as arrays and others as objects", function()
			assert.are.equal("[1,2,3]", Export.EncodeJson({ 1, 2, 3 }))
			assert.are.equal('{"1":1,"3":3}', Export.EncodeJson({ [1] = 1, [3] = 3 }))
			assert.are.equal('{"1":"a","x":"b"}', Export.EncodeJson({ "a", x = "b" }))
			assert.are.equal('{"730":5,"889":-2}', Export.EncodeJson({ [889] = -2, [730] = 5 }))
			assert.are.equal("{}", Export.EncodeJson({}))
		end)

		it("emits object keys in sorted order", function()
			assert.are.equal('{"a":1,"b":2,"c":3,"d":4}', Export.EncodeJson({ d = 4, b = 2, a = 1, c = 3 }))
		end)

		it("writes nested tables", function()
			local value = { name = "x", list = { { a = 1 }, { 2, 3 } }, nested = { deep = { deeper = true } } }
			assert.are.equal(
				'{"list":[{"a":1},[2,3]],"name":"x","nested":{"deep":{"deeper":true}}}',
				Export.EncodeJson(value)
			)
		end)

		it("leaves out values and keys JSON cannot hold, and breaks cycles", function()
			assert.are.equal('{"a":1}', Export.EncodeJson({ a = 1, f = print, [true] = 2 }))
			local cyclic = { name = "loop" }
			cyclic.self = cyclic
			assert.are.equal('{"name":"loop","self":null}', Export.EncodeJson(cyclic))
		end)
	end)

	describe("Json", function()
		local OPTS = { schemaVersion = 7, now = 1700000000 }

		it("returns a valid document with no character for empty input", function()
			local text = Export.Json({}, {}, {}, {}, OPTS)
			assert.are.equal('{"addon":"BGLedger","characters":{},"exportedAt":1700000000,"schemaVersion":7}', text)
			assert.are.equal(
				'{"addon":"BGLedger","characters":{},"exportedAt":null,"schemaVersion":null}',
				Export.Json()
			)
			local parsed = parseJson(text)
			assert.are.equal("BGLedger", parsed.addon)
			assert.are.same({}, parsed.characters)
		end)

		it("writes the exact document for one match and one turn-in", function()
			local m = {
				map = "Warsong Gulch",
				faction = "Horde",
				startedAt = 1000,
				endedAt = 2200,
				duration = 1200,
				result = "win",
				honorBefore = 100,
				honorAfter = 160,
				score = { killingBlows = 3, honorableKills = 10, deaths = 2, honorGained = 40 },
				reputationBefore = { [889] = 3000 },
				reputation = { [889] = 35 },
			}
			local t = { at = 5000, questId = 8293, marks = { [20558] = 3 }, honor = 75, reputation = { [889] = 100 } }
			local text = Export.Json({ m }, { [m] = "Alpha-Realm" }, { t }, { [t] = "Alpha-Realm" }, OPTS)
			assert.are.equal(
				'{"addon":"BGLedger","characters":{"Alpha-Realm":{"matches":[{'
					.. '"duration":1200,"endedAt":2200,"faction":"Horde","honorAfter":160,"honorBefore":100,'
					.. '"map":"Warsong Gulch","reputation":{"889":35},"reputationBefore":{"889":3000},'
					.. '"result":"win","score":{"deaths":2,"honorGained":40,"honorableKills":10,"killingBlows":3},'
					.. '"startedAt":1000}],"turnins":[{"at":5000,"honor":75,"marks":{"20558":3},'
					.. '"questId":8293,"reputation":{"889":100}}]}},"exportedAt":1700000000,"schemaVersion":7}',
				text
			)
		end)

		it("groups records by character key, in the given order, with both lists always present", function()
			local a1, a2, b1 = match({ endedAt = 1 }), match({ endedAt = 2 }), match({ endedAt = 3 })
			local t1 = turnin({ at = 9 })
			local keyOf = { [a1] = "Alpha-Realm", [a2] = "Alpha-Realm", [b1] = "Beta-Realm" }
			local parsed = parseJson(Export.Json({ a2, b1, a1 }, keyOf, { t1 }, { [t1] = "Gamma-Realm" }, OPTS))
			local chars = parsed.characters
			assert.are.equal(2, #chars["Alpha-Realm"].matches)
			assert.are.equal(2, chars["Alpha-Realm"].matches[1].endedAt)
			assert.are.equal(1, chars["Alpha-Realm"].matches[2].endedAt)
			assert.are.same({}, chars["Alpha-Realm"].turnins)
			assert.are.equal(3, chars["Beta-Realm"].matches[1].endedAt)
			assert.are.same({}, chars["Gamma-Realm"].matches)
			assert.are.equal(9, chars["Gamma-Realm"].turnins[1].at)
		end)

		it("writes empty lists as arrays", function()
			local t = turnin()
			local text = Export.Json({}, {}, { t }, { [t] = "Alpha-Realm" }, OPTS)
			assert.is_truthy(string.find(text, '"matches":[]', 1, true))
		end)

		it("leaves out a record without a character key", function()
			local a, b = match(), match()
			local parsed = parseJson(Export.Json({ a, b, "junk" }, { [a] = "Alpha-Realm", [b] = "" }, nil, nil, OPTS))
			assert.are.same(
				{ "Alpha-Realm" },
				(function()
					local keys = {}
					for key in pairs(parsed.characters) do
						keys[#keys + 1] = key
					end
					return keys
				end)()
			)
			assert.are.equal(1, #parsed.characters["Alpha-Realm"].matches)
		end)

		it("carries the raw stored fields, not derived values", function()
			local m = match({ extra = "kept" })
			local parsed = parseJson(Export.Json({ m }, { [m] = "Alpha-Realm" }, {}, {}, OPTS))
			local record = parsed.characters["Alpha-Realm"].matches[1]
			assert.are.equal("kept", record.extra)
			assert.are.equal(0, record.winnerRaw)
			assert.is_nil(record.marks)
			assert.is_nil(record.honor)
		end)

		it("writes integer-keyed tables as objects with string keys, even when keys are 1..n", function()
			local m = match({ reputation = { [1] = 5 }, reputationBefore = {} })
			local t = turnin({ marks = { 2, 3 }, reputation = {} })
			local text = Export.Json({ m }, { [m] = "Alpha-Realm" }, { t }, { [t] = "Alpha-Realm" }, OPTS)
			assert.is_truthy(string.find(text, '"reputation":{"1":5}', 1, true))
			assert.is_truthy(string.find(text, '"reputationBefore":{}', 1, true))
			assert.is_truthy(string.find(text, '"marks":{"1":2,"2":3}', 1, true))
			assert.is_truthy(string.find(text, '"reputation":{}', 1, true))
		end)

		it("round-trips through a parser, with escaped keys and values", function()
			local m = match({ map = 'Gulch "quoted"\n\\', duration = 1200.5, honorBefore = 0 / 0 })
			local key = 'Odd,"Key"\tRealm'
			local parsed = parseJson(Export.Json({ m }, { [m] = key }, {}, {}, OPTS))
			assert.are.equal(7, parsed.schemaVersion)
			assert.are.equal(1700000000, parsed.exportedAt)
			local record = parsed.characters[key].matches[1]
			assert.are.equal('Gulch "quoted"\n\\', record.map)
			assert.are.equal(1200.5, record.duration)
			assert.are.equal(NULL, record.honorBefore)
			assert.are.equal(35, record.reputation["889"])
			assert.are.equal(3000, record.reputationBefore["889"])
			assert.are.same({ killingBlows = 3, honorableKills = 10, deaths = 2, honorGained = 40 }, record.score)
		end)

		it("is deterministic", function()
			local a, b = match(), match({ map = "Arathi Basin" })
			local keyOf = { [a] = "Beta-Realm", [b] = "Alpha-Realm" }
			local first = Export.Json({ a, b }, keyOf, {}, {}, OPTS)
			for _ = 1, 5 do
				assert.are.equal(first, Export.Json({ a, b }, keyOf, {}, {}, OPTS))
			end
			assert.is_truthy(string.find(first, '"characters":{"Alpha-Realm":', 1, true))
		end)

		it("does not modify its input", function()
			local m, t = match(), turnin()
			local matches, turnins = { m }, { t }
			local keyOf, turninKeyOf = { [m] = "Alpha-Realm" }, { [t] = "Alpha-Realm" }
			local opts = { schemaVersion = 7, now = 1 }
			local before = deepCopy({ matches, turnins, opts })
			Export.Json(matches, keyOf, turnins, turninKeyOf, opts)
			assert.are.same(before, { matches, turnins, opts })
			assert.is_nil(getmetatable(m.reputation))
			assert.are.equal("Alpha-Realm", keyOf[m])
			assert.are.equal("Alpha-Realm", turninKeyOf[t])
		end)
	end)
end)
