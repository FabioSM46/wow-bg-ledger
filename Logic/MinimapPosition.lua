-- Logic/MinimapPosition.lua — where the minimap button sits on the minimap edge.
--
-- Pure layer: no WoW API, no frame, no global. Views/MinimapButton.lua reads the minimap's
-- size, shape and centre and the cursor from the game and hands plain numbers here.
--
-- Angles are in degrees, counter-clockwise from the right (0 right, 90 top, 180 left,
-- 270 bottom), always kept in [0, 360). Offsets are from the minimap's centre, in the
-- minimap's own coordinates (y grows upwards, as SetPoint takes it).
local _, ns = ...

local MinimapPosition = {}
ns.MinimapPosition = MinimapPosition

-- Bottom left, out of the way of the clock, the zoom buttons and the tracking icon.
MinimapPosition.DEFAULT_ANGLE = 225

-- The shapes GetMinimapShape() can report: for each quadrant (1 top right, 2 top left,
-- 3 bottom left, 4 bottom right) whether it is round (true) or square (false). The name
-- says which part is round: "CORNER-TOPLEFT" is a square with a round top left corner,
-- "SIDE-LEFT" a square with a round left side, "TRICORNER-TOPLEFT" round everywhere but
-- the opposite (bottom right) corner. A UI addon that reshapes the minimap reports its
-- shape through that function; an unknown or missing shape is read as round, the game's
-- own minimap.
MinimapPosition.SHAPES = {
	["ROUND"] = { true, true, true, true },
	["SQUARE"] = { false, false, false, false },
	["CORNER-TOPRIGHT"] = { true, false, false, false },
	["CORNER-TOPLEFT"] = { false, true, false, false },
	["CORNER-BOTTOMLEFT"] = { false, false, true, false },
	["CORNER-BOTTOMRIGHT"] = { false, false, false, true },
	["SIDE-TOP"] = { true, true, false, false },
	["SIDE-LEFT"] = { false, true, true, false },
	["SIDE-BOTTOM"] = { false, false, true, true },
	["SIDE-RIGHT"] = { true, false, false, true },
	["TRICORNER-TOPRIGHT"] = { true, true, false, true },
	["TRICORNER-TOPLEFT"] = { true, true, true, false },
	["TRICORNER-BOTTOMLEFT"] = { false, true, true, true },
	["TRICORNER-BOTTOMRIGHT"] = { true, false, true, true },
}

local function finite(value)
	return type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

-- An angle brought into [0, 360). Anything that is not a finite number (nil, a string,
-- NaN, an infinity) gives DEFAULT_ANGLE, so a corrupt setting never hides the button.
function MinimapPosition.Normalize(angle)
	if not finite(angle) then
		return MinimapPosition.DEFAULT_ANGLE
	end
	local normalized = math.fmod(angle, 360)
	if normalized < 0 then
		normalized = normalized + 360
	end
	-- fmod of a value just below a multiple of 360 can round to 360 itself.
	if normalized >= 360 then
		normalized = 0
	end
	return normalized
end

-- The quadrant of an angle: 1 top right, 2 top left, 3 bottom left, 4 bottom right.
local function quadrant(cosine, sine)
	if sine >= 0 then
		return cosine >= 0 and 1 or 2
	end
	return cosine < 0 and 3 or 4
end

-- x, y: the offset of the button's centre from the minimap's centre for an angle, on a
-- circle of the given radius where that quadrant is round, on the edge of the square of
-- half-side radius where it is square. shape is a GetMinimapShape() value or nil.
function MinimapPosition.Offset(angle, radius, shape)
	if not finite(radius) or radius < 0 then
		radius = 0
	end
	local rad = math.rad(MinimapPosition.Normalize(angle))
	local cosine, sine = math.cos(rad), math.sin(rad)
	local corners = MinimapPosition.SHAPES[shape] or MinimapPosition.SHAPES.ROUND
	if corners[quadrant(cosine, sine)] then
		return cosine * radius, sine * radius
	end
	-- On a square edge: the ray from the centre stops where it meets the square, which is
	-- where its larger component reaches the half-side.
	local larger = math.max(math.abs(cosine), math.abs(sine))
	return cosine / larger * radius, sine / larger * radius
end

-- The angle from the minimap's centre (centerX, centerY) to the cursor (cursorX, cursorY),
-- all in the same coordinates. A cursor exactly on the centre, or any value that is not a
-- finite number, gives nil: the caller keeps the angle it had.
function MinimapPosition.AngleFromCursor(cursorX, cursorY, centerX, centerY)
	if not (finite(cursorX) and finite(cursorY) and finite(centerX) and finite(centerY)) then
		return nil
	end
	local dx, dy = cursorX - centerX, cursorY - centerY
	if dx == 0 and dy == 0 then
		return nil
	end
	return MinimapPosition.Normalize(math.deg(math.atan2(dy, dx)))
end
