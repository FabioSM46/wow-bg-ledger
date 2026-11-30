local helper = require("spec.helper")

describe("Schema", function()
	local Schema

	before_each(function()
		Schema = helper.load({ "Logic/Result.lua", "Logic/Schema.lua" }).Schema
	end)

	local WINDOW_DEFAULTS = { point = "CENTER", relativePoint = "CENTER", x = 0, y = 0, tab = "history" }
	local MINIMAP_DEFAULTS = { angle = 225, hidden = false }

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

	it("is at version 5", function()
		assert.are.equal(5, Schema.VERSION)
	end)

	it("lists the window tabs in display order", function()
		assert.are.same({ "history", "summary", "charts", "trends" }, Schema.VALID_TABS)
	end)

	describe("Defaults", function()
		it("returns the v5 shape", function()
			assert.are.same({
				schemaVersion = 5,
				settings = {
					marks = { win = 3, draw = 1, loss = 1, left = 0 },
					winrateCountsDrawsAndLeaves = true,
					debug = false,
					window = WINDOW_DEFAULTS,
					minimap = MINIMAP_DEFAULTS,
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
		it("turns nil into a v5 store", function()
			local db, problem = Schema.Migrate(nil)
			assert.is_nil(problem)
			assert.are.same(Schema.Defaults(), db)
		end)

		it("turns an empty table into a v5 store, in place", function()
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
				assert.are.equal(5, db.schemaVersion)
				assert.are.same(WINDOW_DEFAULTS, db.settings.window)

				-- Every field but the new ones and the version is deeply equal to the v1 store.
				local expected = v1Store()
				expected.schemaVersion = 5
				expected.settings.window = WINDOW_DEFAULTS
				expected.settings.minimap = MINIMAP_DEFAULTS
				assert.are.same(expected, db)

				-- The tables themselves are the same: nothing was rebuilt or copied.
				for key, matches in pairs(matchesBefore) do
					assert.are.equal(matches, db.chars[key].matches)
				end
				assert.are.equal(openBefore, db.chars["Thrall-Earthfury"].open)
				assert.are.same(v1Store().chars, db.chars)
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
					assert.are.same(v1Store().chars, db.chars)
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
				assert.are.equal(5, db.schemaVersion)

				-- Everything but the version and the v4 minimap setting is deeply equal to the
				-- v2 store.
				local expected = v2StoreWithHistory()
				expected.schemaVersion = 5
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
				assert.are.equal(5, db.schemaVersion)
				assert.are.same(MINIMAP_DEFAULTS, db.settings.minimap)

				-- Everything but the version and the new field is deeply equal to the v3 store.
				local expected = v3Store()
				expected.schemaVersion = 5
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
					assert.are.same(v3Store().chars, db.chars)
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
				assert.are.equal(5, db.schemaVersion)

				local expected = v4Store()
				expected.schemaVersion = 5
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

		it("leaves a v5 store identical", function()
			local saved = v2StoreWithHistory()
			saved.schemaVersion = 5
			saved.chars["Rexxar"].matches[1].score.honorGained = 350
			saved.chars["Rexxar"].matches[1].reputationBefore = { [889] = 4200 }
			saved.chars["Rexxar"].matches[1].reputation = { [889] = 35 }
			saved.settings.minimap = { angle = 12.5, hidden = true }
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
			assert.are.same(v1Store().chars, db.chars)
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
			assert.are.same(v1Store().chars, db.chars)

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
			Schema.VERSION = 7
			Schema.migrations[6] = function(db)
				ran[#ran + 1] = 6
				assert.are.equal(5, db.schemaVersion)
				assert.is_table(db.settings.window)
				assert.is_table(db.settings.minimap)
				db.six = true
			end
			Schema.migrations[7] = function(db)
				ran[#ran + 1] = 7
				assert.are.equal(6, db.schemaVersion)
			end
			local db, problem = Schema.Migrate(v1Store())
			assert.is_nil(problem)
			assert.are.same({ 6, 7 }, ran)
			assert.are.equal(7, db.schemaVersion)
			assert.is_true(db.six)
			assert.are.same(v1Store().chars, db.chars)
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
				assert.are.equal("history", window.tab)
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
			assert.are.same(v1Store().chars, db.chars)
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
			assert.are.same(v1Store().chars, db.chars)
			assert.is_nil(Schema.MinimapSettings("oops"))
			assert.is_nil(Schema.MinimapSettings(nil))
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
			assert.are.same({ matches = {} }, char)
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
