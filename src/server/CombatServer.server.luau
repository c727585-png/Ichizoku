--[[
	Server-authoritative combat for players and NPCs.

	Clients only send intents (punch / block). Range, fist hitbox, cooldown,
	damage, blocking, combos, knockback and the training NPC's attacks are all
	decided on the server.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local Config = require(ReplicatedStorage:WaitForChild("CombatConfig"))
local RibcageServer = require(script.Parent:WaitForChild("RibcageServer"))
local Remotes = ReplicatedStorage:WaitForChild("CombatRemotes")
local PunchRemote = Remotes:WaitForChild("Punch")
local BlockRemote = Remotes:WaitForChild("Block")
local PunchFX = Remotes:WaitForChild("PunchFX")
local Damaged = Remotes:WaitForChild("Damaged")
local Knockback = Remotes:WaitForChild("Knockback")
local CombatTag = Remotes:WaitForChild("CombatTag")
local HitReact = Remotes:WaitForChild("HitReact")
local BlockBreak = Remotes:WaitForChild("BlockBreak")
local Ability = Remotes:WaitForChild("Ability")
local GripRemote = Remotes:FindFirstChild("Grip")
if not GripRemote then
	GripRemote = Instance.new("RemoteEvent")
	GripRemote.Name = "Grip"
	GripRemote.Parent = Remotes
end

local ParryRemote = Remotes:FindFirstChild("Parry")
if not ParryRemote then
	ParryRemote = Instance.new("RemoteEvent")
	ParryRemote.Name = "Parry"
	ParryRemote.Parent = Remotes
end

local function ensureRemote(name)
	local remote = Remotes:FindFirstChild(name)
	if not remote then
		remote = Instance.new("RemoteEvent")
		remote.Name = name
		remote.Parent = Remotes
	end
	return remote
end
local DashRemote = ensureRemote("Dash")
local DashFX = ensureRemote("DashFX")
local FeintRemote = ensureRemote("Feint")
local FeintFX = ensureRemote("FeintFX")
local StyleEquip = ensureRemote("StyleEquip")
StyleEquip.OnServerEvent:Connect(function(player, on)
	player:SetAttribute("FightStyle", on == true and "Maybe" or nil)
end)
local function styleTable(model, maybeTbl, defaultTbl)
	local plr = game:GetService("Players"):GetPlayerFromCharacter(model)
	if plr and plr:GetAttribute("FightStyle") == "Maybe" then
		return maybeTbl
	end
	return defaultTbl
end

local PARRY_WINDOW = Config.ParryWindow or 0.25
local PARRY_STUN = Config.ParryStun or 0.9

-- Knocked / grip tuning (change these in CombatConfig).
local DOWNED_DURATION = Config.DownedDuration or 20
local DOWNED_RECOVER_HEALTH = Config.DownedRecoverHealth or 0.25
local GRIP_RANGE = Config.GripRange or 6
local GRIP_DURATION = Config.GripDuration or 2.5

local setDowned
local cancelGrip

local NPC_FOLDER = "CombatNPCs"
local NPC_NAME = "TrainingDummy"
local NPC_TEMPLATE = "TrainingNPCTemplate"

local playerRequests = {}
local modelStates = setmetatable({}, { __mode = "k" })

local function getRequest(player)
	local request = playerRequests[player]
	if not request then
		request = {
			lastPunch = 0,
			lastPunchRequest = 0,
			lastBlockRequest = 0,
			comboCount = 0,
			comboLockUntil = 0,
			ribcageEquipped = true,
			ribcageCooldownUntil = 0,
			lastAbilityToggle = 0,
			ribcageToken = 0,
		}
		playerRequests[player] = request
	end
	return request
end

local function getState(model)
	local state = modelStates[model]
	if not state then
		state = {
			blocking = false,
			tagUntil = 0,
			knockedDown = false,
			knockdownCooldownUntil = 0,
			blockHits = 0,
			stunUntil = 0,
			stunImmuneUntil = 0,
			stunToken = 0,
			blockBreakUntil = 0,
			lastHitAt = 0,
			lastStunAt = 0,
			stunChainStart = 0,
		}
		modelStates[model] = state
	end
	return state
end

local function getAlive(model)
	if not model or not model.Parent then
		return nil
	end
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	if not humanoid or humanoid.Health <= 0 then
		return nil
	end
	local hrp = model:FindFirstChild("HumanoidRootPart")
	if not hrp then
		return nil
	end
	return model, humanoid, hrp
end

local function getNPCFolder()
	local folder = workspace:FindFirstChild(NPC_FOLDER)
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = NPC_FOLDER
		folder.Parent = workspace
	end
	return folder
end

local function getCombatants()
	local list = {}
	for _, player in ipairs(Players:GetPlayers()) do
		if player.Character then
			list[#list + 1] = player.Character
		end
	end
	local folder = workspace:FindFirstChild(NPC_FOLDER)
	if folder then
		for _, model in ipairs(folder:GetChildren()) do
			if model:IsA("Model") then
				list[#list + 1] = model
			end
		end
	end
	return list
end

-- The hitbox is a sphere around the fist of the arm that is swinging, so it
-- moves and reaches exactly where the punch animation does.
local function fistPosition(attackerModel, hrp, hand)
	local look = hrp.CFrame.LookVector
	local flatLook = Vector3.new(look.X, 0, look.Z)
	if flatLook.Magnitude < 0.001 then
		flatLook = Vector3.new(0, 0, -1)
	end
	flatLook = flatLook.Unit

	local side = Vector3.new(0, 0, 0)
	local arm = attackerModel:FindFirstChild(hand .. " Arm")
	if arm then
		local delta = Vector3.new(arm.Position.X - hrp.Position.X, 0, arm.Position.Z - hrp.Position.Z)
		if delta.Magnitude > 0.01 then
			side = delta.Unit
		end
	end

	local fist = hrp.Position + flatLook * Config.PunchFistForward + side * Config.PunchFistSide
	return Vector3.new(fist.X, hrp.Position.Y + 0.2, fist.Z)
end

local function findTarget(attackerModel, hrp, hand)
	local fist = fistPosition(attackerModel, hrp, hand)
	local look = hrp.CFrame.LookVector
	local flatLook = Vector3.new(look.X, 0, look.Z)
	if flatLook.Magnitude < 0.001 then
		flatLook = Vector3.new(0, 0, -1)
	end
	flatLook = flatLook.Unit

	local best, bestDist = nil, math.huge
	for _, model in ipairs(getCombatants()) do
		if model ~= attackerModel and model:GetAttribute("KnockedDown") ~= true then
			local _, _, victimHrp = getAlive(model)
			if victimHrp then
				local delta = victimHrp.Position - fist
				local flat = Vector3.new(delta.X, 0, delta.Z)
				local dist = flat.Magnitude
				local forward = Vector3.new(victimHrp.Position.X - hrp.Position.X, 0, victimHrp.Position.Z - hrp.Position.Z)
				local inFront = forward.Magnitude < 0.05 or forward.Unit:Dot(flatLook) > -0.15
				if inFront and math.abs(delta.Y) <= Config.PunchVerticalTolerance and dist <= Config.PunchHitboxRadius and dist < bestDist then
					best, bestDist = model, dist
				end
			end
		end
	end
	return best
end

local function setBlocking(model, blocking)
	local state = getState(model)
	if blocking and not state.blocking then
		state.blockStart = os.clock() -- when the guard went up (for perfect parries)
	end
	state.blocking = blocking
	model:SetAttribute("Blocking", blocking)
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	if humanoid and humanoid.Health > 0 and not state.knockedDown then
		humanoid.WalkSpeed = blocking and Config.BlockWalkSpeed or Config.NormalWalkSpeed
	end
end

local function setRibcageActive(model, active)
	if model:GetAttribute("RibcageActive") ~= active then
		model:SetAttribute("RibcageActive", active)
	end
end

local function refreshRibcageAttributes(player, model)
	local request = getRequest(player)
	local ready = request.ribcageEquipped and os.clock() >= request.ribcageCooldownUntil
	model:SetAttribute("RibcageEquipped", request.ribcageEquipped)
	model:SetAttribute("RibcageStage", request.ribcageStage or 1)
	model:SetAttribute("RibcageReady", ready)
end

-- Starts (or resumes) the per-player ribcage cooldown and auto-raises the guard
-- if the player is still holding block when it finishes.
local function startRibcageCooldown(player, model)
	local request = getRequest(player)
	local remaining = math.max(request.ribcageCooldownUntil - os.clock(), 0)
	model:SetAttribute("RibcageCooldownEnd", workspace:GetServerTimeNow() + remaining)
	model:SetAttribute("RibcageReady", false)
	request.ribcageToken = request.ribcageToken + 1
	local token = request.ribcageToken
	task.delay(remaining, function()
		if request.ribcageToken ~= token then
			return
		end
		if player.Character ~= model or not model.Parent then
			return
		end
		model:SetAttribute("RibcageCooldownEnd", 0)
		local state = getState(model)
		local ready = request.ribcageEquipped and os.clock() >= request.ribcageCooldownUntil
		model:SetAttribute("RibcageReady", ready)
		if ready and state.blocking and not state.knockedDown
			and model:GetAttribute("Stunned") ~= true
			and model:GetAttribute("GuardBroken") ~= true then
			setRibcageActive(model, true)
		end
	end)
end

local function tryActivateRibcage(player, model, state, now)
	local request = getRequest(player)
	refreshRibcageAttributes(player, model)
	if request.ribcageEquipped and now >= request.ribcageCooldownUntil
		and state.blocking and not state.knockedDown then
		setRibcageActive(model, true)
		return true
	end
	setRibcageActive(model, false)
	return false
end

local function applyStun(model, state, now)
	if now < (state.stunImmuneUntil or 0) then
		return false
	end

	-- Chain detection: a hit that lands while the victim is still staggering is
	-- part of the same chain. MaxStunChain is a hard cap that guarantees stun
	-- can never lock a player down forever.
	local chained = (state.lastStunAt or 0) > 0 and (now - state.lastStunAt) <= Config.StunChainWindow
	if chained then
		if (state.stunChainStart or 0) == 0 then
			state.stunChainStart = state.lastStunAt
		end
	else
		state.stunChainStart = now
	end

	if now - (state.stunChainStart or now) > Config.MaxStunChain then
		state.stunImmuneUntil = now + Config.StunImmunity
		state.stunChainStart = 0
		state.lastStunAt = 0
		state.stunToken = (state.stunToken or 0) + 1
		model:SetAttribute("Stunned", false)
		if not state.knockedDown then
			local capHum = model:FindFirstChildOfClass("Humanoid")
			if capHum and capHum.Health > 0 then
				capHum.WalkSpeed = state.blocking and Config.BlockWalkSpeed or Config.NormalWalkSpeed
			end
		end
		return false
	end

	state.lastStunAt = now
	state.stunUntil = now + Config.HitStunDuration
	state.stunToken = (state.stunToken or 0) + 1
	local token = state.stunToken

	-- A clean hit interrupts blocking and any combo in progress.
	if state.blocking then
		setBlocking(model, false)
		setRibcageActive(model, false)
	end
	local player = Players:GetPlayerFromCharacter(model)
	if player then
		local request = getRequest(player)
		request.comboCount = 0
		model:SetAttribute("ComboStep", 0)
	end

	model:SetAttribute("Stunned", true)
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	if humanoid and humanoid.Health > 0 and not state.knockedDown then
		humanoid.WalkSpeed = 0
	end

	task.delay(Config.HitStunDuration, function()
		if state.stunToken ~= token then
			return
		end
		state.stunUntil = 0
		state.lastStunAt = 0
		state.stunChainStart = 0
		if not model.Parent then
			return
		end
		model:SetAttribute("Stunned", false)
		if state.knockedDown or model:GetAttribute("KnockedDown") == true
			or model:GetAttribute("GuardBroken") == true then
			return
		end
		local hum = model:FindFirstChildOfClass("Humanoid")
		if hum and hum.Health > 0 then
			hum.WalkSpeed = state.blocking and Config.BlockWalkSpeed or Config.NormalWalkSpeed
		end
	end)
	return true
end

local function breakGuard(model, state, now, guardType)
	if not state.blocking then
		return
	end
	local player = Players:GetPlayerFromCharacter(model)
	state.blockHits = 0
	model:SetAttribute("BlockHits", 0)

	if guardType == "Ribcage" then
		-- The Stage One Ribcage shatters and goes on its own cooldown.
		state.blockBreakUntil = now + Config.RibcageBreakLock
		state.stunUntil = 0
		state.stunToken = (state.stunToken or 0) + 1
		-- Mark the guard broken before the block stops so clients play the
		-- shatter instead of the normal dismiss.
		model:SetAttribute("GuardType", "Ribcage")
		model:SetAttribute("GuardBroken", true)
		model:SetAttribute("Stunned", false)
		setBlocking(model, false)
		setRibcageActive(model, false)
		model:SetAttribute("RibcageReady", false)
		if player then
			local request = getRequest(player)
			request.ribcageCooldownUntil = now + Config.RibcageCooldown
			startRibcageCooldown(player, model)
		end
		BlockBreak:FireAllClients(model, "Ribcage")
		RibcageServer.onGuardBreak(model)
		task.delay(Config.RibcageBreakLock, function()
			if not model.Parent then
				return
			end
			model:SetAttribute("GuardBroken", false)
			model:SetAttribute("GuardType", nil)
			local hum = model:FindFirstChildOfClass("Humanoid")
			if hum and hum.Health > 0 and not state.knockedDown then
				hum.WalkSpeed = state.blocking and Config.BlockWalkSpeed or Config.NormalWalkSpeed
			end
		end)
	else
		-- Normal guard break (no ribcage): red crack VFX, a dedicated break
		-- animation and a short stun with recovery. No ribcage involved.
		state.blockBreakUntil = now + Config.BlockBreakDuration
		state.stunUntil = now + Config.BlockBreakDuration
		state.stunToken = (state.stunToken or 0) + 1
		state.lastStunAt = 0
		state.stunChainStart = 0
		model:SetAttribute("GuardType", "Normal")
		model:SetAttribute("GuardBroken", true)
		model:SetAttribute("Stunned", true)
		setBlocking(model, false)
		setRibcageActive(model, false)
		local hum = model:FindFirstChildOfClass("Humanoid")
		if hum and hum.Health > 0 and not state.knockedDown then
			hum.WalkSpeed = 0
		end
		BlockBreak:FireAllClients(model, "Normal")
		task.delay(Config.BlockBreakDuration, function()
			if not model.Parent then
				return
			end
			model:SetAttribute("GuardBroken", false)
			model:SetAttribute("Stunned", false)
			model:SetAttribute("GuardType", nil)
			state.stunUntil = 0
			local hum2 = model:FindFirstChildOfClass("Humanoid")
			if hum2 and hum2.Health > 0 and not state.knockedDown and not state.blocking then
				hum2.WalkSpeed = Config.NormalWalkSpeed
			end
		end)
	end
end

local function addCombatTag(model)
	local player = Players:GetPlayerFromCharacter(model)
	if not player then
		return
	end
	local state = getState(model)
	state.tagUntil = os.clock() + Config.CombatTagDuration
	model:SetAttribute("CombatTagged", true)
	CombatTag:FireClient(player, workspace:GetServerTimeNow() + Config.CombatTagDuration)
end

-- Parry: the hit is negated and the attacker is thrown off balance.
local function doParry(victimModel, attackerModel, state, now)
	addCombatTag(attackerModel)
	addCombatTag(victimModel)
	state.blockHits = 0
	victimModel:SetAttribute("BlockHits", 0)

	local attackerState = getState(attackerModel)
	attackerState.punchToken = (attackerState.punchToken or 0) + 1 -- cancels a swing still in flight
	attackerState.stunToken = (attackerState.stunToken or 0) + 1
	local token = attackerState.stunToken
	attackerState.stunUntil = now + PARRY_STUN
	attackerModel:SetAttribute("Stunned", true)
	local attackerPlayer = Players:GetPlayerFromCharacter(attackerModel)
	if attackerPlayer then
		getRequest(attackerPlayer).comboCount = 0
		attackerModel:SetAttribute("ComboStep", 0)
	end
	local attackerHumanoid = attackerModel:FindFirstChildOfClass("Humanoid")
	if attackerHumanoid and attackerHumanoid.Health > 0 and not attackerState.knockedDown then
		attackerHumanoid.WalkSpeed = 0
	end
	task.delay(PARRY_STUN, function()
		if attackerState.stunToken ~= token or not attackerModel.Parent then
			return
		end
		attackerState.stunUntil = 0
		attackerModel:SetAttribute("Stunned", false)
		local hum = attackerModel:FindFirstChildOfClass("Humanoid")
		if hum and hum.Health > 0 and not attackerState.knockedDown and attackerModel:GetAttribute("GuardBroken") ~= true then
			hum.WalkSpeed = attackerState.blocking and Config.BlockWalkSpeed or Config.NormalWalkSpeed
		end
	end)

	ParryRemote:FireAllClients(victimModel, attackerModel)
end

local function applyDamage(attackerModel, victimModel, baseDamage)
	local _, victimHumanoid = getAlive(victimModel)
	if not victimHumanoid then
		return false
	end

	local state = getState(victimModel)
	if state.knockedDown or victimModel:GetAttribute("KnockedDown") == true then
		return false
	end

	local now = os.clock()

	-- One punch can only ever register once, even if two hits overlap.
	if now - (state.lastHitAt or 0) < Config.HitRegisterCooldown then
		return false
	end
	state.lastHitAt = now

	-- Mid-dash: nothing lands.
	if now < (state.dashUntil or 0) then
		return false
	end

	-- Guard raised just before the hit = parry.
	if state.blocking and (now - (state.blockStart or 0)) <= PARRY_WINDOW then
		doParry(victimModel, attackerModel, state, now)
		return false
	end

	-- Getting hit while gripping someone cancels the grip.
	if state.gripping then
		cancelGrip(victimModel)
	end

	-- The Stage One Ribcage guards all 360 degrees: a block fully negates the
	-- blow no matter where the attacker is standing.
	local blocked = state.blocking == true
	local damage = blocked and 0 or baseDamage

	-- Both fighters are tagged: the one who dealt the blow and the one who
	-- took it. Blocked blows still count as combat.
	addCombatTag(attackerModel)
	addCombatTag(victimModel)

	if damage > 0 then
		if damage >= victimHumanoid.Health then
			-- Lethal blow: knock them down instead of killing so they can be gripped.
			setDowned(victimModel)
			local downedPlayer = Players:GetPlayerFromCharacter(victimModel)
			if downedPlayer then
				Damaged:FireClient(downedPlayer, { amount = math.floor(damage + 0.5), blocked = false })
			end
			return true
		end
		victimHumanoid:TakeDamage(damage)
	end

	if blocked then
		-- Every blocked attack chips the guard; the fourth breaks it. Which
		-- break effect plays depends on whether the Stage One Ribcage is up.
		state.blockHits = (state.blockHits or 0) + 1
		victimModel:SetAttribute("BlockHits", state.blockHits)
		if state.blockHits >= RibcageServer.blockLimit(victimModel, Config.BlockHitLimit) then
			local guardType = (victimModel:GetAttribute("RibcageActive") == true) and "Ribcage" or "Normal"
			breakGuard(victimModel, state, now, guardType)
		end
	else
		local variant = math.random(1, 2)
		HitReact:FireAllClients(victimModel, attackerModel, variant)
		applyStun(victimModel, state, now)
	end

	local victimPlayer = Players:GetPlayerFromCharacter(victimModel)
	if victimPlayer then
		Damaged:FireClient(victimPlayer, {
			amount = math.floor(damage + 0.5),
			blocked = blocked,
		})
	end

	return damage > 0
end

-- opts (optional, used by the Ribcage's smash and throw; nil = the normal
-- finisher knockback): direction, speed, up, duration, recovery,
-- slam (topple straight down) and force (ignore the knockdown cooldown).
local function knockback(victimModel, attackerModel, opts)
	local state = getState(victimModel)
	if state.knockedDown or victimModel:GetAttribute("KnockedDown") == true then
		return false
	end
	local now = os.clock()
	if now < state.knockdownCooldownUntil and not (opts and opts.force) then
		return false
	end
	local _, victimHumanoid, victimHrp = getAlive(victimModel)
	if not victimHumanoid or not victimHrp then
		return false
	end

	local direction = Vector3.new(0, 0, -1)
	local _, _, attackerHrp = getAlive(attackerModel)
	if attackerHrp then
		local delta = victimHrp.Position - attackerHrp.Position
		local flat = Vector3.new(delta.X, 0, delta.Z)
		if flat.Magnitude > 0.05 then
			direction = flat.Unit
		end
	end
	local speed = Config.KnockbackSpeed
	local up = Config.KnockbackUp
	local duration = Config.KnockdownDuration
	local recovery = Config.KnockdownRecovery
	local style = nil
	if opts then
		if typeof(opts.direction) == "Vector3" then
			local flat = Vector3.new(opts.direction.X, 0, opts.direction.Z)
			if flat.Magnitude > 0.05 then
				direction = flat.Unit
			end
		end
		speed = opts.speed or speed
		up = opts.up or up
		duration = opts.duration or duration
		recovery = opts.recovery or recovery
		style = opts.slam and "Slam" or nil
	end

	setBlocking(victimModel, false)
	setRibcageActive(victimModel, false)
	state.knockedDown = true
	state.knockdownCooldownUntil = now + Config.KnockdownCooldown
	victimModel:SetAttribute("KnockedDown", true)
	victimHumanoid.WalkSpeed = 0
	victimHumanoid.PlatformStand = true
	pcall(function()
		victimHumanoid:ChangeState(Enum.HumanoidStateType.Physics)
	end)

	local victimPlayer = Players:GetPlayerFromCharacter(victimModel)
	if victimPlayer then
		-- Player characters are owned by their client, so apply the impulse there.
		Knockback:FireClient(victimPlayer, direction, speed, up, duration, recovery, style)
	else
		victimHrp.AssemblyLinearVelocity = direction * speed + Vector3.new(0, up, 0)
		if style == "Slam" then
			-- topple straight over backwards onto the floor
			victimHrp.AssemblyAngularVelocity = Vector3.new(0, 1, 0):Cross(direction) * 9
		else
			victimHrp.AssemblyAngularVelocity = Vector3.new(math.random(-5, 5), math.random(-5, 5), math.random(-5, 5))
		end
	end

	-- Stay immune a hair past the get-up animation so damage never
	-- resumes while the victim is still on the floor.
	task.delay(duration + recovery + 0.15, function()
		if not victimModel.Parent then
			return
		end
		local _, humanoid = getAlive(victimModel)
		if not humanoid then
			return
		end
		state.knockedDown = false
		victimModel:SetAttribute("KnockedDown", false)
		humanoid.PlatformStand = false
		humanoid.WalkSpeed = state.blocking and Config.BlockWalkSpeed or Config.NormalWalkSpeed
		pcall(function()
			humanoid:ChangeState(Enum.HumanoidStateType.GettingUp)
		end)
	end)
	return true
end

--==========================================================================--
-- Knocked + grip
--==========================================================================--

local function restoreMovement(model, state)
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	if not humanoid or humanoid.Health <= 0 then
		return
	end
	if Players:GetPlayerFromCharacter(model) then
		humanoid.WalkSpeed = state.blocking and Config.BlockWalkSpeed or Config.NormalWalkSpeed
	else
		humanoid.WalkSpeed = 0 -- the NPC brain sets its own speed
	end
	humanoid.AutoRotate = true
	if state.savedJumpPower ~= nil then
		humanoid.JumpPower = state.savedJumpPower
		humanoid.JumpHeight = state.savedJumpHeight
		state.savedJumpPower = nil
		state.savedJumpHeight = nil
	end
end

local function setAnchored(model, anchored)
	local hrp = model and model:FindFirstChild("HumanoidRootPart")
	if hrp then
		hrp.Anchored = anchored
	end
end

local function recoverFromDowned(model)
	local state = getState(model)
	if not state.downed then
		return
	end
	state.downed = false
	state.downToken = (state.downToken or 0) + 1
	state.knockedDown = false
	model:SetAttribute("Downed", false)
	model:SetAttribute("DownedEnd", 0)
	model:SetAttribute("KnockedDown", false)
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	if humanoid and humanoid.Health > 0 then
		humanoid.Health = math.max(1, humanoid.MaxHealth * DOWNED_RECOVER_HEALTH)
	end
	restoreMovement(model, state)
	-- one second of protection so they can't be knocked again the instant they stand
	state.lastHitAt = os.clock() + 1
end

local function scheduleRecovery(model, token, delay)
	task.delay(delay, function()
		local state = getState(model)
		if not model.Parent or not state.downed or state.downToken ~= token then
			return
		end
		if state.beingGripped then
			scheduleRecovery(model, token, 0.5)
			return
		end
		recoverFromDowned(model)
	end)
end

setDowned = function(model)
	local state = getState(model)
	if state.downed then
		return
	end
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	if not humanoid or humanoid.Health <= 0 then
		return
	end
	if state.gripping then
		cancelGrip(model)
	end

	state.downed = true
	state.downToken = (state.downToken or 0) + 1
	local token = state.downToken
	state.knockedDown = true
	state.stunToken = (state.stunToken or 0) + 1
	state.stunUntil = 0
	state.lastStunAt = 0
	state.stunChainStart = 0

	setBlocking(model, false)
	setRibcageActive(model, false)
	RibcageServer.onDowned(model)
	model:SetAttribute("Stunned", false)
	model:SetAttribute("KnockedDown", true)
	model:SetAttribute("Downed", true)
	model:SetAttribute("DownedEnd", workspace:GetServerTimeNow() + DOWNED_DURATION)
	model:SetAttribute("ComboStep", 0)

	humanoid.Health = 1
	humanoid.WalkSpeed = 0
	humanoid.AutoRotate = false
	humanoid.PlatformStand = false
	if state.savedJumpPower == nil then
		state.savedJumpPower = humanoid.JumpPower
		state.savedJumpHeight = humanoid.JumpHeight
	end
	humanoid.JumpPower = 0
	humanoid.JumpHeight = 0

	local player = Players:GetPlayerFromCharacter(model)
	if player then
		getRequest(player).comboCount = 0
	end

	scheduleRecovery(model, token, DOWNED_DURATION)
end

cancelGrip = function(gripper)
	local gState = getState(gripper)
	local victim = gState.gripTarget
	gState.gripping = false
	gState.gripTarget = nil
	gState.gripToken = (gState.gripToken or 0) + 1
	if gripper.Parent then
		gripper:SetAttribute("Gripping", false)
		setAnchored(gripper, false)
		if not gState.knockedDown then
			restoreMovement(gripper, gState)
		end
	end
	if victim then
		local vState = getState(victim)
		vState.beingGripped = false
		if victim.Parent then
			victim:SetAttribute("BeingGripped", false)
			setAnchored(victim, false)
		end
	end
end

local function finishGrip(gripper, victim)
	cancelGrip(gripper)
	local vState = getState(victim)
	vState.downToken = (vState.downToken or 0) + 1 -- stops the get-up timer
	local humanoid = victim:FindFirstChildOfClass("Humanoid")
	if humanoid and humanoid.Health > 0 then
		humanoid.Health = 0
	end
end

GripRemote.OnServerEvent:Connect(function(player)
	local request = getRequest(player)
	local now = os.clock()
	if now - (request.lastGripRequest or 0) < 0.3 then
		return
	end
	request.lastGripRequest = now

	local gripper, gHumanoid, gHrp = getAlive(player.Character)
	if not gripper then
		return
	end
	local gState = getState(gripper)
	if gState.gripping or gState.downed or gState.knockedDown or gState.blocking then
		return
	end
	if gripper:GetAttribute("Stunned") == true or gripper:GetAttribute("GuardBroken") == true
		or gripper:GetAttribute("RibcageGrabbed") == true or gripper:GetAttribute("RibcageBusy") == true then
		return
	end

	-- nearest knocked enemy in range
	local victim, victimHrp, bestDist = nil, nil, GRIP_RANGE
	local myFlat = Vector3.new(gHrp.Position.X, 0, gHrp.Position.Z)
	for _, model in ipairs(getCombatants()) do
		local vState = modelStates[model]
		if model ~= gripper and vState and vState.downed and not vState.beingGripped then
			local _, _, hrp = getAlive(model)
			if hrp then
				local dist = (Vector3.new(hrp.Position.X, 0, hrp.Position.Z) - myFlat).Magnitude
				if dist <= bestDist then
					victim, victimHrp, bestDist = model, hrp, dist
				end
			end
		end
	end
	if not victim then
		return
	end

	local vState = getState(victim)
	gState.gripping = true
	gState.gripTarget = victim
	gState.gripToken = (gState.gripToken or 0) + 1
	local token = gState.gripToken
	vState.beingGripped = true
	request.comboCount = 0
	gripper:SetAttribute("ComboStep", 0)
	gripper:SetAttribute("Gripping", true)
	victim:SetAttribute("BeingGripped", true)

	-- Kneel at their side, facing their body.
	local spot = victimHrp.Position + victimHrp.CFrame.RightVector * 2.2
	spot = Vector3.new(spot.X, gHrp.Position.Y, spot.Z)
	gHumanoid.WalkSpeed = 0
	gHumanoid.AutoRotate = false
	setAnchored(gripper, true)
	setAnchored(victim, true)
	gHrp.CFrame = CFrame.lookAt(spot, Vector3.new(victimHrp.Position.X, spot.Y, victimHrp.Position.Z))

	addCombatTag(gripper)
	addCombatTag(victim)

	local started = os.clock()
	task.spawn(function()
		while true do
			task.wait(0.1)
			if gState.gripToken ~= token or not gState.gripping then
				return
			end
			if not getAlive(gripper) or not getAlive(victim) or not vState.downed then
				cancelGrip(gripper)
				return
			end
			if os.clock() - started >= GRIP_DURATION then
				finishGrip(gripper, victim)
				return
			end
		end
	end)
end)

local function performPunch(attackerModel, hand, damage, heavy, step)
	if not getAlive(attackerModel) then
		return
	end
	if getState(attackerModel).blocking then
		return
	end
	if attackerModel:GetAttribute("KnockedDown") == true then
		return
	end
	if attackerModel:GetAttribute("Stunned") == true then
		return
	end

	step = step or (heavy and Config.ComboLength) or 1
	local attackerState = getState(attackerModel)
	attackerState.punchToken = (attackerState.punchToken or 0) + 1
	local punchToken = attackerState.punchToken
	PunchFX:FireAllClients(attackerModel, hand, heavy == true, step)

	task.delay(styleTable(attackerModel, Config.MaybePunchWindups, Config.PunchWindups)[step] or Config.PunchWindup, function()
		if attackerState.punchToken ~= punchToken then
			return -- feinted or parried
		end
		if not getAlive(attackerModel) then
			return
		end
		if getState(attackerModel).blocking then
			return
		end
		if attackerModel:GetAttribute("KnockedDown") == true then
			return
		end
		if attackerModel:GetAttribute("Stunned") == true then
			return
		end
		if attackerModel:GetAttribute("RibcageGrabbed") == true then
			return
		end
		local _, _, hrp = getAlive(attackerModel)
		if not hrp then
			return
		end
		local target = findTarget(attackerModel, hrp, hand)
		if target then
			local dealt = applyDamage(attackerModel, target, damage)
			if heavy and dealt then
				knockback(target, attackerModel)
			end
		end
	end)
end

--==========================================================================--
-- Player remotes
--==========================================================================--

PunchRemote.OnServerEvent:Connect(function(player, hand)
	local request = getRequest(player)
	local now = os.clock()

	if now - request.lastPunchRequest < 0.08 then
		return
	end
	request.lastPunchRequest = now

	local character = getAlive(player.Character)
	if not character then
		return
	end
	local state = getState(character)
	if state.blocking then
		return
	end
	if character:GetAttribute("KnockedDown") == true then
		return
	end
	if character:GetAttribute("Stunned") == true or now < state.stunUntil then
		return
	end
	if state.gripping then
		return
	end
	if character:GetAttribute("RibcageMode") == 2 or character:GetAttribute("RibcageGrabbed") == true then
		return -- Stage 2 does the fighting, not the fists (Stage 1 punches as normal)
	end
	if now < request.comboLockUntil then
		return
	end
	if now - request.lastPunch < (request.punchCooldown or Config.PunchCooldown) then
		return
	end
	if now - request.lastPunch > Config.ComboResetTime then
		request.comboCount = 0
	end

	request.lastPunch = now
	hand = (hand == "Left") and "Left" or "Right"

	request.comboCount = request.comboCount + 1
	local step = request.comboCount
	local cdTable = styleTable(character, Config.MaybePunchCooldowns, Config.PunchCooldowns)
	request.punchCooldown = cdTable[math.min(step, #cdTable)]
	local heavy = false
	if request.comboCount >= Config.ComboLength then
		heavy = true
		request.comboCount = 0
		request.comboLockUntil = now + Config.ComboFinisherCooldown
	end
	character:SetAttribute("ComboStep", request.comboCount)

	performPunch(character, hand, heavy and Config.PunchFinisherDamage or Config.PunchDamage, heavy, step)
end)

--==========================================================================--
-- Dash / feint
--==========================================================================--

local function canAct(character, state, now)
	if character:GetAttribute("KnockedDown") == true or character:GetAttribute("Stunned") == true or now < state.stunUntil then
		return false
	end
	if state.blocking or state.gripping then
		return false
	end
	if character:GetAttribute("RibcageMode") == 2 or character:GetAttribute("RibcageGrabbed") == true then
		return false
	end
	return true
end

local DASH_DIRS = { Forward = true, Back = true, Left = true, Right = true }

DashRemote.OnServerEvent:Connect(function(player, dirName)
	if not DASH_DIRS[dirName] then
		return
	end
	local request = getRequest(player)
	local now = os.clock()
	if now - (request.lastDash or 0) < Config.DashCooldown * 0.9 then
		return
	end
	local character = getAlive(player.Character)
	if not character then
		return
	end
	local state = getState(character)
	if not canAct(character, state, now) then
		return
	end
	request.lastDash = now
	state.dashUntil = now + Config.DashInvulnerability
	DashFX:FireAllClients(character, dirName)
end)

FeintRemote.OnServerEvent:Connect(function(player)
	local request = getRequest(player)
	local now = os.clock()
	if now - (request.lastFeint or 0) < 0.3 then
		return
	end
	local character = getAlive(player.Character)
	if not character then
		return
	end
	local state = getState(character)
	local windup = (Config.PunchWindups[math.max(1, request.comboCount > 0 and request.comboCount or Config.ComboLength)] or Config.PunchWindup)
	if now - request.lastPunch > windup + 0.12 then
		return -- nothing left to cancel
	end
	request.lastFeint = now
	state.punchToken = (state.punchToken or 0) + 1 -- the pending hit never lands
	request.lastPunch = now - (request.punchCooldown or Config.PunchCooldown) + 0.25
	FeintFX:FireAllClients(character)
end)

BlockRemote.OnServerEvent:Connect(function(player, blocking)
	if typeof(blocking) ~= "boolean" then
		return
	end

	local request = getRequest(player)
	local now = os.clock()
	if now - request.lastBlockRequest < 0.08 then
		return
	end
	request.lastBlockRequest = now

	local character = getAlive(player.Character)
	if not character then
		return
	end

	local state = getState(character)
	if blocking then
		if character:GetAttribute("KnockedDown") == true then
			return
		end
		if character:GetAttribute("Stunned") == true or now < state.stunUntil then
			return
		end
		if state.gripping then
			return
		end
		if now < state.blockBreakUntil then
			return
		end
		if character:GetAttribute("GuardBroken") == true then
			return
		end
		if character:GetAttribute("RibcageGrabbed") == true or character:GetAttribute("RibcageBusy") == true then
			return
		end
		if not state.blocking then
			setBlocking(character, true)
		end
		tryActivateRibcage(player, character, state, now)
	elseif state.blocking then
		setBlocking(character, false)
		setRibcageActive(character, false)
	end
end)

-- E cycles the Ribcage: Stage 1 -> Stage 2 -> off -> Stage 1, as before.
-- Toggling never clears the guard cooldown, so it cannot be bypassed.
Ability.OnServerEvent:Connect(function(player, action)
	if action ~= "toggleRibcage" then
		return
	end
	local request = getRequest(player)
	local now = os.clock()
	if now - request.lastAbilityToggle < 0.2 then
		return
	end
	request.lastAbilityToggle = now
	local character = getAlive(player.Character)
	if not character then
		return
	end
	RibcageServer.cycle(character)
end)

--==========================================================================--
-- Ribcage ability (RibcageServer does the work; it borrows these rules)
--==========================================================================--

local function onRibcageModeChanged(model, mode)
	if not model.Parent then
		return
	end
	local state = getState(model)
	local player = Players:GetPlayerFromCharacter(model)
	if player then
		local request = getRequest(player)
		request.ribcageEquipped = mode > 0
		request.ribcageStage = math.max(mode, 1)
		refreshRibcageAttributes(player, model)
		if mode > 0 and state.blocking then
			tryActivateRibcage(player, model, state, os.clock())
		elseif mode == 0 then
			setRibcageActive(model, false)
		end
	else
		model:SetAttribute("RibcageStage", math.max(mode, 1))
		if mode == 0 then
			setRibcageActive(model, false)
		end
	end
end

RibcageServer.init({
	getState = getState,
	getAlive = getAlive,
	getCombatants = getCombatants,
	applyDamage = applyDamage,
	setBlocking = setBlocking,
	setRibcageActive = setRibcageActive,
	addCombatTag = addCombatTag,
	restoreMovement = restoreMovement,
	knockback = knockback,
	onModeChanged = onRibcageModeChanged,
})

--==========================================================================--
-- Players
--==========================================================================--

local function onCharacter(player, character)
	local state = getState(character)
	state.blocking = false
	state.tagUntil = 0
	state.knockedDown = false
	state.knockdownCooldownUntil = 0
	state.blockHits = 0
	state.stunUntil = 0
	state.stunImmuneUntil = 0
	state.stunToken = 0
	state.blockBreakUntil = 0
	state.lastHitAt = 0
	state.lastStunAt = 0
	state.stunChainStart = 0
	character:SetAttribute("Blocking", false)
	character:SetAttribute("KnockedDown", false)
	character:SetAttribute("CombatTagged", false)
	character:SetAttribute("ComboStep", 0)
	character:SetAttribute("Stunned", false)
	character:SetAttribute("GuardBroken", false)
	character:SetAttribute("GuardType", nil)
	character:SetAttribute("BlockHits", 0)
	character:SetAttribute("RibcageActive", false)
	CombatTag:FireClient(player, 0)

	local request = getRequest(player)
	RibcageServer.resetCharacter(character, request.ribcageEquipped and 1 or 0)
	request.lastPunch = 0
	request.lastPunchRequest = 0
	request.lastBlockRequest = 0
	request.comboCount = 0
	request.comboLockUntil = 0
	request.lastAbilityToggle = 0
	refreshRibcageAttributes(player, character)
	if request.ribcageCooldownUntil > os.clock() then
		startRibcageCooldown(player, character)
	else
		character:SetAttribute("RibcageCooldownEnd", 0)
	end

	local humanoid = character:WaitForChild("Humanoid", 10)
	if not humanoid then
		return
	end
	humanoid.MaxHealth = Config.MaxHealth
	humanoid.Health = Config.MaxHealth
	humanoid.WalkSpeed = Config.NormalWalkSpeed

	-- The default character regen would heal right through the combat tag.
	local defaultHealth = character:FindFirstChild("Health")
	if defaultHealth and defaultHealth:IsA("Script") then
		defaultHealth:Destroy()
	end

	humanoid.Died:Connect(function()
		local diedState = getState(character)
		diedState.blocking = false
		diedState.knockedDown = false
		diedState.blockHits = 0
		diedState.stunUntil = 0
		diedState.blockBreakUntil = 0
		diedState.lastStunAt = 0
		diedState.stunChainStart = 0
		character:SetAttribute("Blocking", false)
		character:SetAttribute("KnockedDown", false)
		character:SetAttribute("CombatTagged", false)
		character:SetAttribute("Stunned", false)
		character:SetAttribute("GuardBroken", false)
		character:SetAttribute("GuardType", nil)
		character:SetAttribute("BlockHits", 0)
		character:SetAttribute("RibcageActive", false)
		RibcageServer.onDowned(character)
		CombatTag:FireClient(player, 0)
	end)

	-- Some avatar accessories hang right where the fists are; they read as
	-- random props on the hands, so strip anything sitting on a hand.
	task.spawn(function()
		local function stripIfOnHand(accessory)
			if not accessory.Parent or not accessory:IsA("Accessory") then
				return
			end
			local handle = accessory:FindFirstChild("Handle")
			if not handle then
				return
			end
			for _, name in ipairs({ "Right Arm", "Left Arm" }) do
				local arm = character:FindFirstChild(name)
				if arm then
					local hand = arm.CFrame * CFrame.new(0, -arm.Size.Y * 0.5, 0)
					if (handle.Position - hand.Position).Magnitude < 1.4 then
						accessory:Destroy()
						return
					end
				end
			end
		end

		local function scan()
			for _, child in ipairs(character:GetChildren()) do
				if child:IsA("Accessory") then
					stripIfOnHand(child)
				end
			end
		end

		scan()
		character.ChildAdded:Connect(function(child)
			if child:IsA("Accessory") then
				task.wait(0.2)
				stripIfOnHand(child)
			end
		end)
		for i = 1, 4 do
			task.wait(0.5)
			if not character.Parent then
				return
			end
			scan()
		end
	end)
end

local function hookPlayer(player)
	getRequest(player)
	if player.Character then
		onCharacter(player, player.Character)
	end
	player.CharacterAdded:Connect(function(character)
		onCharacter(player, character)
	end)
end

for _, player in ipairs(Players:GetPlayers()) do
	hookPlayer(player)
end
Players.PlayerAdded:Connect(hookPlayer)
Players.PlayerRemoving:Connect(function(player)
	playerRequests[player] = nil
end)

task.spawn(function()
	while true do
		task.wait(0.5)
		local now = os.clock()
		for _, player in ipairs(Players:GetPlayers()) do
			local character, humanoid = getAlive(player.Character)
			if humanoid then
				local state = getState(character)
				local tagged = now < state.tagUntil
				if state.tagUntil > 0 and not tagged then
					state.tagUntil = 0
					character:SetAttribute("CombatTagged", false)
				end
				local canHeal = not state.blocking and not state.knockedDown and not tagged
				if canHeal and humanoid.Health < humanoid.MaxHealth then
					humanoid.Health = math.min(humanoid.MaxHealth, humanoid.Health + Config.RegenRate * 0.5)
				end
			end
		end
	end
end)

--==========================================================================--
-- Training NPC
--==========================================================================--

local setupNPC
local spawnNPC

local function updateNPCHealthBar(npc)
	local bar = npc:FindFirstChild("HealthBar")
	local humanoid = npc:FindFirstChildOfClass("Humanoid")
	if not bar or not humanoid then
		return
	end
	local root = bar:FindFirstChild("Root")
	local barBG = root and root:FindFirstChild("BarBG")
	local fill = barBG and barBG:FindFirstChild("Fill")
	if not fill then
		return
	end

	local maxHealth = math.max(humanoid.MaxHealth, 1)
	local frac = math.clamp(humanoid.Health / maxHealth, 0, 1)
	fill.Size = UDim2.fromScale(frac, 1)
	bar.Enabled = humanoid.Health > 0

	local stroke = barBG:FindFirstChildOfClass("UIStroke")
	if stroke then
		if frac > 0.5 then
			stroke.Color = Color3.fromRGB(150, 52, 62)
		elseif frac > 0.25 then
			stroke.Color = Color3.fromRGB(226, 128, 52)
		else
			stroke.Color = Color3.fromRGB(255, 96, 96)
		end
	end
end

local function findNearestPlayer(position)
	local bestPlayer, bestHrp, bestDist = nil, nil, math.huge
	for _, player in ipairs(Players:GetPlayers()) do
		local _, _, hrp = getAlive(player.Character)
		if hrp and player.Character:GetAttribute("Downed") == true then
			hrp = nil -- the dummy leaves knocked players alone
		end
		if hrp then
			local delta = hrp.Position - position
			local flat = Vector3.new(delta.X, 0, delta.Z)
			local dist = flat.Magnitude
			if dist <= Config.NPCDetectionRange and dist < bestDist then
				bestPlayer, bestHrp, bestDist = player, hrp, dist
			end
		end
	end
	return bestPlayer, bestHrp, bestDist
end

local function faceTowards(hrp, targetPosition)
	local delta = targetPosition - hrp.Position
	local flat = Vector3.new(delta.X, 0, delta.Z)
	if flat.Magnitude < 0.1 then
		return
	end
	local goal = hrp.Position + flat.Unit
	hrp.CFrame = CFrame.lookAt(hrp.Position, Vector3.new(goal.X, hrp.Position.Y, goal.Z))
end

setupNPC = function(npc)
	local humanoid = npc:FindFirstChildOfClass("Humanoid")
	if not humanoid then
		return
	end

	humanoid.MaxHealth = Config.NPCMaxHealth
	humanoid.Health = Config.NPCMaxHealth
	humanoid.WalkSpeed = 0
	humanoid.AutoRotate = true
	humanoid.BreakJointsOnDeath = true
	humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None

	local state = getState(npc)
	state.blocking = false
	state.tagUntil = 0
	state.knockedDown = false
	state.knockdownCooldownUntil = 0
	state.blockHits = 0
	state.stunUntil = 0
	state.stunImmuneUntil = 0
	state.stunToken = 0
	state.blockBreakUntil = 0
	state.lastHitAt = 0
	state.lastStunAt = 0
	state.stunChainStart = 0
	npc:SetAttribute("Blocking", false)
	npc:SetAttribute("KnockedDown", false)
	npc:SetAttribute("Stunned", false)
	npc:SetAttribute("GuardBroken", false)
	npc:SetAttribute("BlockHits", 0)

	updateNPCHealthBar(npc)
	humanoid.HealthChanged:Connect(function()
		updateNPCHealthBar(npc)
	end)

	local spawnCF = npc:GetPivot()
	local dead = false

	humanoid.Died:Connect(function()
		dead = true
		updateNPCHealthBar(npc)
		task.delay(Config.NPCRespawnDelay, function()
			if npc.Parent then
				npc:Destroy()
			end
			spawnNPC()
		end)
	end)

	task.spawn(function()
		local nextHand = "Right"
		local lastAttack = 0
		local comboCount = 0
		local homePosition = spawnCF.Position
		local homeLook = spawnCF.LookVector

		while npc.Parent and not dead do
			local _, npcHumanoid, npcHrp = getAlive(npc)
			if npcHumanoid then
				if npc:GetAttribute("KnockedDown") == true then
					npcHumanoid.WalkSpeed = 0
				elseif npc:GetAttribute("RibcageGrabbed") == true then
					npcHumanoid.WalkSpeed = 0
				elseif npc:GetAttribute("Stunned") == true then
					npcHumanoid.WalkSpeed = 0
					npcHumanoid:MoveTo(npcHrp.Position)
				else
					local _, targetHrp = findNearestPlayer(npcHrp.Position)
					if targetHrp then
						local delta = targetHrp.Position - npcHrp.Position
						local flat = Vector3.new(delta.X, 0, delta.Z)
						local dist = flat.Magnitude

						if dist > 0.3 then
							local goal = Vector3.new(targetHrp.Position.X, npcHrp.Position.Y, targetHrp.Position.Z) - flat.Unit * (Config.NPCAttackRange * 0.8)
							if dist > Config.NPCAttackRange then
								npcHumanoid.WalkSpeed = Config.NPCChaseSpeed
								npcHumanoid:MoveTo(goal)
							else
								npcHumanoid.WalkSpeed = 0
								npcHumanoid:MoveTo(npcHrp.Position)
							end
						end

						if dist <= Config.NPCAttackRange then
							faceTowards(npcHrp, targetHrp.Position)
						end

						local now = os.clock()
						if dist <= Config.NPCAttackRange and (now - lastAttack) >= Config.NPCAttackCooldown then
							if now - lastAttack > Config.ComboResetTime then
								comboCount = 0
							end
							lastAttack = now
							comboCount = comboCount + 1
							if comboCount == 1 then
								nextHand = "Right"
							end
							local step = comboCount
							local heavy = comboCount >= Config.ComboLength
							if heavy then
								comboCount = 0
							end
							performPunch(npc, nextHand, heavy and Config.NPCFinisherDamage or Config.NPCDamage, heavy, step)
							nextHand = (nextHand == "Right") and "Left" or "Right"
						end
					else
						-- The player left the area: walk back to the post.
						local current = npcHrp.Position
						local toHome = Vector3.new(homePosition.X - current.X, 0, homePosition.Z - current.Z)
						if toHome.Magnitude > 1.2 then
							npcHumanoid.WalkSpeed = Config.NPCChaseSpeed
							npcHumanoid:MoveTo(homePosition)
						else
							npcHumanoid.WalkSpeed = 0
							npcHumanoid:MoveTo(current)
							faceTowards(npcHrp, npcHrp.Position + Vector3.new(homeLook.X, 0, homeLook.Z))
						end
					end
				end
			end
			task.wait(0.15)
		end
	end)
end

spawnNPC = function()
	local template = ServerStorage:FindFirstChild(NPC_TEMPLATE)
	if not template then
		return nil
	end
	local npc = template:Clone()
	npc.Name = NPC_NAME
	npc.Parent = getNPCFolder()
	setupNPC(npc)
	return npc
end

do
	local folder = getNPCFolder()
	local existing = folder:FindFirstChild(NPC_NAME)
	if existing then
		local template = existing:Clone()
		template.Name = NPC_TEMPLATE
		template.Parent = ServerStorage
		setupNPC(existing)
	else
		spawnNPC()
	end
end
