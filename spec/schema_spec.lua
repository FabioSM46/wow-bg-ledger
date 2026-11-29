local helper = require("spec.helper")

describe("Schema", function()
	local Schema

	before_each(function()
		Schema = helper.load({ "Logic/Result.lua", "Logic/Schema.lua" }).Schema
	end)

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
						{ map = "Warsong Gulch", result = "win", startedAt = 1000, endedAt = 2000 },
						{ map = "Arathi Basin", result = "left", startedAt = 3000, endedAt = 3100 },
					},
				},
			},
		}
	end

	it("is at version 1", function()
		assert.are.equal(1, Schema.VERSION)
	end)

	describe("Defaults", function()
		it("returns the v1 shape", function()
			assert.are.same({
				schemaVersion = 1,
				settings = {
					marks = { win = 3, draw = 1, loss = 1, left = 0 },
					winrateCountsDrawsAndLeaves = true,
					debug = false,
				},
				chars = {},
			}, Schema.Defaults())
		end)

		it("returns a new table on every call", function()
			local a, b = Schema.Defaults(), Schema.Defaults()
			assert.are_not.equal(a, b)
			assert.are_not.equal(a.settings.marks, b.settings.marks)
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
		it("turns nil into a v1 store", function()
			local db, problem = Schema.Migrate(nil)
			assert.is_nil(problem)
			assert.are.same(Schema.Defaults(), db)
		end)

		it("turns an empty table into a v1 store, in place", function()
			local saved = {}
			local db, problem = Schema.Migrate(saved)
			assert.is_nil(problem)
			assert.are.equal(saved, db)
			assert.are.same(Schema.Defaults(), db)
		end)

		it("leaves a v1 store identical", function()
			local saved = v1Store()
			local before = helper.copy(saved)
			local db, problem = Schema.Migrate(saved)
			assert.is_nil(problem)
			assert.are.equal(saved, db)
			assert.are.same(before, db)
		end)

		it("keeps the matches of a v1 store", function()
			local db = Schema.Migrate(v1Store())
			assert.are.equal(2, #db.chars["Thrall-Earthfury"].matches)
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
			assert.are.equal(2, #db.chars["Thrall-Earthfury"].matches)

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
			Schema.VERSION = 3
			Schema.migrations[2] = function(db)
				ran[#ran + 1] = 2
				db.two = true
			end
			Schema.migrations[3] = function(db)
				ran[#ran + 1] = 3
				assert.are.equal(2, db.schemaVersion)
			end
			local db, problem = Schema.Migrate(v1Store())
			assert.is_nil(problem)
			assert.are.same({ 2, 3 }, ran)
			assert.are.equal(3, db.schemaVersion)
			assert.is_true(db.two)
			assert.are.equal(2, #db.chars["Thrall-Earthfury"].matches)
		end)
	end)

	describe("CharKey", function()
		it("joins name and realm with a hyphen", function()
			assert.are.equal("Thrall-Earthfury", Schema.CharKey("Thrall", "Earthfury"))
			assert.are.equal("Jaina-Argent Dawn", Schema.CharKey("Jaina", "Argent Dawn"))
		end)

		it("returns nil when a part is missing", function()
			assert.is_nil(Schema.CharKey(nil, "Earthfury"))
			assert.is_nil(Schema.CharKey("Thrall", nil))
			assert.is_nil(Schema.CharKey("", "Earthfury"))
			assert.is_nil(Schema.CharKey("Thrall", ""))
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
			assert.are.equal(2, #char.matches)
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
