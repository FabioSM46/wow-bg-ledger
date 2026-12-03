local helper = require("spec.helper")

-- Views/Widgets.lua and Views/Menu.lua: the building blocks every view shares and the list
-- of choices a dropdown opens, against stubbed frames.
describe("Widgets", function()
	local game, ns, Widgets, Menu, parent, loaded

	before_each(function()
		game = helper.stubGame()
		ns = helper.load({ "Core.lua" })
		loaded = #game.frames -- the dispatcher's frame
		helper.load({ "Views/Colors.lua", "Views/Widgets.lua", "Views/Menu.lua" }, ns)
		Widgets, Menu = ns.Widgets, ns.Menu
		parent = game.global("CreateFrame")("Frame", nil, game.global("UIParent"))
	end)

	after_each(function()
		game.setGlobal("GameTooltip", nil)
		game.restore()
	end)

	-- The textures of a widget painted with a colour of ns.Colors.
	local function painted(widget, key)
		local color = { ns.ColorRGBA(key) }
		local out = {}
		for _, region in ipairs(widget.regions) do
			if region.kind == "Texture" and region.color ~= nil then
				local same = true
				for i = 1, 4 do
					same = same and region.color[i] == color[i]
				end
				if same then
					out[#out + 1] = region
				end
			end
		end
		return out
	end

	it("creates nothing when the files load", function()
		assert.are.equal(loaded + 1, #game.frames) -- only the parent this spec made
		assert.is_false(Menu.IsOpen())
		assert.is_nil(Menu.Owner())
	end)

	describe("painting", function()
		it("keeps the alpha without SetColorTexture", function()
			local texture = { calls = {} }
			function texture:SetTexture(path)
				self.calls.texture = path
			end
			function texture:SetVertexColor(r, g, b, a)
				self.calls.vertex = { r, g, b, a }
			end
			function texture:SetAlpha(a)
				self.calls.alpha = a
			end
			Widgets.PaintTexture(texture, "highlight")
			local r, g, b, a = ns.ColorRGBA("highlight")
			assert.are.same({ r, g, b }, texture.calls.vertex)
			assert.are.equal(a, texture.calls.alpha)
			assert.is_true(a < 1)
		end)

		it("gives a font string a font of its own when the template is missing", function()
			local font
			local stub = {
				CreateFontString = function(_, _, _, template)
					if template ~= nil then
						error("no such template")
					end
					return {
						SetFont = function(_, path, size)
							font = { path, size }
						end,
					}
				end,
			}
			assert.is_not_nil(Widgets.FontString(stub, "GameFontMissing"))
			assert.are.equal(12, font[2])
		end)

		it("draws a one-pixel edge on the four sides of a frame", function()
			local edges = Widgets.Border(parent, "border")
			assert.are.equal(4, #edges)
			assert.are.equal(4, #painted(parent, "border"))
			for _, edge in ipairs(edges) do
				assert.are.equal(2, #edge.points)
			end
		end)
	end)

	describe("Caret", function()
		it("is a triangle of plain textures that points down or up", function()
			local caret = Widgets.Caret(parent, "down")
			assert.are.equal("down", caret.direction)
			assert.are.equal(Widgets.CARET_HEIGHT, #caret.rows)
			-- Widest at the top, one pixel at the tip.
			assert.are.equal(Widgets.CARET_WIDTH, caret.rows[1].width)
			assert.are.equal(1, caret.rows[#caret.rows].width)
			caret:SetDirection("up")
			assert.are.equal("up", caret.direction)
			assert.are.equal(1, caret.rows[1].width)
			assert.are.equal(Widgets.CARET_WIDTH, caret.rows[#caret.rows].width)
			-- Anything else points down.
			caret:SetDirection("sideways")
			assert.are.equal("down", caret.direction)
		end)
	end)

	describe("Button", function()
		it("has a background, an edge and a label, and paints itself as selected", function()
			local button = Widgets.Button(parent, 80, 20, "Go")
			assert.are.equal("Go", button.label.text)
			assert.are.same({ 80, 20 }, { button.width, button.height })
			assert.are.equal(1, #painted(button, "button"))
			assert.are.equal(4, #painted(button, "border"))
			assert.is_false(button.active:IsShown())
			button:SetActive(true)
			assert.is_true(button.isActive)
			assert.is_true(button.active:IsShown())
			button:SetActive(false)
			assert.is_false(button.isActive)
			assert.is_false(button.active:IsShown())
		end)

		it("is a tab when flat: no background, and an underline when selected", function()
			local tab = Widgets.Button(parent, 80, 20, "Tab", { flat = true })
			assert.are.equal(0, #painted(tab, "button"))
			assert.are.equal(0, #painted(tab, "border"))
			assert.are.same({ ns.ColorRGBA("accent") }, tab.active.color)
			assert.is_false(tab.active:IsShown())
			tab:SetActive(true)
			assert.is_true(tab.active:IsShown())
		end)

		it("is a dropdown with a caret and the width its list takes", function()
			local dropdown = Widgets.Dropdown(parent, 200, 22)
			assert.are.equal("down", dropdown.caret.direction)
			assert.are.equal(200, dropdown.menuWidth)
			assert.are.equal("", dropdown.label.text)
		end)
	end)

	describe("Segmented", function()
		local picked, control

		before_each(function()
			picked = {}
			control = Widgets.Segmented(parent, {
				{ key = "a", label = "First", width = 60 },
				{ key = "b", label = "Second" },
				{ key = "c", label = "Third" },
			}, {
				width = 50,
				onSelect = function(key)
					picked[#picked + 1] = key
				end,
			})
		end)

		it("joins its buttons edge to edge", function()
			assert.are.same({ "a", "b", "c" }, control.order)
			assert.are.equal(60, control.buttons.a.width)
			assert.are.equal(50, control.buttons.b.width)
			-- Each button starts on the last pixel of the one before it.
			assert.are.equal(59, select(4, control.buttons.b:GetPoint(1)))
			assert.are.equal(108, select(4, control.buttons.c:GetPoint(1)))
			assert.are.equal(158, control.width)
		end)

		it("selects exactly one choice, and a click reports it", function()
			control:Select("b")
			assert.are.equal("b", control.selected)
			assert.is_true(control.buttons.b.isActive)
			assert.is_false(control.buttons.a.isActive)
			assert.are.same({}, picked) -- Select paints only

			control.buttons.c.scripts.OnClick(control.buttons.c)
			assert.are.same({ "c" }, picked)
			assert.is_true(control.buttons.c.isActive)
			assert.is_false(control.buttons.b.isActive)
		end)

		it("hides and shows as one", function()
			control:Hide()
			assert.is_false(control.buttons.a:IsVisible())
			control:Show()
			assert.is_true(control.buttons.a:IsVisible())
		end)
	end)

	describe("Section", function()
		it("places a title over a line, with a note at the right end", function()
			local section = Widgets.Section(parent, "By map")
			assert.is_false(section.label:IsShown())
			section:SetNote("Honor now: 5")
			section:Place(10, 40, 300)
			assert.are.equal("By map", section.label.text)
			assert.is_true(section.label:IsShown())
			assert.are.same({ "TOPLEFT", parent, "TOPLEFT", 10, -40 }, { section.label:GetPoint(1) })
			assert.are.same({ 300, 1 }, { section.rule.width, section.rule.height })
			assert.are.same({ "TOPRIGHT", parent, "TOPLEFT", 310, -40 }, { section.note:GetPoint(1) })
			assert.are.equal("Honor now: 5", section.note.text)
			section:SetText("By day")
			assert.are.equal("By day", section.label.text)
			section:SetNote(nil)
			assert.are.equal("", section.note.text)
			section:Hide()
			assert.is_false(section.label:IsShown())
			assert.is_false(section.rule:IsShown())
		end)
	end)

	describe("Table", function()
		local rows

		before_each(function()
			rows = {
				{
					label = "Map",
					cells = { { text = "Games", color = "muted" }, { text = "W", color = "muted" } },
					header = true,
				},
				{ label = "Alpha", cells = { { text = "3", color = "text" }, { text = "2", color = "win" } } },
				{ label = "...and 2 more maps", cells = {}, fold = true },
			}
		end)

		it("draws a label and right-aligned cells per row and returns the height", function()
			local grid = Widgets.Table(parent, { labelWidth = 100, columnWidth = 40, columns = 2, lineHeight = 16 })
			assert.are.equal(180, grid.width)
			assert.are.equal(48, grid:Draw(rows, 5, 20))
			local line = grid.lines[2]
			assert.are.equal("Alpha", line.label.text)
			assert.are.same({ "TOPLEFT", parent, "TOPLEFT", 5, -36 }, { line.label:GetPoint(1) })
			assert.are.equal("2", line.cells[2].text)
			assert.are.same({ "TOPLEFT", parent, "TOPLEFT", 145, -36 }, { line.cells[2]:GetPoint(1) })
			-- The header is underlined; the fold line has no cells.
			assert.is_true(grid.rule:IsShown())
			assert.is_false(grid.lines[3].cells[1]:IsShown())
			assert.is_true(grid.lines[3].label:IsShown())
		end)

		it("takes one width per column", function()
			local grid = Widgets.Table(parent, { labelWidth = 100, columnWidths = { 50, 30 } })
			assert.are.equal(2, grid.columns)
			assert.are.equal(180, grid.width)
			grid:Draw(rows, 0, 0)
			assert.are.equal(150, select(4, grid.lines[2].cells[2]:GetPoint(1)))
		end)

		it("hides the lines left over by a shorter redraw, and everything on Hide", function()
			local grid = Widgets.Table(parent, { columns = 2 })
			grid:Draw(rows, 0, 0)
			grid:Draw({ rows[2] }, 0, 0)
			assert.is_true(grid.lines[1].label:IsShown())
			assert.are.equal("Alpha", grid.lines[1].label.text)
			assert.is_false(grid.lines[2].label:IsShown())
			assert.is_false(grid.lines[3].label:IsShown())
			assert.is_false(grid.rule:IsShown()) -- no header, no underline
			grid:Hide()
			assert.is_false(grid.lines[1].label:IsShown())
		end)
	end)

	describe("tooltip", function()
		it("does nothing on a client without one", function()
			Widgets.ShowTip(parent, "Title", { { "a", "b" } })
			Widgets.HideTip(parent)
			assert.are.same({}, game.errors)
		end)

		it("shows a title, pairs and sentences, and hides only its own", function()
			local tip = { lines = {} }
			function tip.SetOwner(_, owner, anchor)
				tip.owner, tip.anchor = owner, anchor
			end
			function tip.ClearLines()
				tip.lines = {}
			end
			function tip.AddLine(_, text)
				tip.lines[#tip.lines + 1] = text
			end
			function tip.AddDoubleLine(_, left, right)
				tip.lines[#tip.lines + 1] = left .. "=" .. right
			end
			function tip.Show()
				tip.shown = true
			end
			function tip.Hide()
				tip.shown = false
			end
			function tip.IsOwned(_, owner)
				return tip.owner == owner
			end
			game.setGlobal("GameTooltip", tip)
			Widgets.ShowTip(parent, "Title", { { "Result", "Win" }, "A sentence." }, "ANCHOR_TOP")
			assert.are.same({ "Title", "Result=Win", "A sentence." }, tip.lines)
			assert.are.equal("ANCHOR_TOP", tip.anchor)
			assert.is_true(tip.shown)
			Widgets.HideTip({})
			assert.is_true(tip.shown)
			Widgets.HideTip(parent)
			assert.is_false(tip.shown)
			-- Without AddDoubleLine a pair is one line.
			tip.AddDoubleLine = nil
			Widgets.ShowTip(parent, "Title", { { "Result", "Win" } })
			assert.are.same({ "Title", "Result: Win" }, tip.lines)
			assert.are.equal("ANCHOR_RIGHT", tip.anchor)
		end)
	end)

	describe("Menu", function()
		local anchor, picked

		local function lines()
			local out = {}
			for _, frame in ipairs(game.frames) do
				if frame.kind == "Button" and frame.mark ~= nil and frame:IsVisible() then
					out[#out + 1] = frame
				end
			end
			return out
		end

		local function items()
			return {
				{ value = false, text = "All", checked = true },
				{ value = "win", text = "Win", color = "win" },
				{ value = "loss", text = "Loss", color = "loss" },
			}
		end

		before_each(function()
			anchor = Widgets.Dropdown(parent, 150, 22)
			picked = {}
		end)

		local function onPick(value)
			picked[#picked + 1] = value
		end

		it("lists every choice under its anchor, the current one marked", function()
			Menu.Open(anchor, items(), onPick, 150)
			assert.is_true(Menu.IsOpen())
			assert.are.equal(anchor, Menu.Owner())
			local shown = lines()
			assert.are.equal(3, #shown)
			assert.are.equal("All", shown[1].label.text)
			assert.is_true(shown[1].mark:IsShown())
			assert.is_false(shown[2].mark:IsShown())
			local popup = shown[1].parent
			assert.are.same({ "TOPLEFT", anchor, "BOTTOMLEFT", 0, -2 }, { popup:GetPoint(1) })
			assert.are.same({ 150, 3 * Menu.ITEM_HEIGHT + 2 * Menu.PADDING }, { popup.width, popup.height })
		end)

		it("closes on a pick and then reports the value, false included", function()
			Menu.Open(anchor, items(), function(value)
				assert.is_false(Menu.IsOpen()) -- closed before the choice is applied
				onPick(value)
			end, 150)
			local shown = lines()
			shown[3].scripts.OnClick(shown[3])
			assert.are.same({ "loss" }, picked)
			assert.is_nil(Menu.Owner())

			Menu.Open(anchor, items(), onPick, 150)
			shown = lines()
			shown[1].scripts.OnClick(shown[1])
			assert.are.same({ "loss", false }, picked)
		end)

		it("closes on a click anywhere else, picking nothing", function()
			Menu.Open(anchor, items(), onPick, 150)
			local catcher = lines()[1].parent.parent
			assert.are.equal(game.global("UIParent"), catcher.parent)
			catcher.scripts.OnMouseDown(catcher)
			assert.is_false(Menu.IsOpen())
			assert.are.same({}, picked)
			assert.are.equal(0, #lines())
		end)

		it("toggles for the same anchor and moves to another one", function()
			local other = Widgets.Dropdown(parent, 150, 22)
			Menu.Toggle(anchor, items(), onPick, 150)
			assert.is_true(Menu.IsOpen())
			Menu.Toggle(anchor, items(), onPick, 150)
			assert.is_false(Menu.IsOpen())
			Menu.Toggle(anchor, items(), onPick, 150)
			Menu.Toggle(other, items(), onPick, 150)
			assert.is_true(Menu.IsOpen())
			assert.are.equal(other, Menu.Owner())
		end)

		it("reuses its lines, hides the ones a shorter list leaves over and keeps a minimum width", function()
			Menu.Open(anchor, items(), onPick, 150)
			local frames = #game.frames
			Menu.Open(anchor, { { value = 1, text = "Only" } }, onPick, 10)
			assert.are.equal(frames, #game.frames)
			local shown = lines()
			assert.are.equal(1, #shown)
			assert.are.equal("Only", shown[1].label.text)
			assert.is_false(shown[1].mark:IsShown())
			assert.are.equal(Menu.MIN_WIDTH, shown[1].parent.width)
			-- No list at all is an empty box, not an error.
			Menu.Open(anchor, nil, onPick)
			assert.are.equal(0, #lines())
			Menu.Close()
			Menu.Close()
			assert.are.same({}, game.errors)
		end)
	end)
end)
