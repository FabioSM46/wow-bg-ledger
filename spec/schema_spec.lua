local helper = require("spec.helper")

describe("Schema", function()
	local Schema

	before_each(function()
		Schema = helper.load({ "Logic/Result.lua", "Logic/Schema.lua" }).Schema
	end)

	local WINDOW_DEFAULTS = { point = "CENTER", relativePoint = "CENTER", x = 0, y = 0, tab = "summary" }
	local MINIMAP_DEFAULTS = { angle = 225, hidden = false }
	local GOALS_DEFAULTS = { honorTarget = 25000, standing = "exalted" }

	-- The v7 migration adds an empty turnins array to every character entry: chars as an
	-- older fixture holds them, with that array added in place. Returns chars.
	local function withTurnIns(chars)
		for _, char in pairs(chars) do
			if type(char) == "table" and char.turnins == nil then
				char.turnins = {}
			end
		end
		return chars
	end

	-- A realistic v1 store: two characters, every result kind, a match with no honor, a
	-- scoreboard line, a winner the game reported raw and a match still open.
	local function v1Store()
		return {
			schemaVersion = 1,
			settings = {
				marks = { win = 3, draw = 1, loss = 1, left = 0 },
				winrateCountsDrawsAndLeaves = false,
				debug = true,
			},
			chars = {
				["Thrall-Earthfury"] = {
					matches = {
						{
							map = "Warsong Gulch",
							instanceId = 489,
							faction = "Horde",
							startedAt = 1000,
							endedAt = 2000,
							duration = 1000,
							result = "win",
							winnerRaw = 0,
							honorBefore = 1200,
							honorAfter = 1450,
							score = { killingBlows = 7, honorableKills = 31, deaths = 2 },
						},
						{
							map = "Arathi Basin",
							startedAt = 3000,
							endedAt = 3100,
							duration = 100,
							result = "left",
							honorBefore = 1450,
						},
						{
							map = "Alterac Valley",
							instanceId = 30,
							faction = "Horde",
							startedAt = 4000,
							endedAt = 7600,
							duration = 3600,
							result = "draw",
							winnerRaw = 255,
							score = { killingBlows = 0, honorableKills = 12, deaths = 9 },
						},
					},
					open = { map = "Warsong Gulch", instanceId = 489, startedAt = 8000, honorBefore = 1500 },
				},
				["Jaina-Argent Dawn"] = {
					matches = {
						{
							map = "Arathi Basin",
							instanceId = 529,
							faction = "Alliance",
							startedAt = 500,
							endedAt = 1700,
							duration = 1200,
							result = "loss",
							winnerRaw = 0,
							honorBefore = 0,
							honorAfter = 80,
							score = { killingBlows = 3, honorableKills = 15, deaths = 6 },
						},
					},
				},
			},
		}
	end

	local function v2Store()
		local db = v1Store()
		db.schemaVersion = 2
		db.settings.window = { point = "TOPLEFT", relativePoint = "BOTTOMLEFT", x = 120.5, y = -40, tab = "charts" }
		return db
	end

	-- A realistic v2 store as a v2 build left it: the window moved, a few settings changed,
	-- a third character whose matches include a draw with no scoreboard line, a negative
	-- honor delta (a spend between the readings), honor values the game reported as
	-- fractions and an open match with a faction already filled. No match carries
	-- score.honorGained: v2 never stored it.
	local function v2StoreWithHistory()
		local db = v2Store()
		db.settings.marks = { win = 4, draw = 2, loss = 1, left = 0 }
		db.chars["Rexxar"] = {
			matches = {
				{
					map = "Warsong Gulch",
					faction = "Horde",
					startedAt = 1767225600,
					endedAt = 1767226500,
					duration = 900,
					result = "loss",
					winnerRaw = 1,
					honorBefore = 15230,
					honorAfter = 15580,
					score = { killingBlows = 11, honorableKills = 38, deaths = 5 },
				},
				{
					map = "Arathi Basin",
					faction = "Horde",
					startedAt = 1767227000,
					endedAt = 1767228800,
					duration = 1800,
					result = "draw",
					winnerRaw = 255,
					honorBefore = 15580,
					honorAfter = 15500,
				},
				{
					map = "Alterac Valley",
					faction = "Horde",
					startedAt = 1767229000,
					endedAt = 1767232600,
					duration = 3600,
					result = "win",
					winnerRaw = 0,
					honorBefore = 15500,
					honorAfter = 16412.5,
					score = { killingBlows = 0, honorableKills = 0, deaths = 0 },
				},
			},
			open = { map = "Warsong Gulch", faction = "Horde", startedAt = 1767233000, honorBefore = 16412.5 },
		}
		return db
	end

	it("is at version 8", function()
		assert.are.equal(8, Schema.VERSION)
	end)

	it("lists the window tabs in display order", function()
		assert.are.same({ "summary", "history", "charts", "trends", "goals", "rank" }, Schema.VALID_TABS)
	end)

	describe("Defaults", function()
		it("returns the v8 shape", function()
			assert.are.same({
				schemaVersion = 8,
				settings = {
					marks = { win = 3, draw = 1, loss = 1, left = 0 },
					winrateCountsDrawsAndLeaves = true,
					debug = false,
					window = WINDOW_DEFAULTS,
					minimap = MINIMAP_DEFAULTS,
					goals = GOALS_DEFAULTS,
				},
				chars = {},
			}, Schema.Defaults())
		end)

		it("returns a new table on every call", function()
			local a, b = Schema.Defaults(), Schema.Defaults()
			assert.are_not.equal(a, b)
			assert.are_not.equal(a.settings.marks, b.settings.marks)
			assert.are_not.equal(a.settings.window, b.settings.window)
			assert.are_not.equal(a.settings.minimap, b.settings.minimap)
			assert.are_not.equal(a.settings.goals, b.settings.goals)
		end)

		it("takes the marks from Result.DEFAULT_MARKS without sharing the table", function()
			local ns = helper.load({ "Logic/Result.lua", "Logic/Schema.lua" })
			local defaults = ns.Schema.Defaults()
			assert.are.same(ns.Result.DEFAULT_MARKS, defaults.settings.marks)
			assert.are_not.equal(ns.Result.DEFAULT_MARKS, defaults.settings.marks)

			defaults.settings.marks.win = 10
			assert.are.equal(3, ns.Result.DEFAULT_MARKS.win)

			ns.Result.DEFAULT_MARKS.win = 5
			assert.are.equal(5, ns.Schema.Defaults().settings.marks.win)
		end)

		it("refuses to load before Logic/Result.lua", function()
			assert.has_error(function()
				helper.load("Logic/Schema.lua")
			end)
		end)
	end)

	describe("Migrate", function()
		it("turns nil into a v7 store", function()
			local db, problem = Schema.Migrate(nil)
			assert.is_nil(problem)
			assert.are.same(Schema.Defaults(), db)
		end)

		it("turns an empty table into a v7 store, in place", function()
			local saved = {}
			local db, problem = Schema.Migrate(saved)
			assert.is_nil(problem)
			assert.are.equal(saved, db)
			assert.are.same(Schema.Defaults(), db)
		end)

		describe("from v1 to v2", function()
			it("adds settings.window and keeps everything else as it was", function()
				local saved = v1Store()
				local matchesBefore = {}
				for key, char in pairs(saved.chars) do
					matchesBefore[key] = char.matches
				end
				local openBefore = saved.chars["Thrall-Earthfury"].open

				local db, problem = Schema.Migrate(saved)
				assert.is_nil(problem)
				assert.are.equal(saved, db)
				assert.are.equal(8, db.schemaVersion)
				assert.are.same(WINDOW_DEFAULTS, db.settings.window)

				-- Every field but the new ones and the version is deeply equal to the v1 store.
				local expected = v1Store()
				expected.schemaVersion = 8
				withTurnIns(expected.chars)
				expected.settings.goals = GOALS_DEFAULTS
				expected.settings.window = WINDOW_DEFAULTS
				expected.settings.minimap = MINIMAP_DEFAULTS
				assert.are.same(expected, db)

				-- The tables themselves are the same: nothing was rebuilt or copied.
				for key, matches in pairs(matchesBefore) do
					assert.are.equal(matches, db.chars[key].matches)
				end
				assert.are.equal(openBefore, db.chars["Thrall-Earthfury"].open)
				assert.are.same(withTurnIns(v1Store().chars), db.chars)
			end)

			it("runs only the v2 step on a v1 store", function()
				local saved = v1Store()
				Schema.migrations[2](saved)
				local expected = v1Store()
				expected.settings.window = WINDOW_DEFAULTS
				assert.are.same(expected, saved)
			end)

			it("completes a partial settings.window without touching its fields", function()
				local saved = v1Store()
				saved.settings.window = { x = 50, tab = "summary" }
				local db = Schema.Migrate(saved)
				assert.are.same(
					{ point = "CENTER", relativePoint = "CENTER", x = 50, y = 0, tab = "summary" },
					db.settings.window
				)
			end)

			it("rebuilds a settings.window that is not a table and keeps the matches", function()
				for _, broken in ipairs({ "TOPLEFT", 5, true }) do
					local saved = v1Store()
					saved.settings.window = broken
					local db, problem = Schema.Migrate(saved)
					assert.is_nil(problem)
					assert.are.same(WINDOW_DEFAULTS, db.settings.window)
					assert.are.same(withTurnIns(v1Store().chars), db.chars)
				end
			end)
		end)

		describe("from v2 to v3", function()
			it("keeps every match, open match and setting", function()
				local saved = v2StoreWithHistory()
				local matchesBefore, openBefore = {}, {}
				for key, char in pairs(saved.chars) do
					matchesBefore[key] = char.matches
					openBefore[key] = char.open
				end

				local db, problem = Schema.Migrate(saved)
				assert.is_nil(problem)
				assert.are.equal(saved, db)
				assert.are.equal(8, db.schemaVersion)

				-- Everything but the version and the v4 minimap setting is deeply equal to the
				-- v2 store.
				local expected = v2StoreWithHistory()
				expected.schemaVersion = 8
				withTurnIns(expected.chars)
				expected.settings.goals = GOALS_DEFAULTS
				expected.settings.minimap = MINIMAP_DEFAULTS
				assert.are.same(expected, db)

				-- The tables themselves are the same: nothing was rebuilt or copied.
				for key, matches in pairs(matchesBefore) do
					assert.are.equal(matches, db.chars[key].matches)
					assert.are.equal(openBefore[key], db.chars[key].open)
				end
			end)

			it("invents no scoreboard honor for an old match", function()
				local db = Schema.Migrate(v2StoreWithHistory())
				for _, char in pairs(db.chars) do
					for _, match in ipairs(char.matches) do
						if match.score ~= nil then
							assert.is_nil(match.score.honorGained)
						end
					end
				end
			end)

			it("runs the v3 step without changing anything", function()
				local saved = v2StoreWithHistory()
				Schema.migrations[3](saved)
				assert.are.same(v2StoreWithHistory(), saved)
			end)
		end)

		describe("from v3 to v4", function()
			-- A realistic v3 store as a v3 build left it: the v2 history above, with the
			-- scoreboard honor v3 records on its newer matches, a fourth character whose
			-- matches were all recorded under v3, and an open match.
			local function v3Store()
				local db = v2StoreWithHistory()
				db.schemaVersion = 3
				db.settings.debug = false
				db.chars["Rexxar"].matches[1].score.honorGained = 350
				db.chars["Rexxar"].matches[3].score.honorGained = 912.5
				db.chars["Sylvanas"] = {
					matches = {
						{
							map = "Alterac Valley",
							instanceId = 30,
							faction = "Horde",
							startedAt = 1767300000,
							endedAt = 1767302400,
							duration = 2400,
							result = "win",
							winnerRaw = 0,
							honorBefore = 10934,
							honorAfter = 11212,
							score = { killingBlows = 4, honorableKills = 25, deaths = 3, honorGained = 278 },
						},
						{
							map = "Warsong Gulch",
							instanceId = 489,
							faction = "Horde",
							startedAt = 1767303000,
							endedAt = 1767303060,
							duration = 60,
							result = "left",
							honorBefore = 11212,
						},
					},
					open = {
						map = "Arathi Basin",
						instanceId = 529,
						faction = "Horde",
						startedAt = 1767304000,
						honorBefore = 11212,
					},
				}
				return db
			end

			it("adds settings.minimap and keeps every match, open match and setting", function()
				local saved = v3Store()
				local matchesBefore, openBefore = {}, {}
				for key, char in pairs(saved.chars) do
					matchesBefore[key] = char.matches
					openBefore[key] = char.open
				end
				local windowBefore = saved.settings.window

				local db, problem = Schema.Migrate(saved)
				assert.is_nil(problem)
				assert.are.equal(saved, db)
				assert.are.equal(8, db.schemaVersion)
				assert.are.same(MINIMAP_DEFAULTS, db.settings.minimap)

				-- Everything but the version and the new field is deeply equal to the v3 store.
				local expected = v3Store()
				expected.schemaVersion = 8
				withTurnIns(expected.chars)
				expected.settings.goals = GOALS_DEFAULTS
				expected.settings.minimap = MINIMAP_DEFAULTS
				assert.are.same(expected, db)

				-- The tables themselves are the same: nothing was rebuilt or copied.
				for key, matches in pairs(matchesBefore) do
					assert.are.equal(matches, db.chars[key].matches)
					assert.are.equal(openBefore[key], db.chars[key].open)
				end
				assert.are.equal(windowBefore, db.settings.window)
				assert.are.equal(278, db.chars["Sylvanas"].matches[1].score.honorGained)
			end)

			it("runs only the v4 step on a v3 store", function()
				local saved = v3Store()
				Schema.migrations[4](saved)
				local expected = v3Store()
				expected.settings.minimap = MINIMAP_DEFAULTS
				assert.are.same(expected, saved)
			end)

			it("completes a partial settings.minimap without touching its fields", function()
				local saved = v3Store()
				saved.settings.minimap = { angle = 90 }
				local db = Schema.Migrate(saved)
				assert.are.same({ angle = 90, hidden = false }, db.settings.minimap)
			end)

			it("rebuilds a settings.minimap that is not a table and keeps the matches", function()
				for _, broken in ipairs({ "hidden", 5, true }) do
					local saved = v3Store()
					saved.settings.minimap = broken
					local db, problem = Schema.Migrate(saved)
					assert.is_nil(problem)
					assert.are.same(MINIMAP_DEFAULTS, db.settings.minimap)
					assert.are.same(withTurnIns(v3Store().chars), db.chars)
				end
			end)
		end)

		describe("from v4 to v5", function()
			-- A realistic v4 store as a v4 build left it: the v2 history above, with the
			-- scoreboard honor of v3 on its newer matches, a moved and hidden minimap button,
			-- an Alliance character whose matches were all recorded under v4 (Alterac Valley,
			-- Warsong Gulch, Arathi Basin and a left match), and an open match.
			local function v4Store()
				local db = v2StoreWithHistory()
				db.schemaVersion = 4
				db.chars["Rexxar"].matches[1].score.honorGained = 350
				db.settings.minimap = { angle = 12.5, hidden = true }
				db.chars["Jaina"] = {
					matches = {
						{
							map = "Alterac Valley",
							faction = "Alliance",
							startedAt = 1767400000,
							endedAt = 1767402100,
							duration = 2100,
							result = "win",
							winnerRaw = 1,
							honorBefore = 20450,
							honorAfter = 21130,
							score = { killingBlows = 12, honorableKills = 61, deaths = 4, honorGained = 680 },
						},
						{
							map = "Warsong Gulch",
							faction = "Alliance",
							startedAt = 1767402600,
							endedAt = 1767403800,
							duration = 1200,
							result = "loss",
							winnerRaw = 0,
							honorBefore = 21130,
							honorAfter = 21290,
							score = { killingBlows = 2, honorableKills = 18, deaths = 7 },
						},
						{
							map = "Arathi Basin",
							faction = "Alliance",
							startedAt = 1767404000,
							endedAt = 1767404090,
							duration = 90,
							result = "left",
							honorBefore = 21290,
						},
					},
					open = {
						map = "Alterac Valley",
						faction = "Alliance",
						startedAt = 1767405000,
						honorBefore = 21290,
					},
				}
				return db
			end

			it("moves only the version and keeps every match, open match and setting", function()
				local saved = v4Store()
				local matchesBefore, openBefore = {}, {}
				for key, char in pairs(saved.chars) do
					matchesBefore[key] = char.matches
					openBefore[key] = char.open
				end

				local db, problem = Schema.Migrate(saved)
				assert.is_nil(problem)
				assert.are.equal(saved, db)
				assert.are.equal(8, db.schemaVersion)

				local expected = v4Store()
				expected.schemaVersion = 8
				withTurnIns(expected.chars)
				expected.settings.goals = GOALS_DEFAULTS
				assert.are.same(expected, db)
				for key, matches in pairs(matchesBefore) do
					assert.are.equal(matches, db.chars[key].matches)
					assert.are.equal(openBefore[key], db.chars[key].open)
				end
				-- No reputation is invented for a match recorded before v5.
				for _, char in pairs(db.chars) do
					for _, match in ipairs(char.matches) do
						assert.is_nil(match.reputation)
						assert.is_nil(match.reputationBefore)
					end
				end
				assert.are.same({ angle = 12.5, hidden = true }, db.settings.minimap)
			end)

			it("runs the v5 step without changing anything", function()
				local saved = v4Store()
				Schema.migrations[5](saved)
				assert.are.same(v4Store(), saved)
			end)
		end)

		-- A realistic v5 store as a v5 build left it: the v2 history above with the
		-- scoreboard honor of v3, a moved window and a hidden minimap button, a Horde
		-- character whose newer matches carry the battleground reputation of v5
		-- (reputationBefore and reputation, a gain of 0 and a match whose gain was never
		-- read), an Alliance character with Alterac Valley reputation and a fractional
		-- score, and an open match with its reputation on entering.
		local function v5Store()
			local db = v2StoreWithHistory()
			db.schemaVersion = 5
			db.settings.window = { point = "TOP", relativePoint = "TOP", x = -12, y = -80.25, tab = "trends" }
			db.settings.minimap = { angle = 12.5, hidden = true }
			local rexxar = db.chars["Rexxar"]
			rexxar.matches[1].score.honorGained = 350
			rexxar.matches[1].reputationBefore = { [889] = 4200 }
			rexxar.matches[1].reputation = { [889] = 35 }
			rexxar.matches[2].reputationBefore = { [510] = 9870 }
			rexxar.matches[2].reputation = { [510] = 0 }
			rexxar.matches[3].reputationBefore = { [729] = 40653 }
			rexxar.open.reputationBefore = { [889] = 4235 }
			db.chars["Jaina"] = {
				matches = {
					{
						map = "Alterac Valley",
						instanceId = 30,
						faction = "Alliance",
						startedAt = 1767400000,
						endedAt = 1767402100,
						duration = 2100,
						result = "win",
						winnerRaw = 1,
						honorBefore = 20450,
						honorAfter = 21130,
						score = { killingBlows = 12, honorableKills = 61, deaths = 4, honorGained = 680.5 },
						reputationBefore = { [730] = 21000 },
						reputation = { [730] = 412 },
					},
					{
						map = "Warsong Gulch",
						faction = "Alliance",
						startedAt = 1767402600,
						endedAt = 1767402690,
						duration = 90,
						result = "left",
						honorBefore = 21130,
						reputationBefore = { [890] = 1500 },
					},
				},
			}
			return db
		end

		describe("from v5 to v6", function()
			it("adds settings.goals and keeps every match, open match and setting", function()
				local saved = v5Store()
				local matchesBefore, openBefore = {}, {}
				for key, char in pairs(saved.chars) do
					matchesBefore[key] = char.matches
					openBefore[key] = char.open
				end
				local windowBefore, minimapBefore = saved.settings.window, saved.settings.minimap

				local db, problem = Schema.Migrate(saved)
				assert.is_nil(problem)
				assert.are.equal(saved, db)
				assert.are.equal(8, db.schemaVersion)
				assert.are.same(GOALS_DEFAULTS, db.settings.goals)
				assert.is_nil(db.settings.goals.faction)

				-- Everything but the version and the new field is deeply equal to the v5 store.
				local expected = v5Store()
				expected.schemaVersion = 8
				withTurnIns(expected.chars)
				expected.settings.goals = GOALS_DEFAULTS
				assert.are.same(expected, db)
				assert.are.same(withTurnIns(v5Store().chars), db.chars)

				-- The tables themselves are the same: nothing was rebuilt or copied.
				for key, matches in pairs(matchesBefore) do
					assert.are.equal(matches, db.chars[key].matches)
					assert.are.equal(openBefore[key], db.chars[key].open)
				end
				assert.are.equal(windowBefore, db.settings.window)
				assert.are.equal(minimapBefore, db.settings.minimap)
			end)

			it("runs only the v6 step on a v5 store", function()
				local saved = v5Store()
				Schema.migrations[6](saved)
				local expected = v5Store()
				expected.settings.goals = GOALS_DEFAULTS
				assert.are.same(expected, saved)
			end)

			it("completes a partial settings.goals without touching its fields", function()
				local saved = v5Store()
				saved.settings.goals = { honorTarget = 15000, faction = 889 }
				local db = Schema.Migrate(saved)
				assert.are.same({ honorTarget = 15000, faction = 889, standing = "exalted" }, db.settings.goals)
			end)

			it("rebuilds a settings.goals that is not a table and keeps the matches", function()
				for _, broken in ipairs({ 25000, "exalted", true }) do
					local saved = v5Store()
					saved.settings.goals = broken
					local db, problem = Schema.Migrate(saved)
					assert.is_nil(problem)
					assert.are.same(GOALS_DEFAULTS, db.settings.goals)
					assert.are.same(withTurnIns(v5Store().chars), db.chars)
				end
			end)
		end)

		describe("from v6 to v7", function()
			-- A realistic v6 store as a v6 build left it: the v5 store above (battleground
			-- reputation on matches, scoreboard honor, a moved window, a hidden minimap button
			-- and open matches) with goal settings set by the player, plus a character entry
			-- that holds only an open match and one entry that is not a table.
			local function v6Store()
				local db = v5Store()
				db.schemaVersion = 6
				db.settings.goals = { honorTarget = 18000, faction = 730, standing = "revered" }
				db.chars["Muradin"] = {
					matches = {},
					open = {
						map = "Arathi Basin",
						faction = "Alliance",
						startedAt = 1767500000,
						honorBefore = 900,
						reputationBefore = { [509] = 3000 },
					},
				}
				db.chars["Broken"] = "not a character"
				return db
			end

			it("adds an empty turnins array to every character and keeps every match byte for byte", function()
				local saved = v6Store()
				local matchesBefore, openBefore = {}, {}
				for key, char in pairs(saved.chars) do
					if type(char) == "table" then
						matchesBefore[key] = char.matches
						openBefore[key] = char.open
					end
				end
				local settingsBefore = saved.settings

				local db, problem = Schema.Migrate(saved)
				assert.is_nil(problem)
				assert.are.equal(saved, db)
				assert.are.equal(8, db.schemaVersion)
				for key in pairs(matchesBefore) do
					assert.are.same({}, db.chars[key].turnins)
				end
				assert.are.equal("not a character", db.chars["Broken"])

				-- Everything but the version and the new arrays is deeply equal to the v6 store.
				local expected = v6Store()
				expected.schemaVersion = 8
				withTurnIns(expected.chars)
				assert.are.same(expected, db)
				assert.are.same(v6Store().settings, db.settings)

				-- The tables themselves are the same: nothing was rebuilt or copied.
				for key, matches in pairs(matchesBefore) do
					assert.are.equal(matches, db.chars[key].matches)
					assert.are.equal(openBefore[key], db.chars[key].open)
				end
				assert.are.equal(settingsBefore, db.settings)
				-- The recorded reputation and scoreboard honor are untouched.
				assert.are.same({ [730] = 412 }, db.chars["Jaina"].matches[1].reputation)
				assert.are.equal(680.5, db.chars["Jaina"].matches[1].score.honorGained)
			end)

			it("runs only the v7 step on a v6 store", function()
				local saved = v6Store()
				Schema.migrations[7](saved)
				local expected = v6Store()
				withTurnIns(expected.chars)
				assert.are.same(expected, saved)
			end)

			it("keeps a turnins array a character already has", function()
				local saved = v6Store()
				local recorded =
					{ { at = 1767500100, questId = 8383, marks = { [20560] = 3 }, honor = 75, reputation = {} } }
				saved.chars["Jaina"].turnins = recorded
				local db = Schema.Migrate(saved)
				assert.are.equal(recorded, db.chars["Jaina"].turnins)
				assert.are.same({ [20560] = 3 }, db.chars["Jaina"].turnins[1].marks)
			end)

			it("leaves a store without chars alone", function()
				local saved = v6Store()
				saved.chars = nil
				Schema.migrations[7](saved)
				assert.is_nil(saved.chars)
			end)
		end)

		it("moves a v7 store to v8 and keeps every match, turn-in and setting byte for byte", function()
			local saved = v2StoreWithHistory()
			saved.schemaVersion = 7
			saved.chars["Rexxar"].matches[1].score.honorGained = 350
			saved.chars["Rexxar"].matches[1].reputationBefore = { [889] = 4200 }
			saved.chars["Rexxar"].matches[1].reputation = { [889] = 35 }
			saved.chars["Rexxar"].turnins = {
				{ at = 1767300000, questId = 8371, marks = { [20560] = 3 }, honor = 75, reputation = { [729] = 106 } },
			}
			withTurnIns(saved.chars)
			saved.settings.minimap = { angle = 12.5, hidden = true }
			saved.settings.goals = { honorTarget = 10000, faction = 889, standing = "revered" }
			local matches, turnins, settings =
				saved.chars["Rexxar"].matches, saved.chars["Rexxar"].turnins, saved.settings
			local expected = helper.copy(saved)
			expected.schemaVersion = 8
			local db, problem = Schema.Migrate(saved)
			assert.is_nil(problem)
			assert.are.equal(saved, db)
			assert.are.same(expected, db)
			assert.are.equal(matches, db.chars["Rexxar"].matches)
			assert.are.equal(turnins, db.chars["Rexxar"].turnins)
			assert.are.equal(settings, db.settings)
			-- No rank is invented for a match recorded before v8.
			for _, match in ipairs(db.chars["Rexxar"].matches) do
				assert.is_nil(match.rankBefore)
				assert.is_nil(match.rankAfter)
			end
		end)

		it("leaves a v8 store identical", function()
			local saved = v2StoreWithHistory()
			saved.schemaVersion = 8
			saved.chars["Rexxar"].matches[1].rankBefore = { level = 6, earned = 1410, total = 8160 }
			saved.chars["Rexxar"].matches[1].rankAfter =
				{ level = 6, earned = 1500, total = 8250, weekMaxLevel = 11, weekCapTotal = 16600 }
			saved.chars["Rexxar"].matches[1].score.honorGained = 350
			saved.chars["Rexxar"].matches[1].reputationBefore = { [889] = 4200 }
			saved.chars["Rexxar"].matches[1].reputation = { [889] = 35 }
			saved.chars["Rexxar"].turnins = {
				{ at = 1767300000, questId = 8371, marks = { [20560] = 3 }, honor = 75, reputation = { [729] = 106 } },
			}
			withTurnIns(saved.chars)
			saved.settings.minimap = { angle = 12.5, hidden = true }
			saved.settings.goals = { honorTarget = 10000, faction = 889, standing = "revered" }
			local before = helper.copy(saved)
			local db, problem = Schema.Migrate(saved)
			assert.is_nil(problem)
			assert.are.equal(saved, db)
			assert.are.same(before, db)
		end)

		it("rebuilds a non-table settings.window of a v2 store from the defaults, without touching matches", function()
			local saved = v2Store()
			saved.settings.window = "oops"
			local db, problem = Schema.Migrate(saved)
			assert.is_nil(problem)
			assert.are.same(WINDOW_DEFAULTS, db.settings.window)
			assert.are.same(withTurnIns(v1Store().chars), db.chars)
		end)

		it("keeps the matches of a v1 store", function()
			local db = Schema.Migrate(v1Store())
			assert.are.equal(3, #db.chars["Thrall-Earthfury"].matches)
			assert.are.equal(1, #db.chars["Jaina-Argent Dawn"].matches)
		end)

		it("fills a setting a v1 store lacks without touching the others", function()
			local saved = v1Store()
			saved.settings.debug = nil
			local db = Schema.Migrate(saved)
			assert.is_false(db.settings.debug)
			assert.is_false(db.settings.winrateCountsDrawsAndLeaves)
		end)

		it("rebuilds a container that is not a table and keeps the recorded matches", function()
			local saved = v1Store()
			saved.settings.marks = 5
			local db, problem = Schema.Migrate(saved)
			assert.is_nil(problem)
			assert.are.same({ win = 3, draw = 1, loss = 1, left = 0 }, db.settings.marks)
			assert.is_true(db.settings.debug)
			assert.are.same(withTurnIns(v1Store().chars), db.chars)

			for _, broken in ipairs({ { schemaVersion = 1, settings = "oops" }, { schemaVersion = 1, chars = 5 } }) do
				db, problem = Schema.Migrate(broken)
				assert.is_nil(problem)
				assert.are.same(Schema.Defaults(), db)
			end
		end)

		it("leaves a newer store untouched and reports it", function()
			local saved = { schemaVersion = 99, chars = { ["A-B"] = { matches = { { result = "win" } } } } }
			local before = helper.copy(saved)
			local db, problem = Schema.Migrate(saved)
			assert.are.equal(saved, db)
			assert.are.same(before, db)
			assert.is_string(problem)
			assert.truthy(problem:find("99", 1, true))
		end)

		it("leaves a store with an unreadable version untouched and reports it", function()
			for _, version in ipairs({ "1", -1, 1.5 }) do
				local saved = { schemaVersion = version, chars = {} }
				local before = helper.copy(saved)
				local db, problem = Schema.Migrate(saved)
				assert.are.same(before, db)
				assert.is_string(problem)
			end
		end)

		it("leaves a value that is not a table untouched and reports it", function()
			local db, problem = Schema.Migrate("garbage")
			assert.are.equal("garbage", db)
			assert.is_string(problem)
		end)

		it("runs every step of the chain from the stored version", function()
			assert.are.equal(Schema.VERSION, #Schema.migrations)
			local ran = {}
			Schema.VERSION = 10
			Schema.migrations[9] = function(db)
				ran[#ran + 1] = 9
				assert.are.equal(8, db.schemaVersion)
				assert.is_table(db.settings.goals)
				assert.is_table(db.settings.window)
				assert.is_table(db.settings.minimap)
				for _, char in pairs(db.chars) do
					assert.is_table(char.turnins)
				end
				db.nine = true
			end
			Schema.migrations[10] = function(db)
				ran[#ran + 1] = 10
				assert.are.equal(9, db.schemaVersion)
			end
			local db, problem = Schema.Migrate(v1Store())
			assert.is_nil(problem)
			assert.are.same({ 9, 10 }, ran)
			assert.are.equal(10, db.schemaVersion)
			assert.is_true(db.nine)
			assert.are.same(withTurnIns(v1Store().chars), db.chars)
		end)
	end)

	describe("WindowSettings", function()
		it("returns the stored window table", function()
			local db = Schema.Migrate(v2Store())
			local window = Schema.WindowSettings(db)
			assert.are.equal(db.settings.window, window)
			assert.are.same(
				{ point = "TOPLEFT", relativePoint = "BOTTOMLEFT", x = 120.5, y = -40, tab = "charts" },
				window
			)
		end)

		it("creates the window table when it is missing", function()
			local db = { schemaVersion = 2, settings = {}, chars = {} }
			local window = Schema.WindowSettings(db)
			assert.are.same(WINDOW_DEFAULTS, window)
			assert.are.equal(db.settings.window, window)
		end)

		it("creates settings and window when settings is missing or not a table", function()
			for _, db in ipairs({ {}, { settings = "oops" } }) do
				local window = Schema.WindowSettings(db)
				assert.are.same(WINDOW_DEFAULTS, window)
				assert.are.equal(db.settings.window, window)
			end
		end)

		it("replaces a window that is not a table", function()
			local db = { settings = { window = 7 } }
			assert.are.same(WINDOW_DEFAULTS, Schema.WindowSettings(db))
		end)

		it("reads an unknown tab as history", function()
			for _, tab in ipairs({ "graphs", "", 3, false }) do
				local db = Schema.Migrate(v2Store())
				db.settings.window.tab = tab
				local window = Schema.WindowSettings(db)
				assert.are.equal("summary", window.tab)
				assert.are.equal("TOPLEFT", window.point)
				assert.are.equal(120.5, window.x)
			end
		end)

		it("keeps every valid tab", function()
			for _, tab in ipairs(Schema.VALID_TABS) do
				local db = Schema.Migrate(nil)
				db.settings.window.tab = tab
				assert.are.equal(tab, Schema.WindowSettings(db).tab)
			end
		end)

		it("resets a field of the wrong type to its default", function()
			local db = {
				settings = { window = { point = 3, relativePoint = "", x = "10", y = 0 / 0, tab = "summary" } },
			}
			assert.are.same(
				{ point = "CENTER", relativePoint = "CENTER", x = 0, y = 0, tab = "summary" },
				Schema.WindowSettings(db)
			)
			db.settings.window.x = math.huge
			db.settings.window.y = -math.huge
			local window = Schema.WindowSettings(db)
			assert.are.equal(0, window.x)
			assert.are.equal(0, window.y)
		end)

		it("resets an anchor that is not one of the nine frame points", function()
			local db = { settings = { window = { point = "CENTERX", relativePoint = "center", x = 5, y = 6 } } }
			local window = Schema.WindowSettings(db)
			assert.are.equal("CENTER", window.point)
			assert.are.equal("CENTER", window.relativePoint)
			assert.are.equal(5, window.x)
		end)

		it("keeps every valid anchor", function()
			local points =
				{ "TOPLEFT", "TOP", "TOPRIGHT", "LEFT", "CENTER", "RIGHT", "BOTTOMLEFT", "BOTTOM", "BOTTOMRIGHT" }
			for _, point in ipairs(points) do
				local db = { settings = { window = { point = point, relativePoint = point } } }
				local window = Schema.WindowSettings(db)
				assert.are.equal(point, window.point)
				assert.are.equal(point, window.relativePoint)
			end
		end)

		it("leaves the matches alone", function()
			local db = Schema.Migrate(v1Store())
			db.settings.window = nil
			Schema.WindowSettings(db)
			assert.are.same(withTurnIns(v1Store().chars), db.chars)
		end)

		it("returns nil for a store that is not a table", function()
			assert.is_nil(Schema.WindowSettings(nil))
			assert.is_nil(Schema.WindowSettings("garbage"))
		end)
	end)

	describe("MinimapSettings", function()
		it("returns the stored minimap table", function()
			local db = Schema.Migrate(v2Store())
			db.settings.minimap.angle = 45
			local minimap = Schema.MinimapSettings(db)
			assert.are.equal(db.settings.minimap, minimap)
			assert.are.same({ angle = 45, hidden = false }, minimap)
		end)

		it("creates settings and minimap when missing or not a table", function()
			for _, db in ipairs({
				{ chars = {} },
				{ settings = "oops", chars = {} },
				{ settings = { minimap = 7 }, chars = {} },
			}) do
				local minimap = Schema.MinimapSettings(db)
				assert.are.same(MINIMAP_DEFAULTS, minimap)
				assert.are.equal(db.settings.minimap, minimap)
			end
		end)

		it("resets an angle that is not a finite number and a hidden flag that is not a boolean", function()
			for _, angle in ipairs({ "90", 0 / 0, math.huge, -math.huge, true }) do
				local db = { settings = { minimap = { angle = angle, hidden = "yes" } } }
				assert.are.same(MINIMAP_DEFAULTS, Schema.MinimapSettings(db))
			end
			local db = { settings = { minimap = { angle = -30, hidden = true } } }
			assert.are.same({ angle = -30, hidden = true }, Schema.MinimapSettings(db))
		end)

		it("uses the same default angle as Logic/MinimapPosition.lua", function()
			local ns = helper.load({ "Logic/MinimapPosition.lua" })
			assert.are.equal(ns.MinimapPosition.DEFAULT_ANGLE, Schema.MINIMAP_DEFAULT_ANGLE)
		end)

		it("leaves the matches alone and returns nil for a store that is not a table", function()
			local db = Schema.Migrate(v1Store())
			Schema.MinimapSettings(db)
			assert.are.same(withTurnIns(v1Store().chars), db.chars)
			assert.is_nil(Schema.MinimapSettings("oops"))
			assert.is_nil(Schema.MinimapSettings(nil))
		end)
	end)

	describe("StandingId", function()
		it("gives the game's standing ID of each name, in any letter case", function()
			assert.are.same(
				{ "hated", "hostile", "unfriendly", "neutral", "friendly", "honored", "revered", "exalted" },
				Schema.STANDINGS
			)
			for id, name in ipairs(Schema.STANDINGS) do
				assert.are.equal(id, Schema.StandingId(name))
			end
			assert.are.equal(8, Schema.StandingId("Exalted"))
			assert.are.equal(6, Schema.StandingId("HONORED"))
		end)

		it("is nil for anything else", function()
			for _, name in ipairs({ "", "exalt", "best friend", 8, true }) do
				assert.is_nil(Schema.StandingId(name))
			end
			assert.is_nil(Schema.StandingId(nil))
		end)
	end)

	describe("GoalSettings", function()
		it("keeps a PvP rank goal from 1 to 14 and clears anything else", function()
			assert.are.equal(14, Schema.MAX_RANK)
			for _, value in ipairs({ 1, 8, 14 }) do
				local db = { settings = { goals = { rankTarget = value } } }
				assert.are.equal(value, Schema.GoalSettings(db).rankTarget)
			end
			for _, value in ipairs({ 0, 15, 7.5, -1, "8", 0 / 0, math.huge, true }) do
				local db = { settings = { goals = { rankTarget = value } } }
				assert.is_nil(Schema.GoalSettings(db).rankTarget)
			end
		end)

		it("returns the stored goals table", function()
			local db = Schema.Migrate(v2Store())
			db.settings.goals.faction = 729
			db.settings.goals.standing = "revered"
			local goals = Schema.GoalSettings(db)
			assert.are.equal(db.settings.goals, goals)
			assert.are.same({ honorTarget = 25000, faction = 729, standing = "revered" }, goals)
		end)

		it("creates settings and goals when missing or not a table", function()
			for _, db in ipairs({
				{ chars = {} },
				{ settings = "oops", chars = {} },
				{ settings = { goals = 7 }, chars = {} },
			}) do
				local goals = Schema.GoalSettings(db)
				assert.are.same(GOALS_DEFAULTS, goals)
				assert.are.equal(db.settings.goals, goals)
			end
		end)

		it("resets a non-positive or unusable honor target to 25000, in place", function()
			for _, target in ipairs({ 0, -500, 0.5, "15000", 0 / 0, math.huge, -math.huge, true }) do
				local db = { settings = { goals = { honorTarget = target, standing = "honored" } } }
				local goals = Schema.GoalSettings(db)
				assert.are.equal(25000, goals.honorTarget)
				assert.are.equal(25000, db.settings.goals.honorTarget)
				assert.are.equal("honored", goals.standing)
			end
			local db = { settings = { goals = { standing = "exalted" } } }
			assert.are.equal(25000, Schema.GoalSettings(db).honorTarget)
		end)

		it("keeps a positive honor target, rounded down to a whole number", function()
			local db = { settings = { goals = { honorTarget = 15000 } } }
			assert.are.equal(15000, Schema.GoalSettings(db).honorTarget)
			db.settings.goals.honorTarget = 1234.9
			assert.are.equal(1234, Schema.GoalSettings(db).honorTarget)
			db.settings.goals.honorTarget = 1
			assert.are.equal(1, Schema.GoalSettings(db).honorTarget)
		end)

		it("caps the honor target to the game's maximum when it is known", function()
			local db = { settings = { goals = { honorTarget = 40000 } } }
			assert.are.equal(25000, Schema.GoalSettings(db, 25000).honorTarget)
			assert.are.equal(25000, db.settings.goals.honorTarget)

			db.settings.goals.honorTarget = 10000
			assert.are.equal(10000, Schema.GoalSettings(db, 25000).honorTarget)

			-- A smaller cap applies to the default target too.
			db.settings.goals.honorTarget = -1
			assert.are.equal(15000, Schema.GoalSettings(db, 15000).honorTarget)
		end)

		it("ignores an unknown or unusable maximum", function()
			for _, max in ipairs({ 0, -1, 0 / 0, math.huge, "25000", false }) do
				local db = { settings = { goals = { honorTarget = 40000 } } }
				assert.are.equal(40000, Schema.GoalSettings(db, max).honorTarget)
			end
			local db = { settings = { goals = { honorTarget = 40000 } } }
			assert.are.equal(40000, Schema.GoalSettings(db, nil).honorTarget)
		end)

		it("resets an unknown standing to exalted and stores a known one in lower case", function()
			for _, standing in ipairs({ "best friend", "", 8, false }) do
				local db = { settings = { goals = { honorTarget = 1000, standing = standing } } }
				assert.are.equal("exalted", Schema.GoalSettings(db).standing)
				assert.are.equal("exalted", db.settings.goals.standing)
			end
			local db = { settings = { goals = { standing = "Revered" } } }
			assert.are.equal("revered", Schema.GoalSettings(db).standing)
		end)

		it("keeps a positive whole faction ID and clears anything else to automatic", function()
			local db = { settings = { goals = { faction = 730 } } }
			assert.are.equal(730, Schema.GoalSettings(db).faction)
			for _, faction in ipairs({ 0, -730, 730.5, "730", 0 / 0, math.huge, true }) do
				db = { settings = { goals = { faction = faction } } }
				assert.is_nil(Schema.GoalSettings(db).faction)
				assert.is_nil(db.settings.goals.faction)
			end
		end)

		it("leaves the matches alone and returns nil for a store that is not a table", function()
			local db = Schema.Migrate(v1Store())
			Schema.GoalSettings(db, 25000)
			assert.are.same(withTurnIns(v1Store().chars), db.chars)
			assert.is_nil(Schema.GoalSettings("oops"))
			assert.is_nil(Schema.GoalSettings(nil))
		end)

		it("leaves a repaired settings table that the next load completes from the defaults", function()
			local db = { schemaVersion = Schema.VERSION, settings = "oops", chars = {} }
			Schema.GoalSettings(db).standing = "revered"
			local loaded, problem = Schema.Migrate(db)
			assert.is_nil(problem)
			local expected = Schema.Defaults()
			expected.settings.goals.standing = "revered"
			assert.are.same(expected, loaded)
		end)
	end)

	describe("CharKey", function()
		it("joins name and realm with a hyphen", function()
			assert.are.equal("Thrall-Earthfury", Schema.CharKey("Thrall", "Earthfury"))
			assert.are.equal("Jaina-Argent Dawn", Schema.CharKey("Jaina", "Argent Dawn"))
		end)

		it("returns nil when the name is missing or empty", function()
			assert.is_nil(Schema.CharKey(nil, "Earthfury"))
			assert.is_nil(Schema.CharKey("", "Earthfury"))
			assert.is_nil(Schema.CharKey(nil, nil))
			assert.is_nil(Schema.CharKey("", ""))
		end)

		it("returns the name alone when the realm is missing or empty", function()
			assert.are.equal("Thrall", Schema.CharKey("Thrall", nil))
			assert.are.equal("Thrall", Schema.CharKey("Thrall", ""))
		end)
	end)

	describe("EnsureChar", function()
		it("creates a character with no matches", function()
			local db = Schema.Migrate(nil)
			local char = Schema.EnsureChar(db, "Thrall-Earthfury")
			assert.are.same({ matches = {}, turnins = {} }, char)
			assert.are.equal(char, db.chars["Thrall-Earthfury"])
			assert.is_nil(char.open)
		end)

		it("reuses an existing character", function()
			local db = Schema.Migrate(v1Store())
			local existing = db.chars["Thrall-Earthfury"]
			local char = Schema.EnsureChar(db, "Thrall-Earthfury")
			assert.are.equal(existing, char)
			assert.are.equal(3, #char.matches)
		end)

		it("adds a missing matches list to an existing character", function()
			local db = Schema.Migrate({ schemaVersion = 1, chars = { ["A-B"] = { open = { map = "x" } } } })
			local char = Schema.EnsureChar(db, "A-B")
			assert.are.same({}, char.matches)
			assert.are.same({}, char.turnins)
			assert.are.same({ map = "x" }, char.open)
		end)

		it("returns nil for a missing key", function()
			local db = Schema.Migrate(nil)
			assert.is_nil(Schema.EnsureChar(db, nil))
			assert.is_nil(Schema.EnsureChar(db, ""))
			assert.are.same({}, db.chars)
		end)
	end)
end)
