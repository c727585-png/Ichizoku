-- Rock Lee Style, client side: input, animation system and movement.
-- Completely separate from CombatClient. It stays asleep until the server
-- gives this player the "RockLee" combat style (see LeeStyleServer), and
-- while it's awake it takes over M1 so the normal punch doesn't also fire.
-- Block (F) and everything else of the normal system keeps working.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ContextActionService = game:GetService("ContextActionService")
local RunService = game:GetService("RunService")
local KeyframeSequenceProvider = game:GetService("KeyframeSequenceProvider")

local Config = require(ReplicatedStorage:WaitForChild("LeeStyleConfig"))
local remotes = ReplicatedStorage:WaitForChild("LeeStyleRemotes")
local AttackRemote = remotes:WaitForChild("Attack")
local FXRemote = remotes:WaitForChild("FX")

local STYLE_NAME = "RockLee"
local player = Players.LocalPlayer

---------------------------------------------------------------------------
-- Animation system (procedural R6 clips)
--   twist = body turn (+ = right shoulder forward)   pitch = lean (+ = forward)
--   torso = side tilt     rootY = lunge (- = forward)   rootZ = height (- = dip)
--   rx/rz = right arm, lx/lz = left arm, rlx/rlz = right leg, llx/llz = left leg
--   (rz: + swings the right arm/leg forward; for the left side + swings back)
--   plant = how much the legs counter-turn the twist (default 0.85)
--   hy    = fixed head yaw (default: gently follows the twist)
---------------------------------------------------------------------------
local function makeAnimation(keys, loop)
	local seq = Instance.new("KeyframeSequence")
	seq.Loop = loop == true
	seq.Priority = Enum.AnimationPriority.Action

	local hasLegs = false
	for _, key in ipairs(keys) do
		if key.rlz or key.llz or key.rlx or key.llx then
			hasLegs = true
			break
		end
	end

	local linear = Enum.PoseEasingStyle.Linear
	local smooth = Enum.PoseEasingStyle.Cubic
	pcall(function()
		smooth = Enum.PoseEasingStyle.CubicV2
	end)

	for _, key in ipairs(keys) do
		local kf = Instance.new("Keyframe")
		kf.Time = key.time

		local style = (key.ease == "linear") and linear or smooth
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
		local headYaw = key.hy
		if headYaw == nil then
			headYaw = -twist * 0.35
		end
		local root = newPose("HumanoidRootPart", CFrame.new(), kf)
		local torso = newPose("Torso",
			CFrame.new(0, key.rootY or 0, key.rootZ or 0)
				* CFrame.Angles(math.rad(key.pitch or 0), math.rad(key.torso or 0), math.rad(twist)),
			root)
		newPose("Head", CFrame.Angles(math.rad(key.head or 0), 0, math.rad(headYaw)), torso)
		newPose("Right Arm", CFrame.Angles(math.rad(key.rx or 0), 0, math.rad(key.rz or 0)), torso)
		newPose("Left Arm", CFrame.Angles(math.rad(key.lx or 0), 0, math.rad(key.lz or 0)), torso)
		if hasLegs then
			local plantFactor = key.plant
			if plantFactor == nil then
				plantFactor = 0.85
			end
			local plant = math.rad(-twist * plantFactor)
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

-- left-handed clips are mirrored from the right-handed ones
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

local function K(time, props)
	props.time = time
	return props
end

-- Jab: quick straight punch, body snaps through, off hand guards.
local jabKeys = {
	K(0.00, {}),
	K(0.04, { twist = -14, pitch = -2, rootY = 0.15, rx = -5, rz = -30, lx = 104, lz = -44, head = -1, rlz = -6, llz = -10, rlx = -4, llx = -4, dir = "In" }),
	K(0.10, { twist = 30, pitch = 8, rootY = -0.70, rootZ = -0.08, rx = 94, rz = 76, lx = 114, lz = -46, head = 4, rlz = -14, llz = -16, rlx = -5, llx = -5, dir = "Out" }),
	K(0.20, { twist = 24, pitch = 6, rootY = -0.55, rootZ = -0.06, rx = 92, rz = 74, lx = 112, lz = -44, head = 3, rlz = -12, llz = -14, rlx = -5, llx = -5 }),
	K(0.34, { twist = 6, pitch = 2, rootY = -0.12, rx = 24, rz = 24, lx = 40, lz = -20, head = 1, rlz = -3, llz = -4, rlx = -2, llx = -2 }),
	K(0.46, {}),
}

-- Roundhouse: right leg whips from out-and-back across the front, arms balance.
local roundhouseKeys = {
	K(0.00, {}),
	K(0.06, { twist = -22, pitch = -4, torso = 6, rootY = 0.20, rootZ = -0.10, rx = 96, rz = 44, lx = -55, lz = 26, head = -2, rlx = -70, rlz = -20, llx = 4, llz = 0, plant = 0, dir = "In" }),
	K(0.15, { twist = 16, pitch = -12, torso = -8, rootY = -0.30, rx = 100, rz = 48, lx = -62, lz = 34, head = -3, rlx = -88, rlz = 95, llx = 4, llz = 0, plant = 0, dir = "Out" }),
	K(0.24, { twist = 24, pitch = -10, torso = -10, rootY = -0.40, rx = 98, rz = 50, lx = -60, lz = 36, head = -2, rlx = -88, rlz = 122, llx = 4, llz = 0, plant = 0 }),
	K(0.40, { twist = 10, pitch = -3, torso = -3, rootY = -0.10, rx = 40, rz = 20, lx = -20, lz = 10, head = 0, rlx = -30, rlz = 40, llx = 2, llz = 0, plant = 0 }),
	K(0.54, {}),
}

-- Axe kick: leg swings straight up, then drops down through the target.
local axeKeys = {
	K(0.00, {}),
	K(0.07, { twist = -10, pitch = -14, rootY = 0.25, rootZ = 0.30, rx = -80, rz = 0, lx = -80, lz = 0, head = -4, rlx = -6, rlz = 172, llx = 2, llz = 0, plant = 0, dir = "In" }),
	K(0.18, { twist = 8, pitch = 16, rootY = -0.40, rootZ = -0.20, rx = -60, rz = 20, lx = -60, lz = -20, head = 4, rlx = -4, rlz = 62, llx = 2, llz = 0, plant = 0, dir = "Out" }),
	K(0.28, { twist = 6, pitch = 12, rootY = -0.30, rootZ = -0.15, rx = -50, rz = 15, lx = -50, lz = -15, head = 3, rlx = -4, rlz = 55, llx = 2, llz = 0, plant = 0 }),
	K(0.44, { twist = 2, pitch = 4, rootY = -0.08, rx = -15, rz = 6, lx = -15, lz = -6, head = 1, rlx = -2, rlz = 20, llx = 1, llz = 0, plant = 0 }),
	K(0.58, {}),
}

-- Spin kick (combo finisher): a full turn with the leg whipping across the front.
local spinKickKeys = {
	K(0.00, {}),
	K(0.06, { twist = -40, pitch = -4, rootY = 0.30, rootZ = -0.30, rx = -85, rz = 0, lx = -85, lz = 0, rlx = -20, rlz = -15, llx = -8, llz = 0, plant = 0, hy = 0 }),
	K(0.12, { twist = 90, pitch = -6, rootY = 0.05, rootZ = 0.10, rx = -85, rz = 0, lx = -85, lz = 0, rlx = -60, rlz = 30, llx = -8, llz = 0, plant = 0, hy = 0 }),
	K(0.17, { twist = 220, pitch = -8, rootY = -0.20, rootZ = 0.30, rx = -85, rz = 0, lx = -85, lz = 0, rlx = -85, rlz = 70, llx = -8, llz = 0, plant = 0, hy = 0 }),
	K(0.21, { twist = 330, pitch = -10, rootY = -0.50, rootZ = 0.20, rx = -85, rz = 0, lx = -85, lz = 0, rlx = -88, rlz = 100, llx = -8, llz = 0, plant = 0, hy = 0, dir = "Out" }),
	K(0.30, { twist = 380, pitch = -6, rootY = -0.40, rootZ = 0, rx = -75, rz = 10, lx = -75, lz = -10, rlx = -88, rlz = 108, llx = -8, llz = 0, plant = 0, hy = 0 }),
	K(0.46, { twist = 360, pitch = 2, rootY = -0.10, rootZ = 0, rx = -30, rz = 10, lx = -30, lz = -10, rlx = -30, rlz = 30, llx = -4, llz = 0, plant = 0, hy = 0 }),
	K(0.64, {}),
}

-- Leaf Hurricane: two full spins, leg sweeping low, arms flung wide.
local function hurricaneKey(time, twist, extra)
	local key = { twist = twist, pitch = -6, rootY = 0, rootZ = 0.20, rx = -85, rz = 0, lx = -85, lz = 0, rlx = -80, rlz = 72, llx = -8, llz = 0, plant = 0, hy = 0 }
	for name, v in pairs(extra or {}) do
		key[name] = v
	end
	return K(time, key)
end
local hurricaneKeys = {
	K(0.00, {}),
	hurricaneKey(0.06, -40, { rootY = 0.25, rootZ = -0.30, rlx = -30, rlz = -10 }),
	hurricaneKey(0.16, 80),
	hurricaneKey(0.26, 200),
	hurricaneKey(0.34, 320, { rlz = 78 }),
	hurricaneKey(0.42, 440),
	hurricaneKey(0.50, 560),
	hurricaneKey(0.58, 680),
	hurricaneKey(0.66, 720, { rootZ = 0, rlz = 50 }),
	K(0.84, {}),
}

-- Rising kick: crouch, then a full backflip with both feet driving up through the target.
local function risingKey(time, pitch, height, extra)
	local key = { pitch = pitch, rootZ = height, rx = 5, rz = 150, lx = 5, lz = -150, head = 0, rlx = -4, rlz = 4, llx = -4, llz = -4, plant = 0, hy = 0 }
	for name, v in pairs(extra or {}) do
		key[name] = v
	end
	return K(time, key)
end
local risingKeys = {
	K(0.00, {}),
	risingKey(0.07, -22, -0.55, { rootY = 0.20, rz = -20, lz = 20, rlz = 12, llz = -12, dir = "In" }),
	risingKey(0.15, -110, 1.40, { dir = "Out" }),
	risingKey(0.22, -200, 2.80),
	risingKey(0.30, -290, 2.20),
	risingKey(0.38, -345, 0.90),
	risingKey(0.46, -360, 0, { rz = 40, lz = -40 }),
	K(0.62, {}),
}

-- Dash: lean into a sprint, arms swept back, legs mid-stride.
local dashKeys = {
	K(0.00, {}),
	K(0.05, { pitch = 28, rootY = -0.50, rootZ = -0.20, rx = -10, rz = -55, lx = -10, lz = 55, head = 6, rlx = -4, rlz = -38, llx = -4, llz = -42, plant = 0, hy = 0, dir = "Out" }),
	K(0.18, { pitch = 24, rootY = -0.60, rootZ = -0.15, rx = -10, rz = -50, lx = -10, lz = 50, head = 5, rlx = -4, rlz = 30, llx = -4, llz = 34, plant = 0, hy = 0 }),
	K(0.30, {}),
}

-- Fighting style copied from the last 4 seconds of the showcase recording.
-- Guard: upright, both fists up in front of the chest, feet slightly apart.
local GUARD = { pitch = 6, rootZ = -0.2, twist = -6, rx = 104, rz = 53, lx = 104, lz = -53, head = 2, rlz = -4, llz = -8, rlx = -6, llx = -6 }
local function G(time, extra)
	local key = {}
	for name, v in pairs(GUARD) do
		key[name] = v
	end
	for name, v in pairs(extra or {}) do
		key[name] = v
	end
	key.time = time
	return key
end

-- Swing (every M1): the left arm cocks up and out over the shoulder while the
-- body winds right and drops into a wide stance, then it sweeps round at head
-- height across the front (the hit lands at 0.18s), the right arm flings back
-- for balance, the fighter folds into a hunched crouch and rises to guard.
local swingKeys = {
	G(0.00),
	K(0.07, { twist = 30, pitch = 4, torso = -10, rootY = 0.10, rootZ = -0.45, rx = -14, rz = 30, lx = -124, lz = -6, head = 0, rlz = -6, llz = -10, rlx = -14, llx = -14 }),
	K(0.12, { twist = 10, pitch = 12, torso = -4, rootY = -0.15, rootZ = -0.45, rx = -20, rz = 20, lx = -132, lz = -44, head = 4, rlz = -6, llz = -12, rlx = -14, llx = -14, ease = "linear" }),
	K(0.18, { twist = -40, pitch = 22, torso = 6, rootY = -0.40, rootZ = -0.50, rx = -40, rz = -37, lx = 112, lz = -49, head = 6, rlz = -8, llz = -14, rlx = -14, llx = -14, dir = "Out" }),
	K(0.30, { twist = -25, pitch = 38, torso = 4, rootY = -0.30, rootZ = -0.65, rx = 90, rz = 60, lx = 90, lz = -60, head = 10, rlz = -8, llz = -14, rlx = -14, llx = -14 }),
	K(0.45, { twist = -10, pitch = 30, rootY = -0.10, rootZ = -0.58, rx = 80, rz = 40, lx = 80, lz = -40, head = 8, rlz = -6, llz = -12, rlx = -14, llx = -14 }),
	G(0.60),
}

-- Equip: settle into the guard (the stance loop holds it afterwards).
local equipKeys = {
	K(0.00, {}),
	G(0.16, { dir = "Out" }),
	G(0.30),
}

-- Fighting stance while standing still: the guard with a slow breathing bob.
local stanceIdleKeys = {
	G(0.00),
	G(0.80, { rootZ = -0.26, pitch = 8, head = 3 }),
	G(1.60),
}
-- While moving the legs are left to the walk/run animation; only the guard
-- (arms, lean, head) is held.
local stanceMoveKeys = {
	K(0.00, { pitch = 6, twist = -6, rx = 104, rz = 53, lx = 104, lz = -53, head = 2 }),
	K(1.00, { pitch = 6, twist = -6, rx = 104, rz = 53, lx = 104, lz = -53, head = 2 }),
}

local animations = nil
local function buildAnimations()
	return {
		Jab = makeAnimation(jabKeys),
		JabLeft = makeAnimation(mirror(jabKeys)),
		Roundhouse = makeAnimation(roundhouseKeys),
		AxeKick = makeAnimation(mirror(axeKeys)),
		SpinKick = makeAnimation(spinKickKeys),
		Leaf = makeAnimation(hurricaneKeys),
		Rising = makeAnimation(risingKeys),
		Dash = makeAnimation(dashKeys),
		Equip = makeAnimation(equipKeys),
		Swing = makeAnimation(swingKeys),
		StanceIdle = makeAnimation(stanceIdleKeys, true),
		StanceMove = makeAnimation(stanceMoveKeys, true),
	}
end

-- tracks are loaded lazily per character (yours and other fighters')
local trackCache = setmetatable({}, { __mode = "k" })

local function getTracks(character)
	local cached = trackCache[character]
	if cached then
		return cached
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not humanoid or humanoid.RigType ~= Enum.HumanoidRigType.R6 then
		return nil
	end
	local animator = humanoid:FindFirstChildOfClass("Animator")
	if not animator then
		animator = Instance.new("Animator")
		animator.Parent = humanoid
	end
	if not animations then
		animations = buildAnimations()
	end
	local tracks = {}
	for name, animation in pairs(animations) do
		local track = animator:LoadAnimation(animation)
		track.Priority = (name == "StanceIdle" or name == "StanceMove") and Enum.AnimationPriority.Idle or Enum.AnimationPriority.Action
		tracks[name] = track
	end
	trackCache[character] = tracks
	return tracks
end

local function stopAll(tracks, except, includeStance)
	for name, track in pairs(tracks) do
		if track ~= except and (includeStance or (name ~= "StanceIdle" and name ~= "StanceMove")) then
			track:Stop(0.05)
		end
	end
end

-- White arc that follows the swinging (left) fist, like the ring in the video.
local function swingTrail(character)
	local arm = character:FindFirstChild("Left Arm")
	if not arm then
		return
	end
	local trail = arm:FindFirstChild("LeeSwingTrail")
	if not trail then
		local a0 = Instance.new("Attachment")
		a0.Name = "LeeTrailA0"
		a0.Position = Vector3.new(0, -1.0, 0)
		a0.Parent = arm
		local a1 = Instance.new("Attachment")
		a1.Name = "LeeTrailA1"
		a1.Position = Vector3.new(0, -0.75, 0)
		a1.Parent = arm
		trail = Instance.new("Trail")
		trail.Name = "LeeSwingTrail"
		trail.Attachment0 = a0
		trail.Attachment1 = a1
		trail.Color = ColorSequence.new(Color3.new(1, 1, 1))
		trail.LightEmission = 1
		trail.Lifetime = 0.16
		trail.MinLength = 0
		trail.FaceCamera = true
		trail.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.1), NumberSequenceKeypoint.new(1, 1) })
		trail.WidthScale = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(1, 0.3) })
		trail.Enabled = false
		trail.Parent = arm
	end
	local token = (trail:GetAttribute("token") or 0) + 1
	trail:SetAttribute("token", token)
	task.delay(0.05, function()
		if trail:GetAttribute("token") == token then
			trail.Enabled = true
		end
	end)
	task.delay(0.26, function()
		if trail:GetAttribute("token") == token then
			trail.Enabled = false
		end
	end)
end

local function playMove(character, animName)
	local tracks = getTracks(character)
	if not tracks then
		return
	end
	local track = tracks[animName]
	if not track then
		return
	end
	stopAll(tracks, track)
	track:Play(0.04, 1, 1)
	if animName == "Swing" then
		swingTrail(character)
	end
end

-- other fighters' Lee moves, broadcast by the server
FXRemote.OnClientEvent:Connect(function(character, kind, step)
	if typeof(character) ~= "Instance" or not character.Parent or character == player.Character then
		return
	end
	local animName
	if kind == "M1" then
		local move = Config.Combo[step or 1]
		animName = move and move.anim
	else
		local spec = Config[kind]
		animName = spec and spec.anim
	end
	if animName then
		playMove(character, animName)
	end
end)

---------------------------------------------------------------------------
-- Movement
---------------------------------------------------------------------------
local function push(character, direction, speed, duration)
	local hrp = character:FindFirstChild("HumanoidRootPart")
	if not hrp then
		return
	end
	local started = os.clock()
	local connection
	connection = RunService.Heartbeat:Connect(function()
		local elapsed = os.clock() - started
		if elapsed >= duration or not hrp.Parent then
			connection:Disconnect()
			return
		end
		local fade = 1 - elapsed / duration
		local vel = hrp.AssemblyLinearVelocity
		hrp.AssemblyLinearVelocity = Vector3.new(direction.X * speed * fade, vel.Y, direction.Z * speed * fade)
	end)
end

local function flatLook(hrp)
	local look = hrp.CFrame.LookVector
	local flat = Vector3.new(look.X, 0, look.Z)
	if flat.Magnitude < 0.01 then
		return Vector3.new(0, 0, -1)
	end
	return flat.Unit
end

---------------------------------------------------------------------------
-- Input
---------------------------------------------------------------------------
local BLOCKING_ATTRIBUTES = { "Blocking", "KnockedDown", "Stunned", "Downed", "Gripping", "GuardBroken", "RibcageGrabbed" }

local function getFighter()
	local character = player.Character
	if not character then
		return nil
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local hrp = character:FindFirstChild("HumanoidRootPart")
	if not humanoid or humanoid.Health <= 0 or not hrp then
		return nil
	end
	for _, attribute in ipairs(BLOCKING_ATTRIBUTES) do
		if character:GetAttribute(attribute) == true then
			return nil
		end
	end
	if character:GetAttribute("RibcageMode") == 2 then
		return nil
	end
	return character, humanoid, hrp
end

local comboStep = 0
local lastM1 = 0
local lockUntil = 0
local cooldowns = {}

local function tryM1()
	local character, _, hrp = getFighter()
	if not character then
		return
	end
	local now = os.clock()
	if now < lockUntil then
		return
	end
	if now - lastM1 > Config.ComboResetTime then
		comboStep = 0
	end
	local step = comboStep + 1
	local move = Config.Combo[step]
	comboStep = (step >= #Config.Combo) and 0 or step
	lastM1 = now
	lockUntil = now + move.lock

	AttackRemote:FireServer("M1")
	playMove(character, move.anim)
	push(character, flatLook(hrp), move.lunge, 0.14) -- the body steps into every hit
end

local function trySpecial(kind)
	local character, humanoid, hrp = getFighter()
	if not character then
		return
	end
	local spec = Config[kind]
	local now = os.clock()
	if now < lockUntil or now < (cooldowns[kind] or 0) then
		return
	end
	cooldowns[kind] = now + spec.cooldown
	lockUntil = now + spec.lock

	AttackRemote:FireServer(kind)
	playMove(character, spec.anim)

	if kind == "Dash" then
		local move = humanoid.MoveDirection
		local direction = Vector3.new(move.X, 0, move.Z)
		if direction.Magnitude < 0.1 then
			direction = flatLook(hrp)
		else
			direction = direction.Unit
		end
		push(character, direction, spec.speed, spec.duration)
	end
end

local ACTIONS = { "LeeM1", "LeeLeaf", "LeeRising", "LeeDash" }

local function handleAction(actionName, inputState)
	if inputState == Enum.UserInputState.Begin then
		if actionName == "LeeM1" then
			tryM1()
		elseif actionName == "LeeLeaf" then
			trySpecial("Leaf")
		elseif actionName == "LeeRising" then
			trySpecial("Rising")
		elseif actionName == "LeeDash" then
			trySpecial("Dash")
		end
	end
	-- Sinking the input marks it as already handled, so the normal combat
	-- script's own M1 check skips it while this style is equipped.
	return Enum.ContextActionResult.Sink
end

local active = false
local stanceConnection = nil

local function updateStance()
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if not humanoid or humanoid.Health <= 0 then
		return
	end
	local tracks = getTracks(character)
	if not tracks then
		return
	end
	local moving = humanoid.MoveDirection.Magnitude > 0.1
	local want = moving and tracks.StanceMove or tracks.StanceIdle
	local other = moving and tracks.StanceIdle or tracks.StanceMove
	if other.IsPlaying then
		other:Stop(0.2)
	end
	if not want.IsPlaying then
		want:Play(0.2, 1, 1)
	end
end

local function stopStance()
	local character = player.Character
	local tracks = character and trackCache[character]
	if tracks then
		tracks.StanceIdle:Stop(0.2)
		tracks.StanceMove:Stop(0.2)
	end
end

local function activate()
	if active then
		return
	end
	active = true
	comboStep = 0
	lastM1 = 0
	lockUntil = 0
	ContextActionService:BindActionAtPriority("LeeM1", handleAction, false, 3000, Enum.UserInputType.MouseButton1)
	ContextActionService:BindActionAtPriority("LeeLeaf", handleAction, false, 3000, Enum.KeyCode.Z)
	ContextActionService:BindActionAtPriority("LeeRising", handleAction, false, 3000, Enum.KeyCode.X)
	ContextActionService:BindActionAtPriority("LeeDash", handleAction, false, 3000, Enum.KeyCode.Q)

	local character = player.Character
	if character then
		playMove(character, "Equip")
	end
	if stanceConnection then
		stanceConnection:Disconnect()
	end
	stanceConnection = RunService.Heartbeat:Connect(updateStance)
end

local function deactivate()
	if not active then
		return
	end
	active = false
	for _, name in ipairs(ACTIONS) do
		ContextActionService:UnbindAction(name)
	end
	if stanceConnection then
		stanceConnection:Disconnect()
		stanceConnection = nil
	end
	local character = player.Character
	local tracks = character and trackCache[character]
	if tracks then
		stopAll(tracks, nil, true)
	end
end

local function refreshStyle()
	if player:GetAttribute("CombatStyle") == STYLE_NAME then
		activate()
	else
		deactivate()
	end
end

player:GetAttributeChangedSignal("CombatStyle"):Connect(refreshStyle)
player.CharacterAdded:Connect(function()
	comboStep = 0
	lastM1 = 0
	lockUntil = 0
end)
refreshStyle()
