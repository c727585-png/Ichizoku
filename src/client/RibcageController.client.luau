--[[
	RibcageController (LocalScript, StarterPlayerScripts)

	Draws every character's Ribcage - players and CombatNPCs - from the
	server's attributes, and sends this player's Stage Two attacks.

	  RibcageMode    0 off, 1 Stage One, 2 Stage Two
	  RibcageActive  the Ribcage guard is up (F)
	  RibcageAction  "id;Move;serverStart" - the Stage Two move playing

	Stage One is the original guard cage: it forms only while the Ribcage
	guard is up, folds away when it drops, and shatters when the guard breaks.
	It has no attacks of its own - your normal M1 punches work as usual.

	Stage Two stays out. Input while it is out:
	  LMB  4-hit combo: three hooks, then the overhand smash (short cooldown after)
	  R    Grab: catch, squeeze, then throw
	E (stage cycling) and F (guard) are sent by CombatClient as before.

	The local player's moves start the instant the button is pressed and are
	then lined up with the server's copy, so the Ribcage always feels
	responsive while every hit is still decided on the server.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")
local Debris = game:GetService("Debris")

local Builder = require(ReplicatedStorage:WaitForChild("RibcageBuilder"))
local Moves = require(ReplicatedStorage:WaitForChild("RibcageMoves"))
local Tuning = Moves.Tuning

local Remotes = ReplicatedStorage:WaitForChild("CombatRemotes")
local RibcageRemote = Remotes:WaitForChild("Ribcage")

local player = Players.LocalPlayer
local GRAB_KEY = Enum.KeyCode[Tuning.GrabKey or "R"] or Enum.KeyCode.R

local tracked = setmetatable({}, { __mode = "k" })

local function parseAction(value)
	if typeof(value) ~= "string" then
		return nil
	end
	local id, move, start = string.match(value, "^(%d+);([%w_]+);([%-%d%.]+)$")
	if not id then
		return nil
	end
	return tonumber(id), move, tonumber(start)
end

local function isComboMove(move)
	for _, name in ipairs(Moves.Combo) do
		if name == move then
			return true
		end
	end
	return false
end

-- Stage One only shows while its guard is up; Stage Two is always out.
local function displayStage(character)
	local mode = character:GetAttribute("RibcageMode") or 0
	if mode == 2 then
		return 2
	end
	if mode == 1 and character:GetAttribute("RibcageActive") == true then
		return 1
	end
	return 0
end

local function stage1Broken(character)
	return character:GetAttribute("RibcageMode") ~= 2
		and character:GetAttribute("GuardBroken") == true
		and character:GetAttribute("GuardType") == "Ribcage"
end

local function syncStage(character)
	if stage1Broken(character) then
		Builder.shatter(character)
	else
		Builder.setStage(character, displayStage(character))
	end
	Builder.setGuard(character, character:GetAttribute("RibcageMode") == 2 and character:GetAttribute("RibcageActive") == true)
end

local comboStep = 0 -- this player's own combo, mirrored from the server
local lastSwingAt = 0

local function syncAction(character)
	local id, move, start = parseAction(character:GetAttribute("RibcageAction"))
	if not id then
		return
	end
	if character == player.Character and isComboMove(move) then
		-- the server's count wins over our prediction
		local step = character:GetAttribute("RibcageComboStep")
		if typeof(step) == "number" then
			comboStep = step % #Moves.Combo
		end
	end
	Builder.playAction(character, move, start, id)
end

local function track(character)
	if tracked[character] then
		return
	end
	tracked[character] = true
	task.spawn(function()
		if not character:WaitForChild("HumanoidRootPart", 15) then
			return
		end
		if not character:FindFirstChildOfClass("Humanoid") and not character:WaitForChild("Humanoid", 15) then
			return
		end
		-- let the body settle so the Ribcage's ground frame is right
		task.wait(0.25)
		if not character.Parent then
			return
		end
		if not Builder.buildWorn(character) then
			return
		end
		-- someone already fighting when we arrive: show their Ribcage as it is
		Builder.setStage(character, stage1Broken(character) and 0 or displayStage(character), true)
		Builder.setGuard(character, character:GetAttribute("RibcageMode") == 2 and character:GetAttribute("RibcageActive") == true)
		syncAction(character)

		for _, attributeName in ipairs({ "RibcageMode", "RibcageActive", "GuardBroken", "GuardType" }) do
			character:GetAttributeChangedSignal(attributeName):Connect(function()
				syncStage(character)
			end)
		end
		character:GetAttributeChangedSignal("RibcageAction"):Connect(function()
			syncAction(character)
		end)
	end)
	character.Destroying:Connect(function()
		tracked[character] = nil
	end)
end

local function hookPlayer(otherPlayer)
	if otherPlayer.Character then
		track(otherPlayer.Character)
	end
	otherPlayer.CharacterAdded:Connect(track)
end

for _, otherPlayer in ipairs(Players:GetPlayers()) do
	hookPlayer(otherPlayer)
end
Players.PlayerAdded:Connect(hookPlayer)

-- NPCs can fight with a Ribcage too.
task.spawn(function()
	local folder = workspace:WaitForChild("CombatNPCs", 30)
	if not folder then
		return
	end
	for _, model in ipairs(folder:GetChildren()) do
		if model:IsA("Model") then
			track(model)
		end
	end
	folder.ChildAdded:Connect(function(model)
		if model:IsA("Model") then
			track(model)
		end
	end)
end)

----------------------------------------------------------------------
-- impact flashes (server tells everyone where a Ribcage blow landed)
----------------------------------------------------------------------

local function spawnImpact(position, stage, squeeze)
	if typeof(position) ~= "Vector3" then
		return
	end
	local big = stage == 2
	local anchor = Instance.new("Part")
	anchor.Name = "RibcageImpact"
	anchor.Anchored = true
	anchor.CanCollide = false
	anchor.CanQuery = false
	anchor.CanTouch = false
	anchor.CastShadow = false
	anchor.Transparency = 1
	anchor.Size = Vector3.new(0.5, 0.5, 0.5)
	anchor.CFrame = CFrame.new(position)
	anchor.Parent = workspace

	local light = Instance.new("PointLight")
	light.Color = Color3.fromRGB(176, 96, 255)
	light.Brightness = big and 5 or 3.5
	light.Range = big and 11 or 8
	light.Parent = anchor
	TweenService:Create(light, TweenInfo.new(0.3), { Brightness = 0 }):Play()

	local emitter = Instance.new("ParticleEmitter")
	emitter.Texture = "rbxasset://textures/particles/sparkles_main.dds"
	emitter.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, Color3.fromRGB(235, 205, 255)),
		ColorSequenceKeypoint.new(0.5, Color3.fromRGB(160, 80, 250)),
		ColorSequenceKeypoint.new(1, Color3.fromRGB(70, 20, 150)),
	})
	emitter.LightEmission = 1
	emitter.LightInfluence = 0
	emitter.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, big and 0.9 or 0.65),
		NumberSequenceKeypoint.new(1, 0.05),
	})
	emitter.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0),
		NumberSequenceKeypoint.new(1, 1),
	})
	emitter.Lifetime = NumberRange.new(0.2, 0.45)
	emitter.Speed = squeeze and NumberRange.new(3, 7) or NumberRange.new(8, 15)
	emitter.SpreadAngle = Vector2.new(180, 180)
	emitter.Rate = 0
	emitter.Parent = anchor
	emitter:Emit(squeeze and 14 or (big and 26 or 18))
	Debris:AddItem(anchor, 0.8)
end

-- The overhand smash hits the floor: a purple shockwave, dust and a flash.
local function spawnSlam(position)
	if typeof(position) ~= "Vector3" then
		return
	end
	local anchor = Instance.new("Part")
	anchor.Name = "RibcageSlam"
	anchor.Anchored = true
	anchor.CanCollide = false
	anchor.CanQuery = false
	anchor.CanTouch = false
	anchor.CastShadow = false
	anchor.Transparency = 1
	anchor.Size = Vector3.new(0.5, 0.5, 0.5)
	anchor.CFrame = CFrame.new(position)
	anchor.Parent = workspace

	local light = Instance.new("PointLight")
	light.Color = Color3.fromRGB(176, 96, 255)
	light.Brightness = 7
	light.Range = 14
	light.Parent = anchor
	TweenService:Create(light, TweenInfo.new(0.45), { Brightness = 0 }):Play()

	-- flat ring that races outward along the floor
	local ring = Instance.new("Part")
	ring.Name = "SlamRing"
	ring.Shape = Enum.PartType.Cylinder
	ring.Anchored = true
	ring.CanCollide = false
	ring.CanQuery = false
	ring.CanTouch = false
	ring.CastShadow = false
	ring.Material = Enum.Material.Neon
	ring.Color = Color3.fromRGB(170, 90, 255)
	ring.Transparency = 0.25
	ring.Size = Vector3.new(0.15, 1.5, 1.5)
	ring.CFrame = CFrame.new(position) * CFrame.Angles(0, 0, math.rad(90))
	ring.Parent = anchor
	TweenService:Create(ring, TweenInfo.new(0.4, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Size = Vector3.new(0.05, 13, 13),
		Transparency = 1,
	}):Play()

	local dust = Instance.new("ParticleEmitter")
	dust.Texture = "rbxasset://textures/particles/smoke_main.dds"
	dust.Color = ColorSequence.new(Color3.fromRGB(120, 90, 160), Color3.fromRGB(60, 40, 90))
	dust.LightInfluence = 0.6
	dust.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1.2),
		NumberSequenceKeypoint.new(1, 3.2),
	})
	dust.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.35),
		NumberSequenceKeypoint.new(1, 1),
	})
	dust.Lifetime = NumberRange.new(0.45, 0.8)
	dust.Speed = NumberRange.new(10, 18)
	dust.SpreadAngle = Vector2.new(10, 180)
	dust.EmissionDirection = Enum.NormalId.Top
	dust.Acceleration = Vector3.new(0, -6, 0)
	dust.Drag = 4
	dust.Rate = 0
	dust.Parent = anchor
	dust:Emit(28)

	local sparks = Instance.new("ParticleEmitter")
	sparks.Texture = "rbxasset://textures/particles/sparkles_main.dds"
	sparks.Color = ColorSequence.new(Color3.fromRGB(235, 205, 255), Color3.fromRGB(120, 50, 220))
	sparks.LightEmission = 1
	sparks.LightInfluence = 0
	sparks.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.8),
		NumberSequenceKeypoint.new(1, 0.05),
	})
	sparks.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0),
		NumberSequenceKeypoint.new(1, 1),
	})
	sparks.Lifetime = NumberRange.new(0.25, 0.5)
	sparks.Speed = NumberRange.new(12, 22)
	sparks.SpreadAngle = Vector2.new(70, 70)
	sparks.EmissionDirection = Enum.NormalId.Top
	sparks.Acceleration = Vector3.new(0, -30, 0)
	sparks.Rate = 0
	sparks.Parent = anchor
	sparks:Emit(30)

	Debris:AddItem(anchor, 1.2)
end

RibcageRemote.OnClientEvent:Connect(function(kind, position, stage)
	if kind == "Hit" then
		spawnImpact(position, stage, false)
	elseif kind == "Squeeze" then
		spawnImpact(position, stage, true)
	elseif kind == "Slam" then
		spawnSlam(position)
	elseif kind == "Throw" then
		spawnImpact(position, 2, false)
	end
end)

----------------------------------------------------------------------
-- input
----------------------------------------------------------------------

local lastGrabAt = 0

local BLOCKERS = { "Blocking", "Stunned", "KnockedDown", "Downed", "GuardBroken", "RibcageGrabbed", "Gripping", "BeingGripped", "RibcageBusy" }

local function canAct(character)
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not humanoid or humanoid.Health <= 0 then
		return false
	end
	for _, name in ipairs(BLOCKERS) do
		if character:GetAttribute(name) == true then
			return false
		end
	end
	return not Builder.isBusy(character)
end

-- Stage Two M1. Same rules as the server (which has the final say): the
-- combo restarts after a pause, and after the smash it is locked until
-- RibcageComboReadyAt, however fast the button is clicked.
local function trySwing()
	local character = player.Character
	if not character then
		return
	end
	if character:GetAttribute("RibcageMode") ~= 2 or not canAct(character) then
		return
	end
	local readyAt = character:GetAttribute("RibcageComboReadyAt")
	if typeof(readyAt) == "number" and workspace:GetServerTimeNow() < readyAt then
		return
	end
	local st = Tuning[2]
	local now = os.clock()
	if now - lastSwingAt < st.SwingCooldown then
		return
	end
	if now - lastSwingAt > (st.ComboResetTime or 1.4) then
		comboStep = 0
	end
	lastSwingAt = now
	comboStep = comboStep % #Moves.Combo + 1
	local move = Moves.Combo[comboStep]
	if comboStep >= #Moves.Combo then
		comboStep = 0
	end
	Builder.predictAction(character, move)
	RibcageRemote:FireServer("Swing")
end

local function tryGrab()
	local character = player.Character
	if not character then
		return
	end
	if (character:GetAttribute("RibcageMode") or 0) ~= 2 or not canAct(character) then
		return
	end
	local readyAt = character:GetAttribute("RibcageGrabReadyAt")
	if typeof(readyAt) == "number" and workspace:GetServerTimeNow() < readyAt then
		return
	end
	local now = os.clock()
	if now - lastGrabAt < 0.5 then
		return
	end
	lastGrabAt = now
	Builder.predictAction(character, "S2Grab")
	RibcageRemote:FireServer("Grab")
end

UserInputService.InputBegan:Connect(function(input, processed)
	if processed then
		return
	end
	if input.UserInputType == Enum.UserInputType.MouseButton1 then
		trySwing()
	elseif input.KeyCode == GRAB_KEY then
		tryGrab()
	end
end)

player.CharacterAdded:Connect(function()
	lastSwingAt = 0
	lastGrabAt = 0
	comboStep = 0
end)
