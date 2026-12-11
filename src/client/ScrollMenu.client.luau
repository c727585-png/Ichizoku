-- Naruto-style summoning scroll side menu.
-- Only the player with ALLOWED_USER_ID can open it, with the M key.
-- Everyone else: this script exits immediately and no GUI is ever created.

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")

local ALLOWED_USER_ID = 1183885868
local TOGGLE_KEY = Enum.KeyCode.M

local player = Players.LocalPlayer
if player.UserId ~= ALLOWED_USER_ID then
	return
end

---------------------------------------------------------------------------
-- Layout / colors
---------------------------------------------------------------------------
local PANEL_W, PANEL_H = 440, 240
local ROLL_W = 58
local EDGE_MARGIN = 14

local TAN = Color3.fromRGB(196, 171, 139)
local CREAM = Color3.fromRGB(244, 238, 224)
local INK = Color3.fromRGB(78, 54, 46)
local GREEN = Color3.fromRGB(72, 112, 96)
local GREEN_DARK = Color3.fromRGB(44, 76, 64)
local GREEN_LIGHT = Color3.fromRGB(104, 146, 126)
local RED = Color3.fromRGB(178, 84, 92)
local GOLD = Color3.fromRGB(208, 152, 60)
local CAP = Color3.fromRGB(52, 50, 54)
local FROG = Color3.fromRGB(74, 110, 84)
local TADPOLE = Color3.fromRGB(214, 150, 138)

local function make(className, props, parent)
	local inst = Instance.new(className)
	for key, value in pairs(props) do
		inst[key] = value
	end
	inst.Parent = parent
	return inst
end

local function corner(parent, radius)
	return make("UICorner", { CornerRadius = radius }, parent)
end

local function stroke(parent, color, thickness)
	return make("UIStroke", { Color = color, Thickness = thickness, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, parent)
end

local function block(parent, name, pos, size, color)
	return make("Frame", {
		Name = name,
		Position = pos,
		Size = size,
		BackgroundColor3 = color,
		BorderSizePixel = 0,
	}, parent)
end

---------------------------------------------------------------------------
-- Little decorations (no lettering): frogs, tadpoles, paw prints
---------------------------------------------------------------------------
local function makeFrog(parent, centerX, centerY)
	local frog = make("Frame", {
		Name = "Frog",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(centerX, 0, 0, centerY),
		Size = UDim2.fromOffset(30, 20),
		BackgroundTransparency = 1,
	}, parent)

	local body = block(frog, "Body", UDim2.fromOffset(2, 6), UDim2.fromOffset(26, 14), FROG)
	corner(body, UDim.new(0.5, 0))
	for _, x in ipairs({ 1, 17 }) do
		local eye = block(frog, "Eye", UDim2.fromOffset(x, 0), UDim2.fromOffset(12, 12), FROG)
		corner(eye, UDim.new(1, 0))
		local white = block(eye, "White", UDim2.fromOffset(2, 2), UDim2.fromOffset(8, 8), CREAM)
		corner(white, UDim.new(1, 0))
		local pupil = block(white, "Pupil", UDim2.fromOffset(2, 2), UDim2.fromOffset(4, 4), INK)
		corner(pupil, UDim.new(1, 0))
	end
	return frog
end

local function makeTadpole(parent, centerX, centerY)
	local tadpole = make("Frame", {
		Name = "Tadpole",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(centerX, 0, 0, centerY),
		Size = UDim2.fromOffset(34, 14),
		BackgroundTransparency = 1,
	}, parent)

	local head = block(tadpole, "Head", UDim2.fromOffset(0, 1), UDim2.fromOffset(13, 12), TADPOLE)
	corner(head, UDim.new(1, 0))
	local tail = block(tadpole, "Tail", UDim2.fromOffset(10, 5), UDim2.fromOffset(24, 5), TADPOLE)
	corner(tail, UDim.new(1, 0))
	tail.Rotation = -6
	return tadpole
end

local function makePaw(parent, centerX)
	local paw = make("Frame", {
		Name = "Paw",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(centerX, 0, 1, -8),
		Size = UDim2.fromOffset(34, 14),
		BackgroundTransparency = 1,
	}, parent)
	local xs = { 0.06, 0.28, 0.5, 0.72, 0.94 }
	local ys = { 0.55, 0.2, 0.0, 0.2, 0.55 }
	for i = 1, 5 do
		local dot = block(paw, "Toe", UDim2.new(xs[i], -2.5, ys[i], 0), UDim2.fromOffset(5, 5), INK)
		corner(dot, UDim.new(1, 0))
	end
	return paw
end

---------------------------------------------------------------------------
-- Build the scroll
---------------------------------------------------------------------------
local gui = make("ScreenGui", {
	Name = "ScrollMenu",
	ResetOnSpawn = false,
	DisplayOrder = 50,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
}, player:WaitForChild("PlayerGui"))

local closedPos = UDim2.new(0, -(PANEL_W + 30), 0.5, 0)
local openPos = UDim2.new(0, EDGE_MARGIN, 0.5, 0)

local root = make("Frame", {
	Name = "Scroll",
	AnchorPoint = Vector2.new(0, 0.5),
	Position = closedPos,
	Size = UDim2.fromOffset(PANEL_W, PANEL_H),
	BackgroundTransparency = 1,
}, gui)

-- parchment (sits behind the roll)
local parch = block(root, "Parchment", UDim2.fromOffset(ROLL_W - 10, 12), UDim2.fromOffset(PANEL_W - ROLL_W + 10, PANEL_H - 24), TAN)
corner(parch, UDim.new(0, 4))
stroke(parch, Color3.fromRGB(112, 88, 70), 2)

-- decorated strips along the top and bottom edges
local STRIP_H = 34
local topStrip = make("Frame", { Name = "TopStrip", Position = UDim2.fromOffset(10, 0), Size = UDim2.new(1, -10, 0, STRIP_H), BackgroundTransparency = 1 }, parch)
local bottomStrip = make("Frame", { Name = "BottomStrip", AnchorPoint = Vector2.new(0, 1), Position = UDim2.new(0, 10, 1, 0), Size = UDim2.new(1, -10, 0, STRIP_H), BackgroundTransparency = 1 }, parch)
local slots = {
	{ 0.13, makeTadpole },
	{ 0.37, makeFrog },
	{ 0.63, makeTadpole },
	{ 0.87, makeFrog },
}
for _, slot in ipairs(slots) do
	slot[2](topStrip, slot[1], STRIP_H / 2)
	slot[2](bottomStrip, slot[1], STRIP_H / 2)
end

-- the paper itself: five tall columns, each ending in paw prints
local paper = block(parch, "Paper", UDim2.new(0, 14, 0, STRIP_H), UDim2.new(1, -24, 1, -STRIP_H * 2), CREAM)
stroke(paper, INK, 1.5)

local COLUMNS = 5
local columns = make("Frame", { Name = "Columns", Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1 }, paper)
for i = 1, COLUMNS do
	local col = make("Frame", {
		Name = "Column" .. i,
		Position = UDim2.fromScale((i - 1) / COLUMNS, 0),
		Size = UDim2.fromScale(1 / COLUMNS, 1),
		BackgroundTransparency = 1,
	}, columns)
	makePaw(col, 0.5)

	-- first column: the words read top to bottom
	if i == 1 then
		local WORDS = { "Rock", "Lee", "Style" }
		local list = make("Frame", {
			Name = "Words",
			Position = UDim2.new(0, 0, 0, 8),
			Size = UDim2.new(1, -2, 1, -40),
			BackgroundTransparency = 1,
		}, col)
		make("UIListLayout", {
			FillDirection = Enum.FillDirection.Vertical,
			HorizontalAlignment = Enum.HorizontalAlignment.Center,
			VerticalAlignment = Enum.VerticalAlignment.Center,
			SortOrder = Enum.SortOrder.LayoutOrder,
			Padding = UDim.new(0, 2),
		}, list)
		for index, word in ipairs(WORDS) do
			local label = make("TextLabel", {
				Name = word,
				LayoutOrder = index,
				Size = UDim2.new(1, -8, 0, 30),
				BackgroundTransparency = 1,
				Text = word,
				Font = Enum.Font.PermanentMarker,
				TextColor3 = INK,
				TextScaled = true,
			}, list)
			make("UITextSizeConstraint", { MaxTextSize = 24 }, label)
		end

		-- Clicking the words equips / unequips the Rock Lee combat style.
		-- (The server decides; it only ever grants it to the allowed user.)
		local leeButton = make("TextButton", {
			Name = "RockLeeButton",
			Position = UDim2.new(0, 0, 0, 8),
			Size = UDim2.new(1, -2, 1, -40),
			BackgroundTransparency = 1,
			Text = "",
			AutoButtonColor = false,
			ZIndex = 5,
		}, col)
		local equippedMark = block(col, "EquippedMark", UDim2.new(0, 3, 0.5, -30), UDim2.fromOffset(3, 52), RED)
		corner(equippedMark, UDim.new(1, 0))
		equippedMark.Visible = false

		local function refreshLeeLook(hovering)
			local equipped = player:GetAttribute("CombatStyle") == "RockLee"
			equippedMark.Visible = equipped
			for _, child in ipairs(list:GetChildren()) do
				if child:IsA("TextLabel") then
					child.TextColor3 = (hovering or equipped) and RED or INK
				end
			end
		end
		leeButton.MouseEnter:Connect(function()
			refreshLeeLook(true)
		end)
		leeButton.MouseLeave:Connect(function()
			refreshLeeLook(false)
		end)
		player:GetAttributeChangedSignal("CombatStyle"):Connect(function()
			refreshLeeLook(false)
		end)
		leeButton.Activated:Connect(function()
			local leeRemotes = game:GetService("ReplicatedStorage"):FindFirstChild("LeeStyleRemotes")
			local styleRemote = leeRemotes and leeRemotes:FindFirstChild("Style")
			if styleRemote then
				styleRemote:FireServer("Toggle")
			end
		end)
		refreshLeeLook(false)
	end
	if i < COLUMNS then
		block(col, "Divider", UDim2.new(1, -1, 0, 0), UDim2.new(0, 2, 1, 0), INK)
	end
end

-- the rolled-up end of the scroll on the left
local roll = make("Frame", { Name = "Roll", Size = UDim2.fromOffset(ROLL_W, PANEL_H), BackgroundTransparency = 1 }, root)

local function rollPiece(name, y, h, color, radius)
	local piece = block(roll, name, UDim2.fromOffset(0, y), UDim2.fromOffset(ROLL_W, h), color)
	corner(piece, UDim.new(0, radius))
	return piece
end

local KNOB_H, CAP_H, BAND_H = 10, 30, 7
local bodyTop = KNOB_H + CAP_H + BAND_H - 2
local bodyH = PANEL_H - bodyTop * 2

local knobTop = block(roll, "KnobTop", UDim2.fromOffset(ROLL_W / 2 - 12, 0), UDim2.fromOffset(24, KNOB_H + 2), CAP)
corner(knobTop, UDim.new(0, 4))
local knobBottom = block(roll, "KnobBottom", UDim2.fromOffset(ROLL_W / 2 - 12, PANEL_H - KNOB_H - 2), UDim2.fromOffset(24, KNOB_H + 2), CAP)
corner(knobBottom, UDim.new(0, 4))

local capTop = rollPiece("CapTop", KNOB_H, CAP_H, RED, 8)
capTop.Position = UDim2.fromOffset(4, KNOB_H)
capTop.Size = UDim2.fromOffset(ROLL_W - 8, CAP_H)
local capBottom = rollPiece("CapBottom", PANEL_H - KNOB_H - CAP_H, CAP_H, RED, 8)
capBottom.Position = UDim2.fromOffset(4, PANEL_H - KNOB_H - CAP_H)
capBottom.Size = UDim2.fromOffset(ROLL_W - 8, CAP_H)

local bandTop = rollPiece("BandTop", KNOB_H + CAP_H - 2, BAND_H, GOLD, 3)
bandTop.Position = UDim2.fromOffset(1, KNOB_H + CAP_H - 2)
bandTop.Size = UDim2.fromOffset(ROLL_W - 2, BAND_H)
local bandBottom = rollPiece("BandBottom", PANEL_H - KNOB_H - CAP_H - BAND_H + 2, BAND_H, GOLD, 3)
bandBottom.Position = UDim2.fromOffset(1, PANEL_H - KNOB_H - CAP_H - BAND_H + 2)
bandBottom.Size = UDim2.fromOffset(ROLL_W - 2, BAND_H)

local body = rollPiece("Body", bodyTop, bodyH, GREEN, 4)
body.Position = UDim2.fromOffset(6, bodyTop)
body.Size = UDim2.fromOffset(ROLL_W - 12, bodyH)
make("UIGradient", {
	Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, GREEN_DARK),
		ColorSequenceKeypoint.new(0.4, GREEN_LIGHT),
		ColorSequenceKeypoint.new(1, GREEN_DARK),
	}),
}, body)
stroke(body, INK, 1.5)

-- soft highlight on the red caps so the roll reads as a cylinder
for _, cap in ipairs({ capTop, capBottom }) do
	make("UIGradient", {
		Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.fromRGB(130, 56, 66)),
			ColorSequenceKeypoint.new(0.4, Color3.fromRGB(214, 118, 120)),
			ColorSequenceKeypoint.new(1, Color3.fromRGB(130, 56, 66)),
		}),
	}, cap)
	stroke(cap, INK, 1.5)
end

---------------------------------------------------------------------------
-- Open / close with M
---------------------------------------------------------------------------
local isOpen = false
local activeTween = nil

local OPEN_INFO = TweenInfo.new(0.4, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
local CLOSE_INFO = TweenInfo.new(0.28, Enum.EasingStyle.Quint, Enum.EasingDirection.In)

local function setOpen(state)
	isOpen = state
	if activeTween then
		activeTween:Cancel()
	end
	activeTween = TweenService:Create(root, state and OPEN_INFO or CLOSE_INFO, {
		Position = state and openPos or closedPos,
	})
	activeTween:Play()
end

UserInputService.InputBegan:Connect(function(input, gameProcessed)
	if gameProcessed then
		return -- ignore while typing in chat, etc.
	end
	if input.KeyCode == TOGGLE_KEY then
		setOpen(not isOpen)
	end
end)
