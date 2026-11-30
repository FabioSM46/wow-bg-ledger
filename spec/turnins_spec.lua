local helper = require("spec.helper")

describe("TurnIns", function()
	local TurnIns

	-- Item and faction IDs as WoW Forever reports them (issue #76).
	local AV_MARK, WSG_MARK, AB_MARK = 20560, 20558, 20559
	local STORMPIKE, FROSTWOLF = 730, 729

	before_each(function()
		TurnIns = helper.load({ "Logic/Reputation.lua", "Logic/TurnIns.lua" }).TurnIns
	end)

	local function snapshot(marks, honor, reputation)
		return { marks = marks, honor = honor, reputation = reputation }
	end

	it("refuses to load before Logic/Reputation.lua", function()
		assert.has_error(function()
			helper.load("Logic/TurnIns.lua")
		end)
	end)

	it("lists the three verified battleground marks", function()
		assert.are.same({ AV_MARK, WSG_MARK, AB_MARK }, TurnIns.MARK_ITEM_IDS)
	end)

	it("lists every battleground faction of both sides once, sorted", function()
		assert.are.same({ 509, 510, 729, 730, 889, 890 }, TurnIns.FactionIds())
	end)

	describe("Build", function()
		it("records the marks, honor and reputation of a verified Alterac Valley turn-in", function()
			local before = snapshot({ [AV_MARK] = 3, [WSG_MARK] = 0, [AB_MARK] = 1 }, 13410, { [STORMPIKE] = 40000 })
			local after = snapshot({ [AV_MARK] = 0, [WSG_MARK] = 0, [AB_MARK] = 1 }, 13485, { [STORMPIKE] = 40106 })
			assert.are.same({
				at = 1767500000,
				questId = 8383,
				marks = { [AV_MARK] = 3 },
				honor = 75,
				reputation = { [STORMPIKE] = 106 },
			}, TurnIns.Build(before, after, 8383, 1767500000))
		end)

		it("records several mark types spent at once", function()
			local before = snapshot({ [AV_MARK] = 4, [WSG_MARK] = 2, [AB_MARK] = 1 }, 100, {})
			local after = snapshot({ [AV_MARK] = 3, [WSG_MARK] = 1, [AB_MARK] = 0 }, 400, {})
			local record = TurnIns.Build(before, after, 8000, 10)
			assert.are.same({ [AV_MARK] = 1, [WSG_MARK] = 1, [AB_MARK] = 1 }, record.marks)
			assert.are.equal(300, record.honor)
		end)

		it("records nothing when no mark was spent", function()
			local before = snapshot({ [AV_MARK] = 3 }, 100, { [STORMPIKE] = 10 })
			assert.is_nil(TurnIns.Build(before, snapshot({ [AV_MARK] = 3 }, 200, { [STORMPIKE] = 60 }), 1, 1))
			-- A mark gained (a match won meanwhile) is not a turn-in either.
			assert.is_nil(TurnIns.Build(before, snapshot({ [AV_MARK] = 6 }, 200, {}), 1, 1))
		end)

		it("records nothing when a mark count is unreadable on either side", function()
			local before = snapshot({ [AV_MARK] = 3 }, 100, {})
			assert.is_nil(TurnIns.Build(before, snapshot({}, 175, {}), 1, 1))
			assert.is_nil(TurnIns.Build(snapshot({}, 100, {}), snapshot({ [AV_MARK] = 0 }, 175, {}), 1, 1))
			assert.is_nil(TurnIns.Build(snapshot({ [AV_MARK] = "3" }, 100, {}), snapshot({ [AV_MARK] = 0 }), 1, 1))
			assert.is_nil(TurnIns.Build(nil, nil, 1, 1))
			assert.is_nil(TurnIns.Build("junk", 5, 1, 1))
		end)

		it("keeps the honor nil, never 0, when either reading lacks it", function()
			local spent = function(honorBefore, honorAfter)
				return TurnIns.Build(
					snapshot({ [AV_MARK] = 3 }, honorBefore),
					snapshot({ [AV_MARK] = 0 }, honorAfter),
					1,
					1
				)
			end
			assert.is_nil(spent(nil, 175).honor)
			assert.is_nil(spent(100, nil).honor)
			assert.is_nil(spent(0 / 0, 175).honor)
			-- At the honor cap the game gives nothing: 0 is a real reading.
			assert.are.equal(0, spent(25000, 25000).honor)
		end)

		it("leaves out a faction read on one side only or unchanged, never a 0 gain", function()
			local before = snapshot({ [AV_MARK] = 3 }, 100, { [STORMPIKE] = 500, [FROSTWOLF] = 20, [890] = 7 })
			local after = snapshot({ [AV_MARK] = 0 }, 175, { [STORMPIKE] = 606, [890] = 7, [509] = 3 })
			assert.are.same({ [STORMPIKE] = 106 }, TurnIns.Build(before, after, 1, 1).reputation)
		end)

		it("records no gain, never a negative one, when a reading dropped", function()
			local before = snapshot({ [AV_MARK] = 3 }, 13410, { [STORMPIKE] = 500, [FROSTWOLF] = 900 })
			local after = snapshot({ [AV_MARK] = 0 }, 13000, { [STORMPIKE] = 400, [FROSTWOLF] = 1006 })
			local record = TurnIns.Build(before, after, 8383, 1)
			assert.is_nil(record.honor)
			assert.are.same({ [FROSTWOLF] = 106 }, record.reputation)
		end)

		it("records the plain difference of reputation totals across a standing", function()
			-- Totals as Tracker.ReadReputation reports them: Revered starts at 42000.
			local before = snapshot({ [AV_MARK] = 3 }, 100, { [STORMPIKE] = 41950 })
			local after = snapshot({ [AV_MARK] = 0 }, 175, { [STORMPIKE] = 42056 })
			assert.are.same({ [STORMPIKE] = 106 }, TurnIns.Build(before, after, 8383, 1).reputation)
		end)

		it("records an empty reputation when the game reports none", function()
			local record = TurnIns.Build(snapshot({ [AV_MARK] = 3 }, 100), snapshot({ [AV_MARK] = 0 }, 175), 1, 1)
			assert.are.same({}, record.reputation)
		end)

		it("keeps only a positive numeric quest ID and a numeric time", function()
			local before, after = snapshot({ [AV_MARK] = 3 }), snapshot({ [AV_MARK] = 0 })
			for _, questId in ipairs({ 0, -1, "8383", 0 / 0 }) do
				assert.is_nil(TurnIns.Build(before, after, questId, 1).questId)
			end
			assert.is_nil(TurnIns.Build(before, after, 8383, nil).at)
			assert.is_nil(TurnIns.Build(before, after, 8383, "now").at)
		end)

		it("leaves both readings unchanged", function()
			local before = snapshot({ [AV_MARK] = 3 }, 100, { [STORMPIKE] = 500 })
			local after = snapshot({ [AV_MARK] = 0 }, 175, { [STORMPIKE] = 606 })
			local copies = { helper.copy(before), helper.copy(after) }
			TurnIns.Build(before, after, 8383, 1)
			assert.are.same(copies, { before, after })
		end)

		it("builds a record Logic/TurnInStats.lua sums", function()
			local ns = helper.load({ "Logic/Result.lua", "Logic/Stats.lua", "Logic/TurnInStats.lua" })
			local record = TurnIns.Build(
				snapshot({ [AV_MARK] = 3 }, 100, { [STORMPIKE] = 500 }),
				snapshot({ [AV_MARK] = 0 }, 175, { [STORMPIKE] = 606 }),
				8383,
				1000
			)
			local summary = ns.TurnInStats.Summarize({ record, record })
			assert.are.same(
				{ count = 2, marks = { [AV_MARK] = 6 }, honor = 150, reputation = { [STORMPIKE] = 212 } },
				summary
			)
		end)
	end)
end)
