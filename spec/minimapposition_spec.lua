local helper = require("spec.helper")

-- Logic/MinimapPosition.lua: angle to offset on a round or square minimap, cursor to angle.
describe("MinimapPosition", function()
	local MinimapPosition

	before_each(function()
		MinimapPosition = helper.load("Logic/MinimapPosition.lua").MinimapPosition
	end)

	local function near(expected, actual)
		assert.is_true(math.abs(expected - actual) < 1e-9, string.format("expected %s, got %s", expected, actual))
	end

	local function offset(angle, radius, shape, x, y)
		local ox, oy = MinimapPosition.Offset(angle, radius, shape)
		near(x, ox)
		near(y, oy)
	end

	describe("Normalize", function()
		it("keeps an angle in [0, 360)", function()
			assert.are.equal(0, MinimapPosition.Normalize(0))
			assert.are.equal(225, MinimapPosition.Normalize(225))
			assert.are.equal(0, MinimapPosition.Normalize(360))
			assert.are.equal(10, MinimapPosition.Normalize(730))
			assert.are.equal(270, MinimapPosition.Normalize(-90))
			assert.are.equal(350, MinimapPosition.Normalize(-370))
			near(12.5, MinimapPosition.Normalize(372.5))
		end)

		it("gives the default angle for anything that is not a finite number", function()
			for _, value in ipairs({ "90", true, 0 / 0, math.huge, -math.huge }) do
				assert.are.equal(MinimapPosition.DEFAULT_ANGLE, MinimapPosition.Normalize(value))
			end
			assert.are.equal(MinimapPosition.DEFAULT_ANGLE, MinimapPosition.Normalize(nil))
			assert.are.equal(225, MinimapPosition.DEFAULT_ANGLE)
		end)
	end)

	describe("Offset on a round minimap", function()
		it("puts the button on the circle in every quadrant", function()
			local h = math.sqrt(2) / 2 * 80
			offset(0, 80, nil, 80, 0)
			offset(90, 80, nil, 0, 80)
			offset(180, 80, nil, -80, 0)
			offset(270, 80, nil, 0, -80)
			offset(45, 80, "ROUND", h, h)
			offset(135, 80, "ROUND", -h, h)
			offset(225, 80, "ROUND", -h, -h)
			offset(315, 80, "ROUND", h, -h)
		end)

		it("reads an unknown or missing shape as round", function()
			local h = math.sqrt(2) / 2 * 80
			offset(45, 80, "HEXAGON", h, h)
			offset(45, 80, 7, h, h)
		end)

		it("normalizes the angle and uses the default for a corrupt one", function()
			offset(450, 80, nil, 0, 80)
			offset(-90, 80, nil, 0, -80)
			local h = math.sqrt(2) / 2 * 80
			offset(0 / 0, 80, nil, -h, -h)
		end)

		it("collapses to the centre for a radius that is not a usable number", function()
			offset(45, -5, nil, 0, 0)
			offset(45, nil, nil, 0, 0)
		end)
	end)

	describe("Offset on a square minimap", function()
		it("puts the button on the square's edge in every quadrant", function()
			offset(0, 80, "SQUARE", 80, 0)
			offset(90, 80, "SQUARE", 0, 80)
			offset(180, 80, "SQUARE", -80, 0)
			offset(270, 80, "SQUARE", 0, -80)
			-- The diagonals reach the corners.
			offset(45, 80, "SQUARE", 80, 80)
			offset(135, 80, "SQUARE", -80, 80)
			offset(225, 80, "SQUARE", -80, -80)
			offset(315, 80, "SQUARE", 80, -80)
		end)

		it("stops a ray between axis and diagonal where it meets the edge", function()
			local t = math.tan(math.rad(30))
			offset(30, 80, "SQUARE", 80, 80 * t)
			offset(60, 80, "SQUARE", 80 * t, 80)
			offset(210, 80, "SQUARE", -80, -80 * t)
			offset(300, 80, "SQUARE", 80 * t, -80)
		end)
	end)

	describe("Offset on a partly square minimap", function()
		it("is round only in the quadrants the shape names", function()
			local h = math.sqrt(2) / 2 * 80
			-- A square with a round top left corner.
			offset(135, 80, "CORNER-TOPLEFT", -h, h)
			offset(45, 80, "CORNER-TOPLEFT", 80, 80)
			offset(225, 80, "CORNER-TOPLEFT", -80, -80)
			offset(315, 80, "CORNER-TOPLEFT", 80, -80)
			-- Round on the left side only.
			offset(135, 80, "SIDE-LEFT", -h, h)
			offset(225, 80, "SIDE-LEFT", -h, -h)
			offset(45, 80, "SIDE-LEFT", 80, 80)
			-- Round everywhere but the bottom right corner.
			offset(45, 80, "TRICORNER-TOPLEFT", h, h)
			offset(315, 80, "TRICORNER-TOPLEFT", 80, -80)
		end)

		it("knows every shape GetMinimapShape can report", function()
			local count = 0
			for _, corners in pairs(MinimapPosition.SHAPES) do
				count = count + 1
				assert.are.equal(4, #corners)
			end
			assert.are.equal(14, count)
		end)
	end)

	describe("AngleFromCursor", function()
		it("gives the angle from the centre to the cursor in every quadrant", function()
			near(0, MinimapPosition.AngleFromCursor(110, 50, 100, 50))
			near(90, MinimapPosition.AngleFromCursor(100, 60, 100, 50))
			near(180, MinimapPosition.AngleFromCursor(90, 50, 100, 50))
			near(270, MinimapPosition.AngleFromCursor(100, 40, 100, 50))
			near(45, MinimapPosition.AngleFromCursor(110, 60, 100, 50))
			near(135, MinimapPosition.AngleFromCursor(90, 60, 100, 50))
			near(225, MinimapPosition.AngleFromCursor(90, 40, 100, 50))
			near(315, MinimapPosition.AngleFromCursor(110, 40, 100, 50))
		end)

		it("round-trips with Offset on a round minimap", function()
			for angle = 0, 350, 25 do
				local x, y = MinimapPosition.Offset(angle, 75)
				near(angle, MinimapPosition.AngleFromCursor(500 + x, 300 + y, 500, 300))
			end
		end)

		it("gives nil on the centre or for a value that is not a finite number", function()
			assert.is_nil(MinimapPosition.AngleFromCursor(100, 50, 100, 50))
			assert.is_nil(MinimapPosition.AngleFromCursor(nil, 50, 100, 50))
			assert.is_nil(MinimapPosition.AngleFromCursor(110, 50, nil, 50))
			assert.is_nil(MinimapPosition.AngleFromCursor(0 / 0, 50, 100, 50))
			assert.is_nil(MinimapPosition.AngleFromCursor(110, math.huge, 100, 50))
		end)
	end)
end)
