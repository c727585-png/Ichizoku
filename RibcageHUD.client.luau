--[[
	Combat client: alternating boxing combo (LMB), guard (F), procedural R6
	punch clips and the 4-hit combo finisher. All hits are decided on the server.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")
local KeyframeSequenceProvider = game:GetService("KeyframeSequenceProvider")
local TweenService = game:GetService("TweenService")
local Debris = game:GetService("Debris")

local Config = require(ReplicatedStorage:WaitForChild("CombatConfig"))
local Remotes = ReplicatedStorage:WaitForChild("CombatRemotes")
local PunchRemote = Remotes:WaitForChild("Punch")
local BlockRemote = Remotes:WaitForChild("Block")
local PunchFX = Remotes:WaitForChild("PunchFX")
local Knockback = Remotes:WaitForChild("Knockback")
local HitReact = Remotes:WaitForChild("HitReact")
local BlockBreak = Remotes:WaitForChild("BlockBreak")
local AbilityRemote = Remotes:WaitForChild("Ability")

local player = Players.LocalPlayer

local trackSets = {}
local lastLocalPunch = 0
local localBlocking = false
local nextHand = "Right"
local comboLockUntil = 0
local lastAbilityToggle = 0

local function pose(rx, rz)
	return CFrame.Angles(math.rad(rx or 0), 0, math.rad(rz or 0))
end

local function makeSequence(loop, keys)
	local seq = Instance.new("KeyframeSequence")
	seq.Loop = loop
	seq.Priority = Enum.AnimationPriority.Action

	-- legs only get posed if a clip uses them (so you can still walk while blocking)
	local hasLegs = false
	for _, key in ipairs(keys) do
		if key.rlz or key.llz or key.rlx or key.llx then
			hasLegs = true
			break
		end
	end

	local styles = {
		linear = Enum.PoseEasingStyle.Linear,
		constant = Enum.PoseEasingStyle.Constant,
		elastic = Enum.PoseEasingStyle.Elastic,
		bounce = Enum.PoseEasingStyle.Bounce,
	}
	local smooth = Enum.PoseEasingStyle.Cubic
	pcall(function()
		smooth = Enum.PoseEasingStyle.CubicV2
	end)

	for _, key in ipairs(keys) do
		local kf = Instance.new("Keyframe")
		kf.Time = key.time

		local style = styles[key.ease or ""] or smooth
		local dir = Enum.PoseEasingDirection[key.dir or "InOut"]
		local function newPose(name, cf, parent)
			local p = Instance.new("Pose")
			p.Name = name
			p.CFrame = cf
			p.Weight = 1
			p.EasingStyle = style
			p.EasingDirection = dir
			p.Parent = parent
			return p
		end

		local twist = key.twist or 0
		local root = newPose("HumanoidRootPart", CFrame.new(), kf)
		local torso = newPose("Torso", CFrame.new(0, key.rootY or 0, key.rootZ or 0) * CFrame.Angles(math.rad(key.pitch or 0), math.rad(key.torso or 0), math.rad(twist)), root)
		newPose("Head", CFrame.Angles(math.rad(key.head or 0), 0, math.rad(-twist * 0.35)), torso)
		newPose("Right Arm", pose(key.rx, key.rz), torso)
		newPose("Left Arm", pose(key.lx, key.lz), torso)
		if hasLegs then
			-- counter-turn the legs so the feet stay planted while the body twists
			local plant = math.rad(-twist * 0.85)
			newPose("Right Leg", CFrame.Angles(math.rad(key.rlx or 0), plant, math.rad(key.rlz or 0)), torso)
			newPose("Left Leg", CFrame.Angles(math.rad(key.llx or 0), plant, math.rad(key.llz or 0)), torso)
		end

		kf.Parent = seq
	end

	local hash = KeyframeSequenceProvider:RegisterKeyframeSequence(seq)
	seq:Destroy()
	local anim = Instance.new("Animation")
	anim.AnimationId = hash
	return anim
end

-- R6 combat clips. Keys:
--   twist  = turn the body into the punch (+ = right shoulder forward)
--   pitch  = lean (+ = forward), head = chin (+ = tucked)
--   rootY  = step/lunge (- = forward), rootZ = dip (- = down)
--   rx/rz, lx/lz = arms (same as before), rlz/llz + rlx/llx = legs
--   dir    = easing into the next key ("In" = snap, "Out" = settle)
-- Every clip starts and ends in the raised guard so combos chain cleanly.
-- Left-hand clips are auto-mirrored from the right-hand ones.

local function mirror(keys)
	local out = {}
	for i, k in ipairs(keys) do
		local m = {}
		for name, v in pairs(k) do
			m[name] = v
		end
		m.twist = -(k.twist or 0)
		m.torso = -(k.torso or 0)
		m.rx, m.rz = k.lx, -(k.lz or 0)
		m.lx, m.lz = k.rx, -(k.rz or 0)
		m.rlx, m.llx = k.llx, k.rlx
		m.rlz, m.llz = -(k.llz or 0), -(k.rlz or 0)
		out[i] = m
	end
	return out
end

-- Light punch: small load, snap the hip/shoulder through, lunge, recoil.
local rightPunchKeys = {
	{ time = 0.00, twist = 0,   pitch = 3,   rootY = 0,     rootZ = 0,     rx = 112, rz = 46, lx = 112, lz = -46, head = 2,  rlz = 0,   llz = 0,   rlx = 0,  llx = 0 },
	{ time = 0.06, twist = -14, pitch = -2,  rootY = 0.12,  rootZ = -0.05, rx = 122, rz = 24, lx = 118, lz = -52, head = 0,  rlz = 4,   llz = -4,  rlx = -5, llx = -5, dir = "In" },
	{ time = 0.13, twist = 32,  pitch = 10,  rootY = -0.38, rootZ = -0.10, rx = 94,  rz = 74, lx = 122, lz = -40, head = 5,  rlz = -14, llz = -12, rlx = -6, llx = -6, dir = "Out" },
	{ time = 0.19, twist = 35,  pitch = 11,  rootY = -0.42, rootZ = -0.10, rx = 93,  rz = 77, lx = 122, lz = -40, head = 6,  rlz = -15, llz = -13, rlx = -6, llx = -6 },
	{ time = 0.32, twist = 8,   pitch = 5,   rootY = -0.10, rootZ = -0.03, rx = 108, rz = 52, lx = 114, lz = -46, head = 2,  rlz = -4,  llz = -3,  rlx = -3, llx = -3, dir = "Out" },
	{ time = 0.46, twist = 0,   pitch = 3,   rootY = 0,     rootZ = 0,     rx = 112, rz = 46, lx = 112, lz = -46, head = 2,  rlz = 0,   llz = 0,   rlx = 0,  llx = 0 },
}

-- Heavy punch (combo finisher): deep wind-up, full body turn, big lunge, follow-through.
local heavyRightKeys = {
	{ time = 0.00, twist = 0,   pitch = 3,   rootY = 0,     rootZ = 0,     rx = 112, rz = 46,  lx = 112, lz = -46, head = 2,  rlz = 0,   llz = 0,   rlx = 0,  llx = 0 },
	{ time = 0.07, twist = -30, pitch = -6,  rootY = 0.25,  rootZ = -0.12, rx = -35, rz = -12, lx = 98,  lz = -62, head = -2, rlz = 8,   llz = -16, rlx = -8, llx = -8 },
	{ time = 0.12, twist = -36, pitch = -8,  rootY = 0.30,  rootZ = -0.16, rx = -40, rz = -16, lx = 96,  lz = -64, head = -3, rlz = 10,  llz = -18, rlx = -8, llx = -8, dir = "In" },
	{ time = 0.17, twist = 46,  pitch = 17,  rootY = -0.65, rootZ = -0.14, rx = 98,  rz = 82,  lx = 126, lz = -30, head = 6,  rlz = -24, llz = -22, rlx = -8, llx = -8, dir = "Out" },
	{ time = 0.28, twist = 54,  pitch = 19,  rootY = -0.70, rootZ = -0.14, rx = 116, rz = 70,  lx = 126, lz = -30, head = 7,  rlz = -26, llz = -24, rlx = -8, llx = -8 },
	{ time = 0.48, twist = 10,  pitch = 6,   rootY = -0.18, rootZ = -0.04, rx = 108, rz = 52,  lx = 114, lz = -46, head = 2,  rlz = -6,  llz = -5,  rlx = -3, llx = -3, dir = "Out" },
	{ time = 0.66, twist = 0,   pitch = 3,   rootY = 0,     rootZ = 0,     rx = 112, rz = 46,  lx = 112, lz = -46, head = 2,  rlz = 0,   llz = 0,   rlx = 0,  llx = 0 },
}

local rightPunchAnim = makeSequence(false, rightPunchKeys)
local leftPunchAnim = makeSequence(false, mirror(rightPunchKeys))
local heavyRightAnim = makeSequence(false, heavyRightKeys)
local heavyLeftAnim = makeSequence(false, mirror(heavyRightKeys))

-- Hit reactions: two short flinches so every landed punch visibly snaps the
-- victim instead of them standing still.
local hitReact1Anim = makeSequence(false, {
	{ time = 0.00,  torso = 0,  pitch = 0,  rx = 0,   rz = 0,   lx = 0,   lz = 0,  head = 0 },
	{ time = 0.045, torso = -6, pitch = 18, rx = -18, rz = -12, lx = -14, lz = 10, head = 16 },
	{ time = 0.12,  torso = 4,  pitch = 8,  rx = 10,  rz = 8,   lx = 8,   lz = -8, head = 6 },
	{ time = 0.22,  torso = 0,  pitch = 2,  rx = 2,   rz = 2,   lx = 2,   lz = -2, head = 2 },
	{ time = 0.30,  torso = 0,  pitch = 0,  rx = 0,   rz = 0,   lx = 0,   lz = 0,  head = 0 },
})

local hitReact2Anim = makeSequence(false, {
	{ time = 0.00, torso = 0,  pitch = 0,  rx = 0,   rz = 0,   lx = 0,   lz = 0,  head = 0 },
	{ time = 0.05, torso = 12, pitch = 10, rx = -8,  rz = -16, lx = 16,  lz = 10, head = 8 },
	{ time = 0.15, torso = -8, pitch = 5,  rx = 12,  rz = 8,   lx = -10, lz = -6, head = 4 },
	{ time = 0.25, torso = 0,  pitch = 0,  rx = 0,   rz = 0,   lx = 0,   lz = 0,  head = 0 },
	{ time = 0.32, torso = 0,  pitch = 0,  rx = 0,   rz = 0,   lx = 0,   lz = 0,  head = 0 },
})

-- Dedicated guard-break clip: the guard is torn open, then the fighter
-- recovers into a ready stance before normal movement resumes.
local guardBreakAnim = makeSequence(false, {
	{ time = 0.00, torso = 0,  pitch = -2, rx = 112, rz = 46,  lx = 112, lz = -46, head = 0 },
	{ time = 0.07, torso = 10, pitch = 18, rx = 10,  rz = -40, lx = 10,  lz = 40,  head = 10 },
	{ time = 0.20, torso = -6, pitch = 8,  rx = 30,  rz = -62, lx = 30,  lz = 62,  head = 4 },
	{ time = 0.36, torso = 0,  pitch = 0,  rx = 58,  rz = 0,   lx = 58,  lz = 0,   head = 0 },
	{ time = 0.55, torso = 0,  pitch = -2, rx = 95,  rz = 30,  lx = 95,  lz = -30, head = 0 },
	{ time = 0.75, torso = 0,  pitch = 0,  rx = 0,   rz = 0,   lx = 0,   lz = 0,   head = 0 },
})

-- Normal (no ribcage) blocking stance: high tight guard, chin tucked, slight crouch and breathing bob.
local guardAnim = makeSequence(true, {
	{ time = 0.0, pitch = 8, rootZ = -0.05, head = 8, rx = 121, rz = 53, lx = 121, lz = -53 },
	{ time = 0.6, pitch = 6, rootZ = -0.08, head = 6, rx = 118, rz = 50, lx = 118, lz = -50 },
	{ time = 1.2, pitch = 8, rootZ = -0.05, head = 8, rx = 121, rz = 53, lx = 121, lz = -53 },
})

-- Knocked: flat on the back. Every knocked clip shares this base pose.
local LIE = { rootZ = -2.5, pitch = -90, rlx = -8, llx = -8, rlz = 0, llz = 0 }
local function lie(t, extra)
	local k = { time = t }
	for name, v in pairs(LIE) do
		k[name] = v
	end
	for name, v in pairs(extra or {}) do
		k[name] = v
	end
	return k
end

local downedAnim = makeSequence(true, {
	lie(0.0, { rx = -25, rz = 10, lx = -25, lz = -10, head = -6 }),
	lie(1.1, { pitch = -87, rx = -28, rz = 12, lx = -28, lz = -12, head = -4 }),
	lie(2.2, { rx = -25, rz = 10, lx = -25, lz = -10, head = -6 }),
})

-- Getting gripped: same pose, jolting with every slam (synced to the gripper's loop).
local grippedAnim = makeSequence(true, {
	lie(0.00, { rx = -25, rz = 10, lx = -25, lz = -10, head = -6 }),
	lie(0.12, { pitch = -82, rx = -45, rz = 25, lx = -40, lz = -20, head = 10, rlx = -16, llx = -16, dir = "Out" }),
	lie(0.30, { rx = -28, rz = 12, lx = -28, lz = -12, head = -4 }),
	lie(0.47, { pitch = -82, rx = -40, rz = 20, lx = -45, lz = -25, head = 10, rlx = -16, llx = -16, dir = "Out" }),
	lie(0.62, { rx = -26, rz = 10, lx = -26, lz = -10, head = -5 }),
	lie(0.70, { rx = -25, rz = 10, lx = -25, lz = -10, head = -6 }),
})

-- Gripping: kneel over them and hammer down, alternating fists.
local KNEEL = { rootZ = -1.0, pitch = 28, head = 12, rlz = -35, llz = -85, rlx = -6, llx = -6 }
local function kneel(t, extra)
	local k = { time = t }
	for name, v in pairs(KNEEL) do
		k[name] = v
	end
	for name, v in pairs(extra or {}) do
		k[name] = v
	end
	return k
end

local gripperAnim = makeSequence(true, {
	kneel(0.00, { twist = -12, rx = 10, rz = 165, lx = 30, lz = -60 }),
	kneel(0.12, { twist = 14, pitch = 34, head = 18, rx = 15, rz = 78, lx = 30, lz = -60, dir = "Out" }),
	kneel(0.30, { twist = 0, rx = 20, rz = 100, lx = 10, lz = -150 }),
	kneel(0.35, { twist = -4, rx = 25, rz = 75, lx = 10, lz = -165, dir = "In" }),
	kneel(0.47, { twist = -14, pitch = 34, head = 18, rx = 30, rz = 60, lx = 15, lz = -78, dir = "Out" }),
	kneel(0.65, { twist = -8, rx = 10, rz = 150, lx = 25, lz = -75 }),
	kneel(0.70, { twist = -12, rx = 10, rz = 165, lx = 30, lz = -60 }),
})

local function getTrackSet(character)
	local set = trackSets[character]
	if set then
		return set
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not humanoid then
		return nil
	end
	local animator = humanoid:FindFirstChildOfClass("Animator")
	if not animator then
		animator = Instance.new("Animator")
		animator.Parent = humanoid
	end
	local right = animator:LoadAnimation(rightPunchAnim)
	right.Priority = Enum.AnimationPriority.Action
	local left = animator:LoadAnimation(leftPunchAnim)
	left.Priority = Enum.AnimationPriority.Action
	local heavyRight = animator:LoadAnimation(heavyRightAnim)
	heavyRight.Priority = Enum.AnimationPriority.Action
	local heavyLeft = animator:LoadAnimation(heavyLeftAnim)
	heavyLeft.Priority = Enum.AnimationPriority.Action
	local guard = animator:LoadAnimation(guardAnim)
	guard.Priority = Enum.AnimationPriority.Action
	local hitReact1 = animator:LoadAnimation(hitReact1Anim)
	hitReact1.Priority = Enum.AnimationPriority.Action
	local hitReact2 = animator:LoadAnimation(hitReact2Anim)
	hitReact2.Priority = Enum.AnimationPriority.Action
	local guardBreak = animator:LoadAnimation(guardBreakAnim)
	guardBreak.Priority = Enum.AnimationPriority.Action
	local downed = animator:LoadAnimation(downedAnim)
	downed.Priority = Enum.AnimationPriority.Action4
	local gripped = animator:LoadAnimation(grippedAnim)
	gripped.Priority = Enum.AnimationPriority.Action4
	local gripper = animator:LoadAnimation(gripperAnim)
	gripper.Priority = Enum.AnimationPriority.Action4

	set = {
		right = right,
		left = left,
		heavyRight = heavyRight,
		heavyLeft = heavyLeft,
		guard = guard,
		hitReact1 = hitReact1,
		hitReact2 = hitReact2,
		guardBreak = guardBreak,
		downed = downed,
		gripped = gripped,
		gripper = gripper,
	}
	trackSets[character] = set
	return set
end

local function stopAttacks(set)
	set.right:Stop(0.05)
	set.left:Stop(0.05)
	set.heavyRight:Stop(0.05)
	set.heavyLeft:Stop(0.05)
	set.hitReact1:Stop(0.05)
	set.hitReact2:Stop(0.05)
	set.guardBreak:Stop(0.05)
end

local function playPunch(character, hand, heavy)
	local set = getTrackSet(character)
	if not set then
		return
	end
	if set.guard.IsPlaying then
		set.guard:Stop(0.05)
	end
	local track
	if heavy then
		track = (hand == "Left") and set.heavyLeft or set.heavyRight
	else
		track = (hand == "Left") and set.left or set.right
	end
	track:Stop(0.02)
	track:Play(0.03, 1, 1)
end

local function updateGuard(character, blocking)
	local set = getTrackSet(character)
	if not set then
		return
	end
	if character:GetAttribute("RibcageMode") == 2 and character:GetAttribute("RibcageActive") == true then
		blocking = false -- Stage 2 guards with its arms; the body stays in its normal stance
	end
	if blocking then
		if not set.guard.IsPlaying then
			stopAttacks(set)
			set.guard:Play(0.1, 1, 1)
		end
	elseif set.guard.IsPlaying then
		set.guard:Stop(0.1)
	end
end

local function playHitReact(character, variant)
	local set = getTrackSet(character)
	if not set then
		return
	end
	stopAttacks(set)
	set.guard:Stop(0.05)
	set.hitReact1:Stop(0.02)
	set.hitReact2:Stop(0.02)
	local track = (variant == 2) and set.hitReact2 or set.hitReact1
	track:Play(0.04, 1, 1)
end

local function playGuardBreak(character)
	local set = getTrackSet(character)
	if not set then
		return
	end
	stopAttacks(set)
	set.guard:Stop(0.05)
	set.guardBreak:Stop(0.02)
	set.guardBreak:Play(0.05, 1, 1)
end

local downedHooked = setmetatable({}, { __mode = "k" })
local ribcageGuardHooked = setmetatable({}, { __mode = "k" })

-- Plays the knocked / gripped / gripping loops from the server's attributes.
local function updateDownedAnims(character)
	if not character.Parent then
		return
	end
	local set = getTrackSet(character)
	if not set then
		return
	end
	local downed = character:GetAttribute("Downed") == true
	local gripped = character:GetAttribute("BeingGripped") == true
	local gripping = character:GetAttribute("Gripping") == true

	if downed then
		stopAttacks(set)
		set.guard:Stop(0.1)
		if gripped then
			if set.downed.IsPlaying then
				set.downed:Stop(0.15)
			end
			if not set.gripped.IsPlaying then
				set.gripped:Play(0.15, 1, 1)
			end
		else
			if set.gripped.IsPlaying then
				set.gripped:Stop(0.15)
			end
			if not set.downed.IsPlaying then
				set.downed:Play(0.25, 1, 1)
			end
		end
	else
		if set.downed.IsPlaying then
			set.downed:Stop(0.35)
		end
		if set.gripped.IsPlaying then
			set.gripped:Stop(0.35)
		end
	end

	if gripping then
		if not set.gripper.IsPlaying then
			stopAttacks(set)
			set.guard:Stop(0.05)
			set.gripper:Play(0.15, 1, 1)
		end
	elseif set.gripper.IsPlaying then
		set.gripper:Stop(0.2)
	end
end

local function setupCharacter(character)
	if not character:FindFirstChildOfClass("Humanoid") then
		if not character:WaitForChild("Humanoid", 10) then
			return
		end
	end

	local attributeChanged = character:GetAttributeChangedSignal("Blocking"):Connect(function()
		updateGuard(character, character:GetAttribute("Blocking") == true)
	end)
	if not ribcageGuardHooked[character] then
		ribcageGuardHooked[character] = true
		for _, attributeName in ipairs({ "RibcageActive", "RibcageMode" }) do
			character:GetAttributeChangedSignal(attributeName):Connect(function()
				updateGuard(character, character:GetAttribute("Blocking") == true)
			end)
		end
	end

	-- Keep local block input in sync with stun, guard-break and knockdown
	-- states, and re-block automatically if F is still held once they end.
	local function syncBlockState()
		if character ~= player.Character then
			return
		end
		if character:GetAttribute("Stunned") == true
			or character:GetAttribute("GuardBroken") == true
			or character:GetAttribute("KnockedDown") == true
			or character:GetAttribute("RibcageGrabbed") == true
			or character:GetAttribute("RibcageBusy") == true then
			if localBlocking then
				localBlocking = false
				BlockRemote:FireServer(false)
			end
			return
		end
		if UserInputService:IsKeyDown(Enum.KeyCode.F)
			and not localBlocking
			and character:GetAttribute("Blocking") ~= true then
			localBlocking = true
			BlockRemote:FireServer(true)
		end
	end
	if not downedHooked[character] then
		downedHooked[character] = true
		for _, attributeName in ipairs({ "Downed", "BeingGripped", "Gripping" }) do
			character:GetAttributeChangedSignal(attributeName):Connect(function()
				updateDownedAnims(character)
			end)
		end
		task.defer(updateDownedAnims, character)
	end

	for _, attributeName in ipairs({ "Stunned", "GuardBroken", "KnockedDown", "RibcageGrabbed", "RibcageBusy" }) do
		character:GetAttributeChangedSignal(attributeName):Connect(syncBlockState)
	end

	task.defer(function()
		if character.Parent then
			updateGuard(character, character:GetAttribute("Blocking") == true)
		end
	end)

	character.Destroying:Connect(function()
		trackSets[character] = nil
		if attributeChanged then
			attributeChanged:Disconnect()
		end
	end)
end

local function hookPlayer(otherPlayer)
	if otherPlayer.Character then
		setupCharacter(otherPlayer.Character)
	end
	otherPlayer.CharacterAdded:Connect(setupCharacter)
end

for _, otherPlayer in ipairs(Players:GetPlayers()) do
	hookPlayer(otherPlayer)
end
Players.PlayerAdded:Connect(hookPlayer)

-- NPCs need their knocked / grip animations too.
task.spawn(function()
	local folder = workspace:WaitForChild("CombatNPCs", 30)
	if not folder then
		return
	end
	for _, model in ipairs(folder:GetChildren()) do
		if model:IsA("Model") then
			task.spawn(setupCharacter, model)
		end
	end
	folder.ChildAdded:Connect(function(model)
		if model:IsA("Model") then
			task.spawn(setupCharacter, model)
		end
	end)
end)

-- "[G] GRIP" prompt over the nearest knocked enemy, plus your own knocked timer.
task.spawn(function()
	local playerGui = player:WaitForChild("PlayerGui")

	local prompt = Instance.new("BillboardGui")
	prompt.Name = "GripPrompt"
	prompt.ResetOnSpawn = false
	prompt.AlwaysOnTop = true
	prompt.Size = UDim2.fromOffset(110, 30)
	prompt.Enabled = false
	local promptLabel = Instance.new("TextLabel")
	promptLabel.Size = UDim2.fromScale(1, 1)
	promptLabel.BackgroundColor3 = Color3.fromRGB(20, 20, 24)
	promptLabel.BackgroundTransparency = 0.25
	promptLabel.TextColor3 = Color3.fromRGB(255, 80, 80)
	promptLabel.Font = Enum.Font.GothamBlack
	promptLabel.TextScaled = true
	promptLabel.Text = "[G] GRIP"
	promptLabel.Parent = prompt
	local promptCorner = Instance.new("UICorner")
	promptCorner.CornerRadius = UDim.new(0, 6)
	promptCorner.Parent = promptLabel
	prompt.Parent = playerGui

	local hud = Instance.new("ScreenGui")
	hud.Name = "KnockedHUD"
	hud.ResetOnSpawn = false
	hud.IgnoreGuiInset = true
	local hudLabel = Instance.new("TextLabel")
	hudLabel.AnchorPoint = Vector2.new(0.5, 0.5)
	hudLabel.Position = UDim2.fromScale(0.5, 0.32)
	hudLabel.Size = UDim2.fromOffset(460, 44)
	hudLabel.BackgroundTransparency = 1
	hudLabel.TextColor3 = Color3.fromRGB(255, 70, 70)
	hudLabel.TextStrokeTransparency = 0.4
	hudLabel.Font = Enum.Font.GothamBlack
	hudLabel.TextScaled = true
	hudLabel.Visible = false
	hudLabel.Parent = hud
	hud.Parent = playerGui

	local gripRange = Config.GripRange or 6
	while true do
		task.wait(0.15)
		local character = player.Character
		local hrp = character and character:FindFirstChild("HumanoidRootPart")

		if character and character:GetAttribute("Downed") == true then
			if character:GetAttribute("BeingGripped") == true then
				hudLabel.Text = "YOU'RE BEING GRIPPED"
			else
				local remaining = math.max(0, (character:GetAttribute("DownedEnd") or 0) - workspace:GetServerTimeNow())
				hudLabel.Text = string.format("KNOCKED - getting up in %d", math.ceil(remaining))
			end
			hudLabel.Visible = true
		else
			hudLabel.Visible = false
		end

		local best, bestDist = nil, gripRange
		if hrp and character:GetAttribute("Downed") ~= true and character:GetAttribute("Gripping") ~= true then
			local candidates = {}
			for _, other in ipairs(Players:GetPlayers()) do
				if other ~= player and other.Character then
					candidates[#candidates + 1] = other.Character
				end
			end
			local folder = workspace:FindFirstChild("CombatNPCs")
			if folder then
				for _, model in ipairs(folder:GetChildren()) do
					candidates[#candidates + 1] = model
				end
			end
			local myFlat = Vector3.new(hrp.Position.X, 0, hrp.Position.Z)
			for _, model in ipairs(candidates) do
				if model:GetAttribute("Downed") == true and model:GetAttribute("BeingGripped") ~= true then
					local otherHrp = model:FindFirstChild("HumanoidRootPart")
					local hum = model:FindFirstChildOfClass("Humanoid")
					if otherHrp and hum and hum.Health > 0 then
						local dist = (Vector3.new(otherHrp.Position.X, 0, otherHrp.Position.Z) - myFlat).Magnitude
						if dist <= bestDist then
							best, bestDist = otherHrp, dist
						end
					end
				end
			end
		end
		prompt.Adornee = best
		prompt.Enabled = best ~= nil
	end
end)

PunchFX.OnClientEvent:Connect(function(character, hand, heavy)
	if not character or not character.Parent then
		return
	end
	if character == player.Character then
		return
	end
	setupCharacter(character)
	playPunch(character, hand, heavy == true)
end)

-- Normal guard break: brief red fracture cracks bursting out of the body.
local function spawnRedCracks(character)
	local torso = character:FindFirstChild("Torso") or character:FindFirstChild("HumanoidRootPart")
	if not torso then
		return
	end
	local center = torso.Position
	local baseCF = torso.CFrame
	local holder = Instance.new("Folder")
	holder.Name = "GuardBreakCracks"
	holder.Parent = workspace

	local count = 9
	for i = 1, count do
		local angle = (i / count) * math.pi * 2 + math.random() * 0.5
		local radial = (baseCF * CFrame.Angles(0, angle, 0)).LookVector
		local dir = (radial + Vector3.new(0, (math.random() - 0.5) * 1.1, 0)).Unit
		local length = math.random(18, 34) / 10
		local start = center + dir * 0.35
		local crack = Instance.new("Part")
		crack.Name = "Crack"
		crack.Anchored = true
		crack.CanCollide = false
		crack.CanQuery = false
		crack.CastShadow = false
		crack.Material = Enum.Material.Neon
		crack.Color = Color3.fromRGB(255, 44, 52)
		crack.Size = Vector3.new(0.08, 0.08, 0.12)
		crack.CFrame = CFrame.lookAt(start + dir * (length * 0.5), start + dir * length)
		crack.Parent = holder
		TweenService:Create(crack, TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			Size = Vector3.new(0.08, 0.08, length),
		}):Play()
		TweenService:Create(crack, TweenInfo.new(0.42, Enum.EasingStyle.Quad, Enum.EasingDirection.In, 0.14), {
			Transparency = 1,
		}):Play()
	end

	local flash = Instance.new("Part")
	flash.Name = "CrackFlash"
	flash.Anchored = true
	flash.CanCollide = false
	flash.CanQuery = false
	flash.CastShadow = false
	flash.Material = Enum.Material.Neon
	flash.Color = Color3.fromRGB(255, 60, 60)
	flash.Size = Vector3.new(0.1, 0.1, 0.1)
	flash.CFrame = baseCF
	flash.Transparency = 0.2
	flash.Parent = holder
	local light = Instance.new("PointLight")
	light.Color = Color3.fromRGB(255, 50, 50)
	light.Brightness = 4
	light.Range = 9
	light.Parent = flash
	TweenService:Create(light, TweenInfo.new(0.35), { Brightness = 0 }):Play()
	TweenService:Create(flash, TweenInfo.new(0.35), { Transparency = 1 }):Play()

	Debris:AddItem(holder, 0.75)
end

-- Stage One Ribcage break: purple shatter burst (never the red cracks).
local function spawnPurpleBurst(character)
	local hrp = character:FindFirstChild("HumanoidRootPart")
	if not hrp then
		return
	end
	local anchorPart = Instance.new("Part")
	anchorPart.Name = "RibcageBurst"
	anchorPart.Anchored = true
	anchorPart.CanCollide = false
	anchorPart.CanQuery = false
	anchorPart.Transparency = 1
	anchorPart.Size = Vector3.new(1, 1, 1)
	anchorPart.CFrame = hrp.CFrame
	anchorPart.Parent = workspace

	local light = Instance.new("PointLight")
	light.Color = Color3.fromRGB(168, 90, 255)
	light.Brightness = 6
	light.Range = 10
	light.Parent = anchorPart
	TweenService:Create(light, TweenInfo.new(0.45), { Brightness = 0 }):Play()

	local emitter = Instance.new("ParticleEmitter")
	emitter.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, Color3.fromRGB(215, 160, 255)),
		ColorSequenceKeypoint.new(0.5, Color3.fromRGB(150, 70, 240)),
		ColorSequenceKeypoint.new(1, Color3.fromRGB(70, 20, 150)),
	})
	emitter.LightEmission = 1
	emitter.LightInfluence = 0
	emitter.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.7), NumberSequenceKeypoint.new(1, 0.1) })
	emitter.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0), NumberSequenceKeypoint.new(1, 1) })
	emitter.Lifetime = NumberRange.new(0.35, 0.7)
	emitter.Speed = NumberRange.new(6, 12)
	emitter.SpreadAngle = Vector2.new(180, 180)
	emitter.Rate = 0
	emitter.Parent = anchorPart
	emitter:Emit(36)
	Debris:AddItem(anchorPart, 1.0)
end

HitReact.OnClientEvent:Connect(function(character, attacker, variant)
	if not character or not character.Parent then
		return
	end
	playHitReact(character, variant)
end)

BlockBreak.OnClientEvent:Connect(function(character, guardType)
	if not character or not character.Parent then
		return
	end
	if not (guardType == "Ribcage" and character:GetAttribute("RibcageMode") == 2) then
		playGuardBreak(character) -- a broken Stage 2 guard staggers the Ribcage instead
	end
	if guardType == "Normal" then
		spawnRedCracks(character)
	else
		spawnPurpleBurst(character)
	end
	if character == player.Character then
		localBlocking = false
		local set = getTrackSet(character)
		if set then
			set.guard:Stop(0.05)
		end
	end
end)

local function tryPunch()
	local character = player.Character
	if not character then
		return
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not humanoid or humanoid.Health <= 0 then
		return
	end
	if character:GetAttribute("Blocking") == true
		or character:GetAttribute("KnockedDown") == true
		or character:GetAttribute("Stunned") == true then
		return
	end
	if character:GetAttribute("RibcageMode") == 2 or character:GetAttribute("RibcageGrabbed") == true then
		return -- Stage 2 swings instead (RibcageController); Stage 1 punches as normal
	end
	local now = os.clock()
	if character:GetAttribute("Gripping") == true or character:GetAttribute("Downed") == true then
		return
	end
	if now < comboLockUntil then
		return
	end
	if now - lastLocalPunch < Config.PunchCooldown then
		return
	end
	-- The server owns the combo counter, so a rejected punch can never leave
	-- the two views out of sync.
	local step = 0
	if now - lastLocalPunch <= Config.ComboResetTime then
		step = character:GetAttribute("ComboStep") or 0
	end
	local heavy = step + 1 >= Config.ComboLength
	lastLocalPunch = now

	local hand = nextHand
	nextHand = (hand == "Right") and "Left" or "Right"

	if heavy then
		comboLockUntil = now + Config.ComboFinisherCooldown
	end

	PunchRemote:FireServer(hand)
	playPunch(character, hand, heavy)
end

local function setBlockInput(blocking)
	if blocking then
		local character = player.Character
		if character and (character:GetAttribute("KnockedDown") == true
			or character:GetAttribute("Stunned") == true
			or character:GetAttribute("GuardBroken") == true
			or character:GetAttribute("RibcageGrabbed") == true
			or character:GetAttribute("RibcageBusy") == true) then
			return
		end
		if not localBlocking then
			localBlocking = true
			BlockRemote:FireServer(true)
		end
	elseif localBlocking then
		localBlocking = false
		BlockRemote:FireServer(false)
	end
end

local function toggleRibcage()
	local now = os.clock()
	if now - lastAbilityToggle < 0.25 then
		return
	end
	lastAbilityToggle = now
	local character = player.Character
	if not character then
		return
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not humanoid or humanoid.Health <= 0 then
		return
	end
	AbilityRemote:FireServer("toggleRibcage")
end

local GripRemote = Remotes:WaitForChild("Grip", 10)

local function tryGrip()
	local character = player.Character
	if not character or not GripRemote then
		return
	end
	if character:GetAttribute("KnockedDown") == true
		or character:GetAttribute("Downed") == true
		or character:GetAttribute("Gripping") == true then
		return
	end
	GripRemote:FireServer()
end

UserInputService.InputBegan:Connect(function(input, processed)
	if processed then
		return
	end
	if input.UserInputType == Enum.UserInputType.MouseButton1 then
		tryPunch()
	elseif input.KeyCode == Enum.KeyCode.F then
		setBlockInput(true)
	elseif input.KeyCode == Enum.KeyCode.G then
		tryGrip()
	elseif input.KeyCode == Enum.KeyCode.E then
		toggleRibcage()
	end
end)

UserInputService.InputEnded:Connect(function(input)
	if input.KeyCode == Enum.KeyCode.F then
		setBlockInput(false)
	end
end)

-- The server tells the victim's own client to tumble; a player's character is
-- owned by their client, so the impulse has to be applied here.
local ragdollToken = 0

Knockback.OnClientEvent:Connect(function(direction, speed, up, duration, recovery, style)
	local character = player.Character
	if not character then
		return
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local hrp = character:FindFirstChild("HumanoidRootPart")
	if not humanoid or not hrp or humanoid.Health <= 0 then
		return
	end
	-- thrown out of a Ribcage's hand: wait until the body is let go of
	if hrp.Anchored then
		local waited = 0
		while hrp.Anchored and waited < 0.4 do
			waited = waited + task.wait()
		end
		task.wait()
		if not character.Parent or humanoid.Health <= 0 then
			return
		end
	end

	local dir = Vector3.new(direction.X, 0, direction.Z)
	if dir.Magnitude < 0.01 then
		dir = Vector3.new(0, 0, -1)
	else
		dir = dir.Unit
	end

	localBlocking = false
	local set = getTrackSet(character)
	if set then
		set.guard:Stop(0.1)
		stopAttacks(set)
	end

	humanoid.PlatformStand = true
	humanoid.WalkSpeed = 0
	pcall(function()
		humanoid:ChangeState(Enum.HumanoidStateType.Physics)
	end)
	hrp.AssemblyLinearVelocity = dir * (speed or Config.KnockbackSpeed) + Vector3.new(0, up or Config.KnockbackUp, 0)
	if style == "Slam" then
		-- smashed: topple straight over backwards onto the floor
		hrp.AssemblyAngularVelocity = Vector3.new(0, 1, 0):Cross(dir) * 9
	else
		hrp.AssemblyAngularVelocity = Vector3.new(math.random(-4, 4), math.random(-4, 4), math.random(-4, 4))
	end

	ragdollToken = ragdollToken + 1
	local token = ragdollToken
	task.delay((duration or Config.KnockdownDuration) + (recovery or 0), function()
		if token ~= ragdollToken or not character.Parent then
			return
		end
		local hum = character:FindFirstChildOfClass("Humanoid")
		if not hum or hum.Health <= 0 then
			return
		end
		hum.PlatformStand = false
		pcall(function()
			hum:ChangeState(Enum.HumanoidStateType.GettingUp)
		end)
		hum.WalkSpeed = (character:GetAttribute("Blocking") == true) and Config.BlockWalkSpeed or Config.NormalWalkSpeed

		-- If the player was still holding F through the knockdown, guard again.
		if UserInputService:IsKeyDown(Enum.KeyCode.F)
			and character:GetAttribute("Blocking") ~= true
			and character:GetAttribute("KnockedDown") ~= true then
			localBlocking = true
			BlockRemote:FireServer(true)
		end
	end)
end)

player.CharacterAdded:Connect(function()
	localBlocking = false
	lastLocalPunch = 0
	nextHand = "Right"
	comboLockUntil = 0
	lastAbilityToggle = 0
	ragdollToken = ragdollToken + 1
end)
