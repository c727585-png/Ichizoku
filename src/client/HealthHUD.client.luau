--[[
	Bottom-center green health HUD.
	Reads the local Humanoid (server-authoritative) and smoothly animates the bar
	towards the real value. Shows current / max health.
]]

local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local Debris = game:GetService("Debris")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local GuiService = game:GetService("GuiService")

local Remotes = ReplicatedStorage:WaitForChild("CombatRemotes")
local Damaged = Remotes:WaitForChild("Damaged")
local CombatTag = Remotes:WaitForChild("CombatTag")
local Config = require(ReplicatedStorage:WaitForChild("CombatConfig"))

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local function make(className, props, parent)
	local inst = Instance.new(className)
	for key, value in pairs(props) do
		inst[key] = value
	end
	if parent then
		inst.Parent = parent
	end
	return inst
end

local gui = make("ScreenGui", {
	Name = "VairothHUD",
	ResetOnSpawn = false,
	IgnoreGuiInset = true,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	DisplayOrder = 5,
}, playerGui)

local vignette = make("Frame", {
	Name = "DamageVignette",
	Size = UDim2.fromScale(1, 1),
	BackgroundColor3 = Color3.fromRGB(255, 40, 60),
	BackgroundTransparency = 1,
	ZIndex = 0,
}, gui)
vignette.Active = false

-- Top-center combat tag indicator. ScreenGui children are drawn from the
-- top of the device screen, above the viewport, so offset by the GUI inset.
local tagRoot = make("Frame", {
	Name = "CombatTag",
	AnchorPoint = Vector2.new(0.5, 0),
	Position = UDim2.new(0.5, 0, 0, 12),
	Size = UDim2.fromOffset(252, 36),
	BackgroundColor3 = Color3.fromRGB(40, 10, 14),
	BackgroundTransparency = 0.15,
	Visible = false,
	ZIndex = 20,
}, gui)
make("UICorner", { CornerRadius = UDim.new(0, 10) }, tagRoot)
make("UIStroke", {
	Color = Color3.fromRGB(255, 92, 92),
	Thickness = 1.4,
	Transparency = 0.1,
	ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
}, tagRoot)
make("Frame", {
	Name = "Accent",
	BackgroundColor3 = Color3.fromRGB(255, 78, 78),
	BorderSizePixel = 0,
	Size = UDim2.new(0, 3, 0, 18),
	Position = UDim2.new(0, 14, 0.5, -9),
	ZIndex = 21,
}, tagRoot)
make("TextLabel", {
	Name = "TagTitle",
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(0, 0.5),
	Position = UDim2.new(0, 26, 0.5, 0),
	Size = UDim2.new(0, 170, 0, 20),
	Font = Enum.Font.GothamBlack,
	TextSize = 13,
	TextXAlignment = Enum.TextXAlignment.Left,
	TextColor3 = Color3.fromRGB(255, 228, 228),
	Text = "COMBAT TAGGED",
	TextStrokeTransparency = 0.65,
	TextStrokeColor3 = Color3.fromRGB(35, 0, 6),
	ZIndex = 21,
}, tagRoot)
local tagTimer = make("TextLabel", {
	Name = "TagTimer",
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(1, 0.5),
	Position = UDim2.new(1, -14, 0.5, 0),
	Size = UDim2.new(0, 64, 0, 20),
	Font = Enum.Font.GothamBlack,
	TextSize = 15,
	TextXAlignment = Enum.TextXAlignment.Right,
	TextColor3 = Color3.fromRGB(255, 128, 120),
	Text = "1:00",
	ZIndex = 21,
}, tagRoot)

-- Bottom center, just above the bottom edge.
local root = make("Frame", {
	Name = "HealthRoot",
	AnchorPoint = Vector2.new(0.5, 1),
	Position = UDim2.new(0.5, 0, 1, -22),
	Size = UDim2.new(0, 360, 0, 64),
	BackgroundTransparency = 1,
	ZIndex = 1,
}, gui)

make("TextLabel", {
	Name = "PlayerName",
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(0.5, 0),
	Position = UDim2.new(0.5, 0, 0, 0),
	Size = UDim2.new(0, 340, 0, 16),
	Font = Enum.Font.GothamBlack,
	TextSize = 12,
	TextXAlignment = Enum.TextXAlignment.Center,
	TextColor3 = Color3.fromRGB(198, 255, 214),
	Text = string.upper(player.DisplayName),
	TextStrokeTransparency = 0.55,
	TextStrokeColor3 = Color3.fromRGB(6, 30, 14),
	ZIndex = 2,
}, root)

local bar = make("Frame", {
	Name = "Bar",
	AnchorPoint = Vector2.new(0.5, 0),
	Position = UDim2.new(0.5, 0, 0, 24),
	Size = UDim2.new(0, 340, 0, 24),
	BackgroundColor3 = Color3.fromRGB(10, 26, 16),
	BackgroundTransparency = 0.12,
	ClipsDescendants = true,
	ZIndex = 2,
}, root)

make("UICorner", { CornerRadius = UDim.new(0, 9) }, bar)

local stroke = make("UIStroke", {
	Color = Color3.fromRGB(74, 222, 128),
	Thickness = 1.6,
	Transparency = 0.25,
	ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
}, bar)

local ghost = make("Frame", {
	Name = "Ghost",
	BackgroundColor3 = Color3.fromRGB(190, 255, 205),
	BackgroundTransparency = 0.55,
	Size = UDim2.fromScale(1, 1),
	ZIndex = 2,
}, bar)
make("UICorner", { CornerRadius = UDim.new(0, 9) }, ghost)

local fill = make("Frame", {
	Name = "Fill",
	BackgroundColor3 = Color3.fromRGB(34, 197, 94),
	Size = UDim2.fromScale(1, 1),
	ZIndex = 3,
}, bar)
make("UICorner", { CornerRadius = UDim.new(0, 9) }, fill)

make("UIGradient", {
	Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, Color3.fromRGB(21, 152, 70)),
		ColorSequenceKeypoint.new(0.55, Color3.fromRGB(40, 205, 100)),
		ColorSequenceKeypoint.new(1, Color3.fromRGB(122, 240, 156)),
	}),
}, fill)

make("Frame", {
	Name = "Gloss",
	BackgroundColor3 = Color3.fromRGB(255, 255, 255),
	BackgroundTransparency = 0.84,
	Size = UDim2.new(1, 0, 0, 8),
	ZIndex = 4,
}, bar)

local hpText = make("TextLabel", {
	Name = "HPText",
	BackgroundTransparency = 1,
	Size = UDim2.fromScale(1, 1),
	Font = Enum.Font.GothamBlack,
	TextSize = 15,
	TextColor3 = Color3.fromRGB(255, 255, 255),
	Text = "100/100",
	TextStrokeTransparency = 0.35,
	TextStrokeColor3 = Color3.fromRGB(8, 40, 20),
	ZIndex = 5,
}, bar)

-- Bottom-left ability slot for the Stage One Ribcage. All state comes from
-- server-set attributes on the character, so the cooldown cannot be shortened
-- or reset locally.
local abilityRoot = make("Frame", {
	Name = "RibcageAbility",
	AnchorPoint = Vector2.new(0, 1),
	Position = UDim2.new(0, 24, 1, -22),
	Size = UDim2.fromOffset(212, 60),
	BackgroundColor3 = Color3.fromRGB(24, 13, 38),
	BackgroundTransparency = 0.16,
	Visible = false,
	ZIndex = 6,
}, gui)
make("UICorner", { CornerRadius = UDim.new(0, 10) }, abilityRoot)
local abilityStroke = make("UIStroke", {
	Color = Color3.fromRGB(158, 96, 246),
	Thickness = 1.4,
	Transparency = 0.15,
	ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
}, abilityRoot)

local keyBadge = make("Frame", {
	Name = "Key",
	Position = UDim2.new(0, 10, 0.5, -13),
	Size = UDim2.fromOffset(26, 26),
	BackgroundColor3 = Color3.fromRGB(90, 46, 158),
	BackgroundTransparency = 0.08,
	ZIndex = 7,
}, abilityRoot)
make("UICorner", { CornerRadius = UDim.new(0, 6) }, keyBadge)
make("TextLabel", {
	BackgroundTransparency = 1,
	Size = UDim2.fromScale(1, 1),
	Font = Enum.Font.GothamBlack,
	TextSize = 13,
	TextColor3 = Color3.fromRGB(238, 224, 255),
	Text = "E",
	ZIndex = 8,
}, keyBadge)

make("TextLabel", {
	Name = "Title",
	BackgroundTransparency = 1,
	Position = UDim2.new(0, 44, 0, 7),
	Size = UDim2.new(0, 158, 0, 14),
	Font = Enum.Font.GothamBold,
	TextSize = 10,
	TextXAlignment = Enum.TextXAlignment.Left,
	TextColor3 = Color3.fromRGB(190, 162, 228),
	Text = "STAGE ONE  -  RIBCAGE",
	ZIndex = 7,
}, abilityRoot)

local abilityStatus = make("TextLabel", {
	Name = "Status",
	BackgroundTransparency = 1,
	Position = UDim2.new(0, 44, 0, 21),
	Size = UDim2.new(0, 158, 0, 20),
	Font = Enum.Font.GothamBlack,
	TextSize = 15,
	TextXAlignment = Enum.TextXAlignment.Left,
	TextColor3 = Color3.fromRGB(214, 176, 255),
	Text = "READY",
	ZIndex = 7,
}, abilityRoot)

local abilityTrack = make("Frame", {
	Name = "CooldownTrack",
	Position = UDim2.new(0, 0, 1, -5),
	Size = UDim2.new(1, 0, 0, 4),
	BackgroundColor3 = Color3.fromRGB(52, 34, 78),
	BackgroundTransparency = 0.1,
	ClipsDescendants = true,
	ZIndex = 7,
}, abilityRoot)
make("UICorner", { CornerRadius = UDim.new(0, 2) }, abilityTrack)
local abilityFill = make("Frame", {
	Name = "CooldownFill",
	Size = UDim2.fromScale(0, 1),
	BackgroundColor3 = Color3.fromRGB(255, 150, 70),
	BorderSizePixel = 0,
	ZIndex = 8,
}, abilityTrack)

local ABILITY_READY = Color3.fromRGB(214, 176, 255)
local ABILITY_COOLDOWN = Color3.fromRGB(255, 168, 92)
local ABILITY_OFF = Color3.fromRGB(160, 150, 178)
local ABILITY_GUARD = Color3.fromRGB(232, 206, 255)

local function refreshAbility()
	local character = player.Character
	if not character or not root.Visible then
		abilityRoot.Visible = false
		return
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not humanoid or humanoid.Health <= 0 then
		abilityRoot.Visible = false
		return
	end
	abilityRoot.Visible = true
	local titleLabel = abilityRoot:FindFirstChild("Title")
	if titleLabel then
		titleLabel.Text = (character:GetAttribute("RibcageStage") == 2) and "STAGE TWO  -  RIBCAGE" or "STAGE ONE  -  RIBCAGE"
	end

	local equipped = character:GetAttribute("RibcageEquipped") ~= false
	local active = character:GetAttribute("RibcageActive") == true
	local cooldownEnd = character:GetAttribute("RibcageCooldownEnd")
	if typeof(cooldownEnd) ~= "number" then
		cooldownEnd = 0
	end
	local remaining = math.max(cooldownEnd - workspace:GetServerTimeNow(), 0)
	local onCooldown = remaining > 0.05

	if not equipped then
		abilityStatus.Text = "UNEQUIPPED"
		abilityStatus.TextColor3 = ABILITY_OFF
		abilityStroke.Color = Color3.fromRGB(110, 98, 132)
	elseif onCooldown then
		abilityStatus.Text = string.format("COOLDOWN  %.0fs", math.ceil(remaining))
		abilityStatus.TextColor3 = ABILITY_COOLDOWN
		abilityStroke.Color = Color3.fromRGB(255, 150, 70)
	elseif active then
		abilityStatus.Text = "GUARDING"
		abilityStatus.TextColor3 = ABILITY_GUARD
		abilityStroke.Color = Color3.fromRGB(196, 148, 255)
	else
		abilityStatus.Text = "READY"
		abilityStatus.TextColor3 = ABILITY_READY
		abilityStroke.Color = Color3.fromRGB(158, 96, 246)
	end

	local total = math.max(Config.RibcageCooldown, 0.1)
	local frac = onCooldown and math.clamp(remaining / total, 0, 1) or 0
	abilityFill.Size = UDim2.fromScale(frac, 1)
	abilityTrack.BackgroundTransparency = onCooldown and 0.1 or 0.65
end

RunService.Heartbeat:Connect(refreshAbility)

local maxHealth = 100
local currentHealth = 100
local fillTween = nil
local ghostTween = nil

local function refreshHealth(instant)
	currentHealth = math.max(currentHealth, 0)
	local frac = math.clamp(currentHealth / math.max(maxHealth, 1), 0, 1)
	hpText.Text = string.format("%d/%d", math.ceil(currentHealth - 0.001), math.round(maxHealth))

	if fillTween then
		fillTween:Cancel()
	end
	if ghostTween then
		ghostTween:Cancel()
	end

	if instant then
		fill.Size = UDim2.fromScale(frac, 1)
		ghost.Size = UDim2.fromScale(frac, 1)
	else
		fillTween = TweenService:Create(fill, TweenInfo.new(0.25, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			Size = UDim2.fromScale(frac, 1),
		})
		fillTween:Play()
		ghostTween = TweenService:Create(ghost, TweenInfo.new(0.6, Enum.EasingStyle.Quad, Enum.EasingDirection.Out, 0.12), {
			Size = UDim2.fromScale(frac, 1),
		})
		ghostTween:Play()
	end
end

local function spawnDamageNumber(amount)
	local label = make("TextLabel", {
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0.4, 0),
		Size = UDim2.new(0, 340, 0, 56),
		BackgroundTransparency = 1,
		Font = Enum.Font.GothamBlack,
		TextSize = 38,
		TextColor3 = Color3.fromRGB(255, 120, 140),
		Text = "-" .. tostring(amount),
		TextStrokeTransparency = 0.2,
		TextStrokeColor3 = Color3.fromRGB(15, 5, 25),
		ZIndex = 10,
	}, gui)

	TweenService:Create(label, TweenInfo.new(0.85, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Position = UDim2.new(0.5, 0, 0.4, -66),
		TextTransparency = 1,
		TextStrokeTransparency = 1,
	}):Play()
	Debris:AddItem(label, 0.9)
end

Damaged.OnClientEvent:Connect(function(info)
	if not root.Visible then
		return
	end
	if typeof(info) ~= "table" then
		return
	end

	-- Guarded hits never show a popup or any text.
	if info.blocked ~= true then
		spawnDamageNumber(info.amount or 0)
	end

	vignette.BackgroundColor3 = info.blocked and Color3.fromRGB(80, 200, 255) or Color3.fromRGB(255, 40, 60)
	vignette.BackgroundTransparency = 0.88
	TweenService:Create(vignette, TweenInfo.new(0.35, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		BackgroundTransparency = 1,
	}):Play()
end)

local combatTagUntil = 0

local function formatTagTime(seconds)
	seconds = math.max(0, math.ceil(seconds))
	return string.format("%d:%02d", math.floor(seconds / 60), seconds % 60)
end

local function refreshCombatTag()
	-- Keep the tag just below the device top bar. The inset can read 0 while
	-- the client is still loading, so re-check it every frame.
	local inset = GuiService:GetGuiInset().Y
	if tagRoot.Position.Y.Offset ~= inset + 12 then
		tagRoot.Position = UDim2.new(0.5, 0, 0, inset + 12)
	end
	if combatTagUntil <= 0 then
		if tagRoot.Visible then
			tagRoot.Visible = false
		end
		return
	end
	local remaining = combatTagUntil - workspace:GetServerTimeNow()
	if remaining <= 0 then
		combatTagUntil = 0
		tagRoot.Visible = false
		return
	end
	tagRoot.Visible = true
	tagTimer.Text = formatTagTime(remaining)
end

CombatTag.OnClientEvent:Connect(function(untilTime)
	if typeof(untilTime) == "number" and untilTime > workspace:GetServerTimeNow() then
		combatTagUntil = untilTime
	else
		combatTagUntil = 0
	end
	refreshCombatTag()
end)

RunService.Heartbeat:Connect(refreshCombatTag)

local function bindCharacter(character)
	local humanoid = character:WaitForChild("Humanoid", 15)
	if not humanoid then
		return
	end
	maxHealth = math.max(humanoid.MaxHealth, 1)
	currentHealth = humanoid.Health
	root.Visible = true
	vignette.BackgroundTransparency = 1
	combatTagUntil = 0
	tagRoot.Visible = false
	refreshHealth(true)

	humanoid.HealthChanged:Connect(function(health)
		currentHealth = health
		if health <= 0 then
			root.Visible = false
		else
			refreshHealth(false)
		end
	end)

	humanoid:GetPropertyChangedSignal("MaxHealth"):Connect(function()
		maxHealth = math.max(humanoid.MaxHealth, 1)
		refreshHealth(true)
	end)

	humanoid.Died:Connect(function()
		root.Visible = false
		combatTagUntil = 0
		tagRoot.Visible = false
	end)
end

if player.Character then
	bindCharacter(player.Character)
end
player.CharacterAdded:Connect(bindCharacter)
