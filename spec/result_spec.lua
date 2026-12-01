local helper = require("spec.helper")

describe("Result", function()
	local Result

	before_each(function()
		Result = helper.load("Logic/Result.lua").Result
	end)

	describe("Classify", function()
		it("compares the winner with the player's faction", function()
			-- 0 = Horde, 1 = Alliance.
			assert.are.equal("win", Result.Classify(0, "Horde", false))
			assert.are.equal("loss", Result.Classify(1, "Horde", false))
			assert.are.equal("win", Result.Classify(1, "Alliance", false))
			assert.are.equal("loss", Result.Classify(0, "Alliance", false))
		end)

		it("treats a missing leftEarly as not left", function()
			assert.are.equal("win", Result.Classify(0, "Horde"))
			assert.are.equal("loss", Result.Classify(0, "Alliance", nil))
		end)

		it("gives a draw for any other non-nil winner", function()
			for _, faction in ipairs({ "Horde", "Alliance" }) do
				for _, winner in ipairs({ 2, 255, -1, 0.5, "0" }) do
					assert.are.equal("draw", Result.Classify(winner, faction, false))
				end
			end
		end)

		it("gives left when the player left early, whatever the winner", function()
			for _, faction in ipairs({ "Horde", "Alliance" }) do
				for _, winner in ipairs({ 0, 1, 2, 255, -1 }) do
					assert.are.equal("left", Result.Classify(winner, faction, true))
				end
				assert.are.equal("left", Result.Classify(nil, faction, true))
			end
		end)

		it("gives left for an early leave even when the faction is unknown", function()
			assert.are.equal("left", Result.Classify(0, nil, true))
			assert.are.equal("left", Result.Classify(nil, "Neutral", true))
		end)

		it("only counts leftEarly when it is exactly true", function()
			assert.are.equal("win", Result.Classify(0, "Horde", 1))
			assert.are.equal("win", Result.Classify(0, "Horde", "yes"))
		end)

		it("returns nil for a nil winner without an early leave", function()
			assert.is_nil(Result.Classify(nil, "Horde", false))
			assert.is_nil(Result.Classify(nil, "Alliance", nil))
		end)

		it("classifies an end without a winner as a draw, whatever the faction (issue #103)", function()
			for _, faction in ipairs({ "Horde", "Alliance", "Neutral" }) do
				assert.are.equal("draw", Result.Classify(nil, faction, false, true))
			end
			assert.are.equal("draw", Result.Classify(nil, nil, nil, true))
		end)

		it("lets a reported winner and an early leave take precedence over the end", function()
			assert.are.equal("win", Result.Classify(0, "Horde", false, true))
			assert.are.equal("loss", Result.Classify(1, "Horde", false, true))
			assert.are.equal("draw", Result.Classify(2, "Horde", false, true))
			assert.are.equal("left", Result.Classify(nil, "Horde", true, true))
		end)

		it("only counts ended when it is exactly true", function()
			assert.is_nil(Result.Classify(nil, "Horde", false, 1))
			assert.is_nil(Result.Classify(nil, "Horde", false, "yes"))
			assert.is_nil(Result.Classify(nil, "Horde", false, false))
		end)

		it("returns nil for an unknown faction", function()
			for _, winner in ipairs({ 0, 1, 2 }) do
				assert.is_nil(Result.Classify(winner, nil, false))
				-- ipairs stops at nil, so nil is checked above and not in this list.
				for _, faction in ipairs({ "", "Neutral", "horde", 0 }) do
					assert.is_nil(Result.Classify(winner, faction, false))
				end
			end
		end)
	end)

	describe("DEFAULT_MARKS", function()
		it("holds the D3 defaults", function()
			assert.are.same({ win = 3, draw = 1, loss = 1, left = 0 }, Result.DEFAULT_MARKS)
		end)
	end)

	describe("Marks", function()
		it("uses the defaults without settings", function()
			assert.are.equal(3, Result.Marks("win"))
			assert.are.equal(1, Result.Marks("draw", nil))
			assert.are.equal(1, Result.Marks("loss", {}))
			assert.are.equal(0, Result.Marks("left", {}))
		end)

		it("uses the configured values", function()
			local settings = { win = 2, draw = 0, loss = 0.5, left = -1 }
			assert.are.equal(2, Result.Marks("win", settings))
			assert.are.equal(0, Result.Marks("draw", settings))
			assert.are.equal(0.5, Result.Marks("loss", settings))
			assert.are.equal(-1, Result.Marks("left", settings))
		end)

		it("falls back to the default for a missing entry only", function()
			local settings = { win = 4 }
			assert.are.equal(4, Result.Marks("win", settings))
			assert.are.equal(1, Result.Marks("draw", settings))
			assert.are.equal(1, Result.Marks("loss", settings))
			assert.are.equal(0, Result.Marks("left", settings))
		end)

		it("falls back to the default for a non-numeric entry", function()
			local nan = 0 / 0
			local settings = { win = "5", draw = true, loss = {}, left = nan }
			assert.are.equal(3, Result.Marks("win", settings))
			assert.are.equal(1, Result.Marks("draw", settings))
			assert.are.equal(1, Result.Marks("loss", settings))
			assert.are.equal(0, Result.Marks("left", settings))
		end)

		it("falls back to the defaults when the settings are not a table", function()
			for _, settings in ipairs({ 5, "marks", true }) do
				assert.are.equal(3, Result.Marks("win", settings))
				assert.are.equal(0, Result.Marks("left", settings))
			end
		end)

		it("returns nil for a value that is not a result", function()
			assert.is_nil(Result.Marks(nil, { win = 3 }))
			assert.is_nil(Result.Marks("victory", { victory = 9 }))
		end)

		it("does not modify the settings or the defaults", function()
			local settings = { win = "x" }
			Result.Marks("win", settings)
			assert.are.same({ win = "x" }, settings)
			assert.are.same({ win = 3, draw = 1, loss = 1, left = 0 }, Result.DEFAULT_MARKS)
		end)
	end)
end)
