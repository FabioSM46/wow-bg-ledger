local helper = require("spec.helper")

describe("Account", function()
	local ns, Account

	before_each(function()
		ns = helper.load({
			"Logic/Result.lua",
			"Logic/Stats.lua",
			"Logic/Trends.lua",
			"Logic/Records.lua",
			"Logic/Form.lua",
			"Logic/Query.lua",
			"Logic/ChartData.lua",
			"Logic/Schema.lua",
			"Logic/Account.lua",
		})
		Account = ns.Account
	end)

	-- A finished match record (Logic/Session.lua), with overrides.
	local function match(fields)
		local m = {
			map = "Warsong Gulch",
			startedAt = 1000,
			endedAt = 2000,
			duration = 1000,
			faction = "Horde",
			result = "win",
			honorBefore = 100,
			honorAfter = 150,
			score = { killingBlows = 3, honorableKills = 10, deaths = 2 },
		}
		for k, v in pairs(fields or {}) do
			m[k] = v
		end
		return m
	end

	-- A turn-in record (issue #69), with overrides.
	local function turnin(fields)
		local t = { at = 5000, questId = 1, marks = { [20558] = 3 }, honor = 75, reputation = { [889] = 100 } }
		for k, v in pairs(fields or {}) do
			t[k] = v
		end
		return t
	end

	-- A deep copy, to check that nothing in the store changed.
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

	-- Two characters with matches (one keyed without a realm, issue #37), one without, and
	-- an open match on the first.
	local function store()
		local db = ns.Schema.Defaults()
		db.chars["Alpha-Realm"] = {
			matches = {
				match({ startedAt = 100, endedAt = 200, result = "win" }),
				match({ startedAt = 500, endedAt = 600, result = "loss" }),
			},
			open = { map = "Arathi Basin", startedAt = 900 },
		}
		db.chars["Bravo"] = {
			matches = {
				match({ startedAt = 300, endedAt = 400, result = "draw", map = "Arathi Basin" }),
			},
		}
		db.chars["Charlie-Realm"] = { matches = {} }
		return db
	end

	it("lists the two scopes, character first", function()
		assert.are.same({ "character", "account" }, Account.SCOPES)
	end)

	describe("AllMatches", function()
		it("is empty without characters", function()
			-- A numeric loop, not ipairs: ipairs would stop at the nil and skip what follows.
			local inputs = { ns.Schema.Defaults(), {}, { chars = "junk" }, nil, "junk", 42 }
			for i = 1, 6 do
				local matches, keys, keyOf = Account.AllMatches(inputs[i])
				assert.are.same({}, matches)
				assert.are.same({}, keys)
				assert.are.same({}, keyOf)
			end
		end)

		it("gathers every character's matches in time order, each with its character", function()
			local db = store()
			local alpha, bravo = db.chars["Alpha-Realm"].matches, db.chars["Bravo"].matches
			local matches, keys, keyOf = Account.AllMatches(db)
			assert.are.equal(3, #matches)
			assert.are.equal(alpha[1], matches[1])
			assert.are.equal(bravo[1], matches[2])
			assert.are.equal(alpha[2], matches[3])
			assert.are.same({ "Alpha-Realm", "Bravo", "Alpha-Realm" }, keys)
			assert.are.equal("Alpha-Realm", keyOf[alpha[1]])
			assert.are.equal("Alpha-Realm", keyOf[alpha[2]])
			assert.are.equal("Bravo", keyOf[bravo[1]])
		end)

		it("never includes the open match", function()
			local db = store()
			local open = db.chars["Alpha-Realm"].open
			-- Even when a broken store also left it in the list.
			table.insert(db.chars["Alpha-Realm"].matches, open)
			local matches, _, keyOf = Account.AllMatches(db)
			assert.are.equal(3, #matches)
			for _, m in ipairs(matches) do
				assert.are_not.equal(open, m)
			end
			assert.is_nil(keyOf[open])
		end)

		it("leaves the stored records untouched", function()
			local db = store()
			local before = deepCopy(db)
			local matches = Account.AllMatches(db)
			assert.are.same(before, db)
			assert.are_not.equal(db.chars["Alpha-Realm"].matches, matches)
			for _, m in ipairs(matches) do
				assert.is_nil(m.charKey)
				assert.is_nil(m.key)
			end
		end)

		it("keeps character and stored order for equal times, and puts untimed matches last", function()
			local db = ns.Schema.Defaults()
			local a1 = match({ startedAt = 10, endedAt = 20 })
			local a2 = match({ startedAt = 10, endedAt = 20 })
			local untimed = match({ startedAt = "junk", endedAt = nil })
			local b1 = match({ startedAt = 10, endedAt = 20 })
			db.chars["B"] = { matches = { b1 } }
			db.chars["A"] = { matches = { untimed, a1, a2 } }
			local matches, keys = Account.AllMatches(db)
			assert.are.same({ a1, a2, b1, untimed }, matches)
			assert.are.same({ "A", "A", "B", "A" }, keys)
		end)

		it("skips entries that are not characters or matches, and stays dense", function()
			local db = ns.Schema.Defaults()
			local m = match()
			db.chars["Alpha"] = { matches = { "junk", m, 7 } }
			db.chars["Bravo"] = "junk"
			db.chars["Charlie"] = { matches = "junk" }
			db.chars[""] = { matches = { match() } }
			db.chars[3] = { matches = { match() } }
			local matches, keys = Account.AllMatches(db)
			assert.are.same({ m }, matches)
			assert.are.same({ "Alpha" }, keys)
		end)
	end)

	describe("Characters", function()
		it("is empty without characters", function()
			assert.are.same({}, Account.Characters(ns.Schema.Defaults()))
			assert.are.same({}, Account.Characters(nil))
		end)

		it("lists every character sorted by key with its counts", function()
			local db = store()
			db.chars["Bravo"].turnins = { turnin(), turnin() }
			assert.are.same({
				{ key = "Alpha-Realm", matches = 2, turnins = 0 },
				{ key = "Bravo", matches = 1, turnins = 2 },
				{ key = "Charlie-Realm", matches = 0, turnins = 0 },
			}, Account.Characters(db))
		end)

		it("counts a character without a matches list as none", function()
			local db = ns.Schema.Defaults()
			db.chars["Alpha"] = {}
			assert.are.same({ { key = "Alpha", matches = 0, turnins = 0 } }, Account.Characters(db))
		end)
	end)

	describe("Scope", function()
		it("returns one character's matches in stored order for the character scope", function()
			local db = store()
			local stored = db.chars["Alpha-Realm"].matches
			local matches, keys, keyOf = Account.Scope(db, "character", "Alpha-Realm")
			assert.are.same({ stored[1], stored[2] }, matches)
			assert.are.equal(stored[1], matches[1])
			assert.are_not.equal(stored, matches)
			assert.are.same({ "Alpha-Realm", "Alpha-Realm" }, keys)
			assert.are.equal("Alpha-Realm", keyOf[stored[2]])
		end)

		it("reads a character keyed without a realm", function()
			local db = store()
			local matches = Account.Scope(db, "character", "Bravo")
			assert.are.same({ db.chars["Bravo"].matches[1] }, matches)
		end)

		it("returns every match for the account scope", function()
			local db = store()
			local matches, keys = Account.Scope(db, "account", "Alpha-Realm")
			local all, allKeys = Account.AllMatches(db)
			assert.are.same(all, matches)
			assert.are.same(allKeys, keys)
		end)

		it("reads any other scope as the character scope", function()
			local db = store()
			for _, scope in ipairs({ "junk", 42 }) do
				assert.are.equal(2, #Account.Scope(db, scope, "Alpha-Realm"))
			end
			assert.are.equal(2, #Account.Scope(db, nil, "Alpha-Realm"))
		end)

		it("has no match for a missing or unknown character", function()
			local db = store()
			for _, key in ipairs({ "Nobody", "", 42 }) do
				local matches, keys, keyOf = Account.Scope(db, "character", key)
				assert.are.same({}, matches)
				assert.are.same({}, keys)
				assert.are.same({}, keyOf)
			end
			assert.are.same({}, (Account.Scope(db, "character", nil)))
			assert.are.same({}, (Account.Scope(db, "character", "Charlie-Realm")))
			assert.are.same({}, (Account.Scope(nil, "account", "Alpha-Realm")))
		end)

		it("leaves the stored records untouched", function()
			local db = store()
			local before = deepCopy(db)
			Account.Scope(db, "character", "Alpha-Realm")
			Account.Scope(db, "account")
			assert.are.same(before, db)
		end)

		it("feeds every statistic unchanged", function()
			local db = store()
			local matches, _, keyOf = Account.Scope(db, "account")
			local summary = ns.Stats.Summarize(matches)
			assert.are.equal(3, summary.games)
			assert.are.equal(1, summary.wins)
			assert.are.equal(1, summary.losses)
			assert.are.equal(1, summary.draws)
			assert.are.equal(2, #ns.Stats.ByMap(matches))
			assert.is_table(ns.Records.Compute(matches))
			assert.is_table(ns.Form.Streaks(matches))
			assert.are.equal(3, #ns.Query.Apply(matches, {}))
			-- The character survives a sort through keyOf.
			local sorted = ns.Query.Sort(matches, "map", false)
			assert.are.equal("Bravo", keyOf[sorted[1]])
		end)
	end)

	describe("AllTurnIns", function()
		it("treats absent turn-in arrays as empty", function()
			local turnins, keys, keyOf = Account.AllTurnIns(store())
			assert.are.same({}, turnins)
			assert.are.same({}, keys)
			assert.are.same({}, keyOf)
			assert.are.same({}, (Account.AllTurnIns(nil)))
		end)

		it("gathers every character's turn-ins in time order, each with its character", function()
			local db = store()
			local a1, a2 = turnin({ at = 100 }), turnin({ at = 300 })
			local b1 = turnin({ at = 200 })
			local untimed = turnin({ at = nil })
			db.chars["Alpha-Realm"].turnins = { a1, untimed, a2 }
			db.chars["Bravo"].turnins = { b1, "junk" }
			db.chars["Charlie-Realm"].turnins = {}
			local before = deepCopy(db)
			local turnins, keys, keyOf = Account.AllTurnIns(db)
			assert.are.same({ a1, b1, a2, untimed }, turnins)
			assert.are.equal(b1, turnins[2])
			assert.are.same({ "Alpha-Realm", "Bravo", "Alpha-Realm", "Alpha-Realm" }, keys)
			assert.are.equal("Bravo", keyOf[b1])
			assert.are.same(before, db)
		end)
	end)

	describe("ScopeTurnIns", function()
		local function withTurnIns()
			local db = store()
			db.chars["Alpha-Realm"].turnins = { turnin({ at = 300 }), turnin({ at = 100 }), "junk" }
			db.chars["Bravo"].turnins = { turnin({ at = 200 }) }
			return db
		end

		it("gives the character's turn-ins in stored order, as a new array", function()
			local db = withTurnIns()
			local list = Account.ScopeTurnIns(db, "character", "Alpha-Realm")
			assert.are.equal(2, #list)
			assert.are.equal(db.chars["Alpha-Realm"].turnins[1], list[1])
			assert.are.equal(db.chars["Alpha-Realm"].turnins[2], list[2])
			assert.are_not.equal(db.chars["Alpha-Realm"].turnins, list)
			assert.are.same(list, Account.ScopeTurnIns(db, nil, "Alpha-Realm"))
		end)

		it("gives every character's turn-ins in time order for the account", function()
			local db = withTurnIns()
			assert.are.same((Account.AllTurnIns(db)), Account.ScopeTurnIns(db, "account", nil))
			assert.are.equal(3, #Account.ScopeTurnIns(db, "account", "Alpha-Realm"))
		end)

		it("is empty without a usable store, key or turnins array", function()
			local db = withTurnIns()
			assert.are.same({}, Account.ScopeTurnIns(nil, "character", "Alpha-Realm"))
			assert.are.same({}, Account.ScopeTurnIns(db, "character", nil))
			assert.are.same({}, Account.ScopeTurnIns(db, "character", "Missing-Realm"))
			assert.are.same({}, Account.ScopeTurnIns(db, "character", "Charlie-Realm"))
		end)
	end)
end)
