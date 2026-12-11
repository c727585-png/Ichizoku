-- Rock Lee Style, server side.
-- Own remotes, own cooldowns, own hit detection. It never touches
-- CombatServer; it only reuses the game's existing presentation remotes
-- (hit reaction, damage numbers, knockback) so hits look like the rest of
-- the game.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage:WaitForChild("LeeStyleConfig"))

local ALLOWED_USER_ID = 1183885868
local STYLE_NAME = "RockLee"

local remotes = ReplicatedStorage:FindFirstChild("LeeStyleRemotes")
if not remotes then
	remotes = Instance.new("Folder")
	remotes.Name = "LeeStyleRemotes"
	remotes.Parent = ReplicatedStorage
end

local function getRemote(name)
	local remote = remotes:FindFirstChild(name)
	if not remote then
		remote = Instance.new("RemoteEvent")
		remote.Name = name
		remote.Parent = remotes
	end
	return remote
end

local StyleRemote = getRemote("Style")   -- client -> server: equip / unequip
local AttackRemote = getRemote("Attack") -- client -> server: "M1" | "Leaf" | "Rising" | "Dash"
local FXRemote = getRemote("FX")         -- server -> clients: play an animation

local combatRemotes = ReplicatedStorage:WaitForChild("CombatRemotes", 10)
local HitReact = combatRemotes and combatRemotes:FindFirstChild("HitReact")
local Damaged = combatRemotes and combatRemotes:FindFirstChild("Damaged")
local Knockback = combatRemotes and combatRemotes:FindFirstChild("Knockback")

---------------------------------------------------------------------------
-- Per-player state
---------------------------------------------------------------------------
local states = {}

local function getState(player)
	local state = states[player]
	if not state then
		state = { step = 0, lastM1 = 0, lockUntil = 0, cooldowns = {} }
		states[player] = state
	end
	return state
end

local function resetState(player)
	local state = getState(player)
	state.step = 0
	state.lastM1 = 0
	state.lockUntil = 0
end

local function watchPlayer(player)
	player.CharacterAdded:Connect(function()
		resetState(player)
	end)
end

Players.PlayerAdded:Connect(watchPlayer)
for _, player in ipairs(Players:GetPlayers()) do
	watchPlayer(player)
end
Players.PlayerRemoving:Connect(function(player)
	states[player] = nil
end)

---------------------------------------------------------------------------
-- Equip / unequip (the scroll menu fires this). Only the allowed user
-- can ever get the style, no matter what a client sends.
---------------------------------------------------------------------------
StyleRemote.OnServerEvent:Connect(function(player, action)
	if player.UserId ~= ALLOWED_USER_ID or action ~= "Toggle" then
		return
	end
	if player:GetAttribute("CombatStyle") == STYLE_NAME then
		player:SetAttribute("CombatStyle", nil)
	else
		player:SetAttribute("CombatStyle", STYLE_NAME)
	end
	resetState(player)
end)

---------------------------------------------------------------------------
-- Validation + hit detection
---------------------------------------------------------------------------
local BLOCKING_ATTRIBUTES = { "Blocking", "KnockedDown", "Stunned", "Downed", "Gripping", "GuardBroken", "RibcageGrabbed" }

local function getFighter(player)
	if player.UserId ~= ALLOWED_USER_ID or player:GetAttribute("CombatStyle") ~= STYLE_NAME then
		return nil
	end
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

local function collectTargets(attackerCharacter)
	local list = {}
	for _, other in ipairs(Players:GetPlayers()) do
		local character = other.Character
		if character and character ~= attackerCharacter then
			table.insert(list, character)
		end
	end
	local npcs = workspace:FindFirstChild("CombatNPCs")
	if npcs then
		for _, model in ipairs(npcs:GetChildren()) do
			if model:IsA("Model") and model ~= attackerCharacter then
				table.insert(list, model)
			end
		end
	end
	return list
end

local function inHitbox(attackerHrp, targetHrp, spec)
	local rel = attackerHrp.CFrame:PointToObjectSpace(targetHrp.Position)
	if math.abs(rel.Y) > 5 then
		return false
	end
	if spec.radius then
		return Vector3.new(rel.X, 0, rel.Z).Magnitude <= spec.radius
	end
	local forward = -rel.Z
	return forward >= -1 and forward <= spec.range and math.abs(rel.X) <= spec.halfWidth
end

local function flatDirection(fromPosition, toPosition, fallback)
	local delta = Vector3.new(toPosition.X - fromPosition.X, 0, toPosition.Z - fromPosition.Z)
	if delta.Magnitude > 0.05 then
		return delta.Unit
	end
	return fallback
end

local function launch(victim, humanoid, hrp, direction, knock)
	local victimPlayer = Players:GetPlayerFromCharacter(victim)
	if victimPlayer then
		-- a player's character is owned by their client, so it applies the push
		if Knockback then
			Knockback:FireClient(victimPlayer, direction, knock.speed, knock.up, knock.duration, knock.recovery)
		end
		return
	end
	humanoid.PlatformStand = true
	hrp.AssemblyLinearVelocity = direction * knock.speed + Vector3.new(0, knock.up, 0)
	hrp.AssemblyAngularVelocity = Vector3.new(math.random(-4, 4), math.random(-4, 4), math.random(-4, 4))
	task.delay(knock.duration + knock.recovery, function()
		if victim.Parent and humanoid.Health > 0 then
			humanoid.PlatformStand = false
			pcall(function()
				humanoid:ChangeState(Enum.HumanoidStateType.GettingUp)
			end)
		end
	end)
end

local function hitTarget(attackerCharacter, attackerHrp, victim, damage, knock)
	local humanoid = victim:FindFirstChildOfClass("Humanoid")
	local hrp = victim:FindFirstChild("HumanoidRootPart")
	if not humanoid or not hrp or humanoid.Health <= 0 then
		return
	end
	if victim:GetAttribute("KnockedDown") == true then
		return
	end

	local blocked = victim:GetAttribute("Blocking") == true
	local amount = damage * (blocked and Config.BlockedDamageMultiplier or 1)
	-- Lee Style never delivers the killing blow: lethal damage is left at
	-- 1 HP so the normal system's knockdown / grip rules stay in charge.
	amount = math.min(amount, humanoid.Health - 1)
	if amount > 0 then
		humanoid:TakeDamage(amount)
		local victimPlayer = Players:GetPlayerFromCharacter(victim)
		if victimPlayer and Damaged then
			Damaged:FireClient(victimPlayer, { amount = math.floor(amount + 0.5), blocked = blocked })
		end
	end
	if blocked then
		return
	end

	if HitReact then
		HitReact:FireAllClients(victim, attackerCharacter, math.random(1, 2))
	end
	if knock then
		local direction = flatDirection(attackerHrp.Position, hrp.Position, attackerHrp.CFrame.LookVector)
		launch(victim, humanoid, hrp, direction, knock)
	end
end

-- Lands the attack after its windup, unless the attacker was interrupted.
local function resolveHit(player, character, spec)
	local fighter, _, hrp = getFighter(player)
	if fighter ~= character then
		return
	end
	for _, victim in ipairs(collectTargets(character)) do
		local victimHrp = victim:FindFirstChild("HumanoidRootPart")
		if victimHrp and inHitbox(hrp, victimHrp, spec) then
			hitTarget(character, hrp, victim, spec.damage, spec.knock)
		end
	end
end

local function offCooldown(state, key, seconds, now)
	if now < (state.cooldowns[key] or 0) then
		return false
	end
	state.cooldowns[key] = now + seconds
	return true
end

---------------------------------------------------------------------------
-- Attacks
---------------------------------------------------------------------------
AttackRemote.OnServerEvent:Connect(function(player, kind)
	if typeof(kind) ~= "string" then
		return
	end
	local character = getFighter(player)
	if not character then
		return
	end
	local state = getState(player)
	local now = os.clock()
	if now < state.lockUntil then
		return
	end

	if kind == "M1" then
		if now - state.lastM1 > Config.ComboResetTime then
			state.step = 0
		end
		local step = state.step + 1
		local move = Config.Combo[step]
		state.step = (step >= #Config.Combo) and 0 or step
		state.lastM1 = now
		state.lockUntil = now + move.lock * 0.85
		FXRemote:FireAllClients(character, "M1", step)
		task.delay(move.windup, function()
			resolveHit(player, character, move)
		end)

	elseif kind == "Leaf" or kind == "Rising" then
		local spec = Config[kind]
		if not offCooldown(state, kind, spec.cooldown, now) then
			return
		end
		state.lockUntil = now + spec.lock * 0.85
		FXRemote:FireAllClients(character, kind)
		task.delay(spec.windup, function()
			resolveHit(player, character, spec)
		end)

	elseif kind == "Dash" then
		local spec = Config.Dash
		if not offCooldown(state, kind, spec.cooldown, now) then
			return
		end
		state.lockUntil = now + spec.lock * 0.85
		FXRemote:FireAllClients(character, "Dash")
	end
end)
