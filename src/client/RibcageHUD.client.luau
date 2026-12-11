--[[
	RibcageHUD (LocalScript, StarterPlayerScripts)

	Stage Two stamina bar, bottom-left just above the Ribcage ability slot.
	  - starts full (3:00) and drains in real time only while Stage Two is out
	  - Stage One never uses it; it refills whenever Stage Two is not out
	  - in Stage Two it also shows the Grab (R) and M1 combo cooldowns
	The server owns the real value (RibcageStamina); this only animates it
	smoothly between the server's updates.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Config = require(ReplicatedStorage:WaitForChild("CombatConfig"))
local Tuning = Config.Ribcage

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
	Name = "RibcageStaminaHUD",
	ResetOnSpawn = false,
	IgnoreGuiInset = true,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
	DisplayOrder = 5,
}, playerGui)

local PURPLE = Color3.fromRGB(158, 96, 246)
local LOW = Color3.fromRGB(255, 120, 70)
local EMPTY = Color3.fromRGB(255, 70, 80)

local panel = make("Frame", {
	Name = "Stamina",
	AnchorPoint = Vector2.new(0, 1),
	Position = UDim2.new(0, 24, 1, -90),
	Size = UDim2.fromOffset(212, 40),
	BackgroundColor3 = Color3.fromRGB(24, 13, 38),
	BackgroundTransparency = 0.16,
	Visible = false,
}, gui)
make("UICorner", { CornerRadius = UDim.new(0, 10) }, panel)
local stroke = make("UIStroke", {
	Color = PURPLE,
	Thickness = 1.4,
	Transparency = 0.15,
	ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
}, panel)

local title = make("TextLabel", {
	Name = "Title",
	BackgroundTransparency = 1,
	Position = UDim2.new(0, 12, 0, 6),
	Size = UDim2.new(0, 130, 0, 13),
	Font = Enum.Font.GothamBold,
	TextSize = 10,
	TextXAlignment = Enum.TextXAlignment.Left,
	TextColor3 = Color3.fromRGB(190, 162, 228),
	Text = "STAGE TWO STAMINA",
}, panel)

local timeLabel = make("TextLabel", {
	Name = "Time",
	BackgroundTransparency = 1,
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.new(1, -12, 0, 4),
	Size = UDim2.new(0, 70, 0, 16),
	Font = Enum.Font.GothamBlack,
	TextSize = 14,
	TextXAlignment = Enum.TextXAlignment.Right,
	TextColor3 = Color3.fromRGB(238, 224, 255),
	Text = "3:00",
}, panel)

local track = make("Frame", {
	Name = "Track",
	Position = UDim2.new(0, 12, 0, 23),
	Size = UDim2.new(1, -24, 0, 9),
	BackgroundColor3 = Color3.fromRGB(52, 34, 78),
	BackgroundTransparency = 0.05,
	ClipsDescendants = true,
}, panel)
make("UICorner", { CornerRadius = UDim.new(0, 4) }, track)
local fill = make("Frame", {
	Name = "Fill",
	Size = UDim2.fromScale(1, 1),
	BackgroundColor3 = Color3.fromRGB(255, 255, 255),
	BorderSizePixel = 0,
}, track)
make("UICorner", { CornerRadius = UDim.new(0, 4) }, fill)
local gradient = make("UIGradient", {
	Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, Color3.fromRGB(110, 50, 210)),
		ColorSequenceKeypoint.new(1, Color3.fromRGB(205, 150, 255)),
	}),
}, fill)

local grabLabel = make("TextLabel", {
	Name = "Grab",
	BackgroundTransparency = 1,
	Position = UDim2.new(0, 12, 0, 36),
	Size = UDim2.new(1, -24, 0, 14),
	Font = Enum.Font.GothamBold,
	TextSize = 11,
	TextXAlignment = Enum.TextXAlignment.Left,
	TextColor3 = Color3.fromRGB(214, 176, 255),
	Text = "",
	Visible = false,
}, panel)

local comboLabel = make("TextLabel", {
	Name = "Combo",
	BackgroundTransparency = 1,
	Position = UDim2.new(0, 12, 0, 50),
	Size = UDim2.new(1, -24, 0, 14),
	Font = Enum.Font.GothamBold,
	TextSize = 11,
	TextXAlignment = Enum.TextXAlignment.Left,
	TextColor3 = Color3.fromRGB(214, 176, 255),
	Text = "",
	Visible = false,
}, panel)

local shown = 1
local lastValue = nil
local lastValueAt = 0
local lastMode = 0
local flashText, flashUntil = nil, 0

local function formatTime(seconds)
	seconds = math.max(0, math.ceil(seconds))
	return string.format("%d:%02d", math.floor(seconds / 60), seconds % 60)
end

local hookedCharacter = nil
local function hookCharacter(character)
	if hookedCharacter == character then
		return
	end
	hookedCharacter = character
	lastValue = nil
	character:GetAttributeChangedSignal("RibcageDenied"):Connect(function()
		flashText, flashUntil = "NOT ENOUGH STAMINA", os.clock() + 1.4
	end)
	character:GetAttributeChangedSignal("RibcageDepletedAt"):Connect(function()
		flashText, flashUntil = "STAGE TWO DEPLETED", os.clock() + 1.8
	end)
end

RunService.RenderStepped:Connect(function(dt)
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not character or not humanoid or humanoid.Health <= 0 then
		panel.Visible = false
		return
	end
	hookCharacter(character)

	local max = character:GetAttribute("RibcageStaminaMax")
	if typeof(max) ~= "number" or max <= 0 then
		max = Tuning.StaminaMax
	end
	local value = character:GetAttribute("RibcageStamina")
	if typeof(value) ~= "number" then
		value = max
	end
	local mode = character:GetAttribute("RibcageMode") or 0
	local now = os.clock()
	if value ~= lastValue or mode ~= lastMode then
		lastValue, lastValueAt, lastMode = value, now, mode
	end

	-- carry the server's value forward between its updates
	local elapsed = math.min(now - lastValueAt, 0.6)
	local predicted
	if mode == 2 then
		predicted = value - elapsed * Tuning.StaminaDrain
	else
		predicted = value + elapsed * Tuning.StaminaRegen
	end
	predicted = math.clamp(predicted, 0, max)

	local frac = predicted / max
	shown = shown + (frac - shown) * math.min(1, dt * 12)
	fill.Size = UDim2.fromScale(math.clamp(shown, 0, 1), 1)

	local flashing = flashText and now < flashUntil
	panel.Visible = mode == 2 or predicted < max - 0.5 or flashing

	-- colour: purple, orange when low, red and pulsing when nearly empty
	local color = PURPLE
	if frac < 0.1 then
		color = EMPTY
	elseif frac < 0.25 then
		color = LOW
	end
	if flashing then
		color = EMPTY
	end
	stroke.Color = color
	if frac < 0.1 and mode == 2 then
		stroke.Transparency = 0.15 + 0.5 * (0.5 + 0.5 * math.sin(now * 10))
	else
		stroke.Transparency = 0.15
	end
	gradient.Color = (frac < 0.25) and ColorSequence.new(Color3.fromRGB(220, 70, 60), Color3.fromRGB(255, 170, 90))
		or ColorSequence.new(Color3.fromRGB(110, 50, 210), Color3.fromRGB(205, 150, 255))

	if flashing then
		title.Text = flashText
		title.TextColor3 = EMPTY
	else
		title.Text = (mode == 2) and "STAGE TWO STAMINA" or "STAGE TWO RECHARGING"
		title.TextColor3 = Color3.fromRGB(190, 162, 228)
	end
	timeLabel.Text = formatTime(predicted)

	-- Stage Two: Grab cooldown
	if mode == 2 then
		local readyAt = character:GetAttribute("RibcageGrabReadyAt")
		local remaining = 0
		if typeof(readyAt) == "number" then
			remaining = readyAt - workspace:GetServerTimeNow()
		end
		if remaining > 0.05 then
			grabLabel.Text = string.format("[R] GRAB  -  %.1fs", remaining)
			grabLabel.TextColor3 = Color3.fromRGB(255, 168, 92)
		else
			grabLabel.Text = "[R] GRAB  -  READY"
			grabLabel.TextColor3 = Color3.fromRGB(214, 176, 255)
		end
		grabLabel.Visible = true

		-- M1 combo: which hit is next, and the short lock after the smash
		local comboReady = character:GetAttribute("RibcageComboReadyAt")
		local comboLeft = 0
		if typeof(comboReady) == "number" then
			comboLeft = comboReady - workspace:GetServerTimeNow()
		end
		if comboLeft > 0.05 then
			comboLabel.Text = string.format("[M1] COMBO  -  %.1fs", comboLeft)
			comboLabel.TextColor3 = Color3.fromRGB(255, 168, 92)
		else
			comboLabel.Text = "[M1] COMBO  -  READY"
			comboLabel.TextColor3 = Color3.fromRGB(214, 176, 255)
		end
		comboLabel.Visible = true
		panel.Size = UDim2.fromOffset(212, 68)
	else
		grabLabel.Visible = false
		comboLabel.Visible = false
		panel.Size = UDim2.fromOffset(212, 40)
	end
end)
