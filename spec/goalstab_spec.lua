local helper = require("spec.helper")

-- Views/GoalsTab.lua: the pure Data, Faction and cycle helpers against Logic/Projection.lua
-- and Logic/Schema.lua, then the tab in the window against a stubbed game.
describe("GoalsTab", function()
	local FILES = {
		"Core.lua",
		"Logic/Result.lua",
		"Logic/Stats.lua",
		"Logic/Trends.lua",
		"Logic/Records.lua",
		"Logic/Form.lua",
		"Logic/TurnInStats.lua",
		"Logic/Rank.lua",
		"Logic/Projection.lua",
		"Logic/Query.lua",
		"Logic/ChartData.lua",
		"Logic/Scoreboard.lua",
		"Logic/Reputation.lua",
		"Logic/Session.lua",
		"Logic/MinimapPosition.lua",
		"Logic/Schema.lua",
		"Logic/Account.lua",
		"Game/Slash.lua",
		"Game/Debug.lua",
		"Game/Tracker.lua",
		"Game/Goals.lua",
		"Views/Colors.lua",
		"Views/Widgets.lua",
		"Views/Menu.lua",
		"Views/Window.lua",
		"Views/Charts.lua",
		"Views/Filters.lua",
		"Views/GoalsTab.lua",
	}
	local API = { "C_CurrencyInfo", "C_Reputation", "GetRealmName", "UnitFactionGroup", "UnitName", "time", "date" }
	local KEY = "Tester-Realm"
	local OTHER = "Second-Realm"
	local DAY = 86400
	-- 2026-11-30 12:00 UTC.
	local NOW = 1796040000
	local NAMES = { [730] = "Stormpike Guard", [890] = "Silverwing Sentinels", [509] = "The League of Arathor" }
	local game, ns, GoalsTab, Projection
	-- What the stubbed game reports; each test may change it before opening the window.
	local reported

	local function dateOf(ts)
		return os.date("!*t", ts)
	end

	-- A finished Alterac Valley match that gave honor and Stormpike Guard reputation.
	local function match(daysAgo, honor, reputation)
		local endedAt = NOW - daysAgo * DAY
		return {
			map = "Alterac Valley",
			faction = "Alliance",
			startedAt = endedAt - 1200,
			endedAt = endedAt,
			duration = 1200,
			result = "win",
			score = { honorGained = honor or 300 },
			reputation = { [730] = reputation or 50 },
		}
	end

	-- Five matches in the last five days: 300 honor and 50 reputation each, 20 minutes each.
	local function fixture()
		local matches = {}
		for d = 5, 1, -1 do
			matches[#matches + 1] = match(d)
		end
		return matches
	end

	local function goals(fields)
		local out = { honorTarget = 25000, standing = "exalted" }
		for key, value in pairs(fields or {}) do
			out[key] = value
		end
		return out
	end

	local function revered()
		return { id = 730, name = "Stormpike Guard", reaction = 7, value = 30000, min = 21000, max = 42000 }
	end

	local function input(fields)
		local out = {
			matches = fixture(),
			now = NOW,
			dateOf = dateOf,
			goals = goals(),
			honor = 15000,
			factionId = 730,
			reputation = revered(),
			scope = "character",
		}
		for key, value in pairs(fields or {}) do
			out[key] = value
		end
		return out
	end

	-- { label = text } of a block's rows.
	local function rows(block)
		local out = {}
		for _, row in ipairs(block.rows) do
			out[row.label] = row.text
		end
		return out
	end

	before_each(function()
		reported = { honor = 15000, max = 25000, side = "Alliance", reputation = { [730] = revered() } }
		game = helper.stubGame()
		game.setGlobal("UnitName", function()
			return "Tester"
		end)
		game.setGlobal("GetRealmName", function()
			return "Realm"
		end)
		game.setGlobal("UnitFactionGroup", function()
			return reported.side
		end)
		game.setGlobal("time", function()
			return NOW
		end)
		game.setGlobal("date", function(_, ts)
			return os.date("!*t", ts)
		end)
		game.setGlobal("C_CurrencyInfo", {
			GetCurrencyInfo = function(id)
				if id == 1792 and reported.honor ~= nil then
					return { name = "Honor", quantity = reported.honor, maxQuantity = reported.max }
				end
				return nil
			end,
		})
		game.setGlobal("C_Reputation", {
			GetFactionDataByID = function(id)
				local r = reported.reputation[id]
				if r == nil then
					return nil
				end
				return {
					name = r.name,
					reaction = r.reaction,
					currentStanding = r.value,
					currentReactionThreshold = r.min,
					nextReactionThreshold = r.max,
				}
			end,
		})
	end)

	after_each(function()
		for _, name in ipairs(API) do
			game.setGlobal(name, nil)
		end
		game.restore()
	end)

	local function start(db)
		game.setGlobal("BGLedgerDB", db)
		ns = helper.load(FILES)
		GoalsTab, Projection = ns.GoalsTab, ns.Projection
		game.fire("ADDON_LOADED", "BGLedger")
	end

	describe("load order", function()
		it("comes after every file it asserts on in BGLedger.toc", function()
			local position = {}
			local index = 0
			for entry in io.lines("BGLedger.toc") do
				if entry ~= "" and not entry:find("^#") then
					index = index + 1
					position[(entry:gsub("\\", "/"))] = index
				end
			end
			local own = assert(position["Views/GoalsTab.lua"])
			for _, dependency in ipairs({
				"Logic/Projection.lua",
				"Logic/Reputation.lua",
				"Logic/Schema.lua",
				"Logic/Account.lua",
				"Game/Tracker.lua",
				"Views/Window.lua",
				"Views/Filters.lua",
			}) do
				assert.is_true((position[dependency] or math.huge) < own, dependency)
			end
		end)
	end)

	describe("Data", function()
		before_each(function()
			start(nil)
		end)

		it("shows the honor block from Projection: pace, remaining and the estimate", function()
			local data = GoalsTab.Data(input())
			local honor = data.honor
			assert.are.equal("Honor", honor.title)
			local pace = Projection.HonorPace(fixture(), { kind = "lastN", n = 20 })
			local rate = Projection.MatchesPerDay(fixture(), NOW, 7)
			local estimate = Projection.Estimate(10000, pace, rate.perDay, NOW)
			assert.are.same({
				["Current (this character)"] = "15000",
				Target = "25000",
				Remaining = "10000",
				["Per match"] = "300",
				["Per hour"] = "900",
				["Matches left"] = tostring(estimate.matches),
				["Hours left"] = string.format("%.1f", estimate.hours),
				["Matches a day"] = string.format("%.1f", rate.perDay),
				["Estimated date"] = os.date("!%Y-%m-%d", estimate.date),
			}, rows(honor))
			assert.are.equal("34", rows(honor)["Matches left"])
			assert.are.equal(0.6, honor.bar)
			assert.is_nil(honor.message)
			assert.are.same({ "Based on the last 20 matches (5 with honor).", "Pace of this character." }, honor.notes)
		end)

		it("shows the reputation block: standing, range, next standing, Exalted and the estimate", function()
			local data = GoalsTab.Data(input())
			local reputation = data.reputation
			assert.are.equal("Reputation: Stormpike Guard", reputation.title)
			local r = rows(reputation)
			assert.are.equal("Revered", r["Standing (this character)"])
			assert.are.equal("9000 / 21000", r["In standing"])
			assert.are.equal("12000", r["To Exalted"])
			assert.are.equal("50.0", r["Per match"])
			assert.are.equal("240", r["Matches left"])
			assert.is_nil(r["Hours left"])
			assert.is_nil(r["To goal (Exalted)"])
			assert.are.equal(9000 / 21000, reputation.bar)
			assert.are.same(
				{ "Based on the last 20 matches (5 with this reputation).", "Pace of this character." },
				reputation.notes
			)
		end)

		it("names the next standing and the goal standing when it is not Exalted", function()
			local reading = { id = 730, name = "Stormpike Guard", reaction = 6, value = 15000, min = 9000, max = 21000 }
			local data = GoalsTab.Data(input({ reputation = reading, goals = goals({ standing = "revered" }) }))
			local r = rows(data.reputation)
			assert.are.equal("Honored", r["Standing (this character)"])
			assert.are.equal("6000", r["To Revered"])
			assert.are.equal("27000", r["To Exalted"])
			assert.are.equal("6000", r["To goal (Revered)"])
			assert.are.equal("120", r["Matches left"])
		end)

		it("says so instead of a number when there are not enough matches", function()
			local data = GoalsTab.Data(input({ matches = { match(2), match(1) } }))
			assert.are.equal("Not enough data for a pace: 2 of 3 matches with honor.", data.honor.message)
			assert.is_nil(rows(data.honor)["Per match"])
			assert.is_nil(rows(data.honor)["Estimated date"])
			assert.are.equal("Remaining", data.honor.rows[3].label)
			assert.are.equal(
				"Not enough data for a pace: 2 of 3 matches with this reputation.",
				data.reputation.message
			)
			assert.is_nil(rows(data.reputation)["Per match"])
		end)

		it("gives no date without enough matches in the last 7 days, and says why", function()
			local matches = { match(30), match(20), match(10) }
			local data = GoalsTab.Data(input({ matches = matches }))
			local r = rows(data.honor)
			assert.are.equal("300", r["Per match"])
			assert.are.equal("34", r["Matches left"])
			assert.is_nil(r["Matches a day"])
			assert.are.equal("needs 3 matches in 7 days", r["Estimated date"])
		end)

		it("says the date is unavailable, not that matches are missing, when the calendar fails", function()
			local data = GoalsTab.Data(input({
				dateOf = function()
					error("no calendar")
				end,
			}))
			assert.are.equal("date unavailable", rows(data.honor)["Estimated date"])
			assert.are.equal("34", rows(data.honor)["Matches left"])
			assert.are.equal("date unavailable", rows(data.reputation)["Estimated date"])
		end)

		it("shows its sentence when a pace comes back without a basis", function()
			local HonorPace, ReputationPace = Projection.HonorPace, Projection.ReputationPace
			Projection.HonorPace = function()
				return {}
			end
			Projection.ReputationPace = function()
				return {}
			end
			local ok, data = pcall(GoalsTab.Data, input())
			Projection.HonorPace, Projection.ReputationPace = HonorPace, ReputationPace
			assert.is_true(ok, tostring(data))
			assert.are.equal("Not enough data for a pace: 0 of 3 matches with honor.", data.honor.message)
			assert.are.equal(
				"Not enough data for a pace: 0 of 3 matches with this reputation.",
				data.reputation.message
			)
			assert.are.same({ "Pace of this character." }, data.honor.notes)
		end)

		it("says when the honor is unknown, the target reached or no honor is gained", function()
			local unknown = input()
			unknown.honor = nil
			local data = GoalsTab.Data(unknown)
			assert.are.equal("The game reports no honor value yet.", data.honor.message)
			assert.is_nil(data.honor.bar)
			data = GoalsTab.Data(input({ honor = 25000 }))
			assert.are.equal("Target reached.", data.honor.message)
			assert.are.equal(1, data.honor.bar)
			local flat = { match(3, 0), match(2, 0), match(1, 0) }
			data = GoalsTab.Data(input({ matches = flat }))
			assert.are.equal("No honor gained per match: no estimate.", data.honor.message)
		end)

		it("handles Exalted, an unseen faction and no faction", function()
			local exalted = { id = 730, name = "Stormpike Guard", reaction = 8, value = 42999 }
			local data = GoalsTab.Data(input({ reputation = exalted }))
			assert.are.equal("Exalted", rows(data.reputation)["Standing (this character)"])
			assert.are.equal("Goal reached: Exalted.", data.reputation.message)
			assert.are.equal(1, data.reputation.bar)

			local unseen = input()
			unseen.reputation = nil
			data = GoalsTab.Data(unseen)
			assert.are.equal("This character cannot see this faction.", data.reputation.message)
			assert.are.equal("Reputation: faction 730", data.reputation.title)

			unseen.factionId = nil
			data = GoalsTab.Data(unseen)
			assert.are.equal("No battleground faction for this character.", data.reputation.message)
		end)

		it("marks the automatic faction in the title", function()
			local data = GoalsTab.Data(input({ automatic = true }))
			assert.are.equal("Reputation: Stormpike Guard (automatic)", data.reputation.title)
		end)

		it("takes the paces from the matches it is given and names the scope", function()
			local account = fixture()
			for d = 4, 1, -1 do
				account[#account + 1] = match(d + 0.5, 100, 10)
			end
			local data = GoalsTab.Data(input({ matches = account, scope = "account" }))
			local pace = Projection.HonorPace(account, { kind = "lastN", n = 20 })
			assert.are.equal(string.format("%d", math.floor(pace.perMatch + 0.5)), rows(data.honor)["Per match"])
			assert.are.equal("Pace of every character of the account.", data.honor.notes[2])
			assert.are.equal("Based on the last 20 matches (9 with honor).", data.honor.notes[1])
			-- The current honor is the one given, whatever the scope.
			assert.are.equal("15000", rows(data.honor)["Current (this character)"])
		end)

		it("counts the scope's turn-ins in the paces and names them in the basis line", function()
			local turnins = {
				{ at = NOW - 2 * DAY, questId = 9100, honor = 600, reputation = { [730] = 100, [890] = 900 } },
				{ at = NOW - 1 * DAY, questId = 9100, honor = 900 },
				-- Before the oldest match: outside the window.
				{ at = NOW - 9 * DAY, questId = 9100, honor = 5000, reputation = { [730] = 5000 } },
			}
			local data = GoalsTab.Data(input({ turnins = turnins }))
			-- 1500 match honor + 1500 turn-in honor over 5 matches.
			assert.are.equal("600", rows(data.honor)["Per match"])
			assert.are.equal("17", rows(data.honor)["Matches left"])
			assert.are.equal("Based on the last 20 matches (5 with honor) + 2 turn-ins.", data.honor.notes[1])
			-- 250 match reputation + 100 turn-in reputation over 5 matches.
			assert.are.equal("70.0", rows(data.reputation)["Per match"])
			assert.are.equal(
				"Based on the last 20 matches (5 with this reputation) + 1 turn-in.",
				data.reputation.notes[1]
			)

			-- No turn-in in the window: the lines are those without turn-ins.
			local none = GoalsTab.Data(input({ turnins = { turnins[3] } }))
			assert.are.same(GoalsTab.Data(input()), none)
			assert.are.equal("Based on the last 20 matches (5 with honor).", none.honor.notes[1])
		end)

		it("does not modify the matches or the goals", function()
			local value = input()
			local before = helper.copy(value.matches)
			local goalsBefore = helper.copy(value.goals)
			GoalsTab.Data(value)
			assert.are.same(before, value.matches)
			assert.are.same(goalsBefore, value.goals)
		end)
	end)

	describe("Faction and choices", function()
		before_each(function()
			start(nil)
		end)

		it("uses the faction set, else the automatic one of the character", function()
			assert.are.same({ 890, false }, { GoalsTab.Faction(goals({ faction = 890 }), {}, "Alliance") })
			assert.are.same({ 730, true }, { GoalsTab.Faction(goals(), {}, "Alliance") })
			local wsg = { { map = "Warsong Gulch", reputation = { [890] = 40 } } }
			assert.are.same({ 890, true }, { GoalsTab.Faction(goals(), wsg, "Alliance") })
			assert.are.same({ nil, true }, { GoalsTab.Faction(goals(), {}, nil) })
		end)

		it("offers automatic and the battleground factions the character can see", function()
			local options = GoalsTab.FactionOptions(function(id)
				return NAMES[id] ~= nil
			end)
			assert.are.same({ "auto", 730, 890, 509 }, options)
			assert.are.same({ "auto" }, GoalsTab.FactionOptions(nil))
		end)

		it("offers the honor presets the cap allows, and the current target when it is none", function()
			assert.are.same({ 25000, 15000, 10000 }, GoalsTab.HonorOptions(25000, 75000))
			assert.are.same({ 25000, 15000, 10000 }, GoalsTab.HonorOptions(15000, nil))
			-- A target set with /bgl goal honor is listed too, in its place.
			assert.are.same({ 25000, 15000, 12345, 10000 }, GoalsTab.HonorOptions(12345, 75000))
			-- The presets above the cap are left out; below every preset, the cap is the choice.
			assert.are.same({ 10000 }, GoalsTab.HonorOptions(10000, 12000))
			assert.are.same({ 5000 }, GoalsTab.HonorOptions(5000, 5000))
			assert.are.same({ 5000, 4000 }, GoalsTab.HonorOptions(4000, 5000.5))
			assert.are.same({ 25000, 15000, 10000 }, GoalsTab.HonorOptions(nil, nil))
		end)

		it("lists the honor targets with the current one checked", function()
			assert.are.same({
				{ value = 25000, text = "25000", checked = false },
				{ value = 15000, text = "15000", checked = true },
				{ value = 10000, text = "10000", checked = false },
			}, GoalsTab.HonorItems(15000, 75000))
		end)

		it("lists the factions by name, automatic first, the current one checked", function()
			local function nameOf(id)
				return id == 730 and "Storm|pike" or nil
			end
			assert.are.same({
				{ value = "auto", text = "Automatic", checked = true },
				{ value = 730, text = "Storm||pike", checked = false },
				{ value = 890, text = "faction 890", checked = false },
			}, GoalsTab.FactionItems({ "auto", 730, 890 }, nil, nameOf))
			local items = GoalsTab.FactionItems({ "auto", 730 }, 730, nameOf)
			assert.is_false(items[1].checked)
			assert.is_true(items[2].checked)
			assert.are.same(
				{ { value = "auto", text = "Automatic", checked = true } },
				GoalsTab.FactionItems(nil, nil, nil)
			)
		end)

		it("writes the honor target through the goal settings, capped like /bgl goal", function()
			local db = {}
			assert.are.equal(15000, GoalsTab.SetHonor(db, 15000, 25000))
			assert.are.equal(15000, db.settings.goals.honorTarget)
			assert.are.equal(12000, GoalsTab.SetHonor(db, 25000, 12000))
			-- Not a number: the target stays.
			assert.are.equal(12000, GoalsTab.SetHonor(db, "many", 12000))
			assert.is_nil(GoalsTab.SetHonor(nil, 15000))
		end)

		it("writes the faction through the goal settings, back to automatic", function()
			local db = {}
			assert.are.equal(730, GoalsTab.SetFaction(db, 730))
			assert.are.equal(730, db.settings.goals.faction)
			assert.are.equal("auto", GoalsTab.SetFaction(db, "auto"))
			assert.is_nil(db.settings.goals.faction)
			assert.is_nil(GoalsTab.SetFaction(nil, 730))
		end)

		it("names each panel, its choice and the percentage of its bar", function()
			local data = GoalsTab.Data(input())
			assert.are.equal("Honor", data.honor.heading)
			assert.are.equal("Target: 25000", data.honor.choice)
			assert.are.equal("60%", data.honor.barText)
			assert.are.equal("Reputation", data.reputation.heading)
			assert.are.equal("Stormpike Guard", data.reputation.choice)
			assert.are.equal("43%", data.reputation.barText)
			data = GoalsTab.Data(input({ automatic = true, honor = false }))
			assert.are.equal("Stormpike Guard (automatic)", data.reputation.choice)
			assert.is_nil(data.honor.barText)
		end)
	end)

	describe("tab", function()
		local function visible(widget, out)
			out = out or {}
			for _, region in ipairs(widget.regions or {}) do
				if region.kind == "FontString" and region.text ~= nil and region.text ~= "" and region:IsVisible() then
					out[#out + 1] = region.text
				end
			end
			for _, child in ipairs(widget.children or {}) do
				visible(child, out)
			end
			return out
		end

		local function shown()
			return table.concat(visible(game.global("UIParent")), "\n")
		end

		local function button(prefix)
			for _, frame in ipairs(game.frames) do
				if
					frame.kind == "Button"
					and frame.label ~= nil
					and type(frame.label.text) == "string"
					and frame.label.text:sub(1, #prefix) == prefix
					and frame:IsVisible()
				then
					return frame
				end
			end
			return nil
		end

		local function store(matches, other)
			local chars = { [KEY] = { matches = matches } }
			if other ~= nil then
				chars[OTHER] = { matches = other }
			end
			return { schemaVersion = 6, chars = chars }
		end

		local function open(db)
			start(db)
			ns.Window.Show()
			ns.Window.Select("goals")
		end

		-- Opens a dropdown and clicks the line of its list that reads text.
		local function pick(dropdown, text)
			dropdown.scripts.OnClick(dropdown, "LeftButton")
			for _, frame in ipairs(game.frames) do
				if frame.kind == "Button" and frame.mark ~= nil and frame:IsVisible() and frame.label.text == text then
					frame.scripts.OnClick(frame, "LeftButton")
					return
				end
			end
			error("no choice " .. text)
		end

		it("registers the goals tab with the honor and reputation blocks", function()
			open(store(fixture()))
			local text = shown()
			assert.truthy(text:find("Target: 25000", 1, true))
			assert.truthy(text:find("Stormpike Guard (automatic)", 1, true))
			assert.truthy(text:find("Current (this character)", 1, true))
			assert.truthy(text:find("Reputation", 1, true))
			assert.truthy(text:find("60%", 1, true))
			-- The filter bar says it does not apply instead of offering filters.
			assert.truthy(text:find(ns.Filters.NOTE, 1, true))
			assert.falsy(text:find("Map: All", 1, true))
			assert.truthy(text:find("9000 / 21000", 1, true))
			assert.truthy(text:find("Based on the last 20 matches (5 with honor).", 1, true))
			assert.truthy(text:find("Pace of this character.", 1, true))
			assert.are.same({}, game.errors)
		end)

		it("draws a progress bar as wide as the progress", function()
			open(store(fixture()))
			local width = ns.Window.ContentSize()
			local half = math.floor((width - GoalsTab.GAP) / 2)
			-- The panel less its insets and the room of the percentage.
			local filled = math.floor((half - 2 * GoalsTab.INSET - 44) * 0.6 + 0.5)
			local found = false
			for _, frame in ipairs(game.frames) do
				for _, region in ipairs(frame.regions or {}) do
					if region.kind == "Texture" and region.width == filled and region:IsVisible() then
						found = true
					end
				end
			end
			assert.is_true(found)
		end)

		it("writes the honor preset and the faction through the goal settings", function()
			local db = store(fixture())
			open(db)
			local honor = button("Target:")
			pick(honor, "15000")
			assert.are.equal(15000, db.settings.goals.honorTarget)
			assert.truthy(shown():find("Target: 15000", 1, true))
			assert.is_false(ns.Menu.IsOpen())
			pick(honor, "25000")
			assert.are.equal(25000, db.settings.goals.honorTarget)

			-- Only Stormpike Guard is visible to this character: automatic, then it.
			local faction = button("Stormpike Guard (automatic)")
			pick(faction, "Stormpike Guard")
			assert.are.equal(730, db.settings.goals.faction)
			assert.are.equal("Stormpike Guard", faction.label.text)
			pick(faction, "Automatic")
			assert.is_nil(db.settings.goals.faction)
			assert.are.equal("Stormpike Guard (automatic)", faction.label.text)
			assert.are.same({}, game.errors)
		end)

		it("follows the scope for the paces only", function()
			local other = {}
			for d = 4, 1, -1 do
				other[#other + 1] = match(d + 0.5, 100, 10)
			end
			open(store(fixture(), other))
			ns.Window.SetScope("account")
			local text = shown()
			assert.truthy(text:find("Based on the last 20 matches (9 with honor).", 1, true))
			assert.truthy(text:find("Pace of every character of the account.", 1, true))
			assert.truthy(text:find("15000", 1, true))
			assert.are.same({}, game.errors)
		end)

		it("counts the scope's turn-ins in the paces", function()
			local db = store(fixture())
			db.chars[KEY].turnins = { { at = NOW - DAY, questId = 9100, honor = 1500 } }
			open(db)
			local text = shown()
			assert.truthy(text:find("Based on the last 20 matches (5 with honor) + 1 turn-in.", 1, true))
			assert.truthy(text:find("Based on the last 20 matches (5 with this reputation).", 1, true))
			assert.are.same({}, game.errors)
		end)

		it("ignores the filter bar", function()
			open(store(fixture()))
			ns.Window.SetMatchFilter(function()
				return {}
			end)
			local text = shown()
			assert.falsy(text:find(ns.Window.NO_MATCH, 1, true))
			assert.truthy(text:find("5 with honor", 1, true))
			assert.are.same({}, game.errors)
		end)

		it("says so when the game reports nothing", function()
			reported.honor = nil
			reported.reputation = {}
			open(store(fixture()))
			local text = shown()
			assert.truthy(text:find("The game reports no honor value yet.", 1, true))
			assert.truthy(text:find("This character cannot see this faction.", 1, true))
			assert.are.same({}, game.errors)
		end)

		it("hides the parts of an earlier build when the tab registers again", function()
			open(store(fixture()))
			local before = shown()
			ns.Window.RegisterTab("goals", GoalsTab.Build, GoalsTab.Refresh, { ownMatches = true, filters = false })
			assert.are.equal(before, shown())
			assert.are.same({}, game.errors)
		end)

		it("fits the two panels and the longest one's lines in the content frame", function()
			start(nil)
			local width, height = ns.Window.ContentSize()
			local tab = GoalsTab
			assert.is_true(tab.PANEL_HEIGHT <= height)
			-- The title row, the bar, ten rows, a two-line message and two notes.
			local used = tab.INSET
				+ tab.BUTTON_HEIGHT
				+ tab.GAP
				+ tab.BAR_HEIGHT
				+ tab.GAP
				+ 10 * tab.LINE_HEIGHT
				+ tab.GAP
				+ 2 * tab.LINE_HEIGHT
				+ 2 * tab.NOTE_HEIGHT
				+ tab.INSET
			assert.is_true(used <= tab.PANEL_HEIGHT)
			-- Each dropdown and its panel's title share the panel's top row.
			local half = math.floor((width - tab.GAP) / 2)
			assert.is_true(tab.FACTION_WIDTH + 100 <= half - 2 * tab.INSET)
			assert.is_true(tab.HONOR_WIDTH + 100 <= half - 2 * tab.INSET)
		end)
	end)
end)
