--[[
	RibcageServer  (ModuleScript, ServerScriptService)

	Server side of the Ribcage ability. CombatServer requires this and hands it
	the shared combat functions (damage, block state, knockback, combatant
	list), so the Ribcage uses the same damage, block, stun and knock rules as
	everything else.

	  E     Stage 1 -> Stage 2 -> off -> Stage 1

	Stage 1 is the original guard cage and is handled by CombatServer exactly
	as before: it appears while blocking, shatters on a guard break, and the
	player's normal M1 punches keep working. This module never moves Stage 1
	and Stage 1 never touches stamina.

	Stage 2 fights on its own (the character itself does not animate):
	  LMB   4-hit combo: hook, hook, hook, overhand smash. The smash slams the
	        enemy into the ground; after it the combo is on a short cooldown.
	  F     the Ribcage guards (sturdier than Stage 1)
	  R     Grab: catch, lift, four squeezes, then hurl the enemy away

	Stamina: CombatConfig.Ribcage.StaminaMax seconds (3 minutes), drained only
	while Stage 2 is out and refilled otherwise. At 0 Stage 2 collapses back to
	Stage 1.

	Hitboxes are server-side only. Each swing samples the same keyframed pose
	the clients draw (RibcageMoves), so the hitbox travels with the hand. Only
	the active frames hit, each enemy at most once per swing, never the owner
	and never anyone behind the Ribcage.

	Attributes set on the character (players and NPCs):
	  RibcageMode          0 off / 1 Stage 1 / 2 Stage 2
	  RibcageStamina       seconds left (RibcageStaminaMax alongside)
	  RibcageAction        "id;Move;serverStartTime" - the Stage 2 move playing
	  RibcageBusy          a Stage 2 move is playing
	  RibcageGrabbed       this character is held by someone's Ribcage
	  RibcageGrabReadyAt   server time when Grab is ready again
	  RibcageComboStep     the last combo hit thrown (1-4, 0 = none)
	  RibcageComboReadyAt  server time when the combo can start again
	  RibcageDenied / RibcageDepletedAt   server times, for the HUD

	NPCs can use it too:
	  RibcageServer.setMode(npc, 1 or 2)
	  RibcageServer.swing(npc)           (Stage 2)
	  RibcageServer.grab(npc)            (Stage 2)
	  RibcageServer.setGuard(npc, true / false)
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Debris = game:GetService("Debris")

local Config = require(ReplicatedStorage:WaitForChild("CombatConfig"))
local Moves = require(ReplicatedStorage:WaitForChild("RibcageMoves"))
local Tuning = Config.Ribcage

local Remotes = ReplicatedStorage:WaitForChild("CombatRemotes")
local RibcageRemote = Remotes:FindFirstChild("Ribcage")
if not RibcageRemote then
	RibcageRemote = Instance.new("RemoteEvent")
	RibcageRemote.Name = "Ribcage"
	RibcageRemote.Parent = Remotes
end

local BODY_RADIUS = 1.0 -- half the width of a body, added to every hitbox
local BODY_UP = 1.7 -- body segment above the HumanoidRootPart centre
local BODY_DOWN = 2.6 -- ... and below it
local SNAP_TIME = 0.15 -- a caught enemy slides into the hand over this long

local RibcageServer = {}

local ctx = nil
local started = false
local data = setmetatable({}, { __mode = "k" })
local running = {}

local function stats(mode)
	return Tuning[mode] or Tuning[1]
end

local function serverNow()
	return workspace:GetServerTimeNow()
end

local function setAttr(model, name, value)
	if model.Parent and model:GetAttribute(name) ~= value then
		model:SetAttribute(name, value)
	end
end

local function getData(model)
	local d = data[model]
	if not d then
		d = {
			mode = 0,
			stamina = Tuning.StaminaMax,
			lastToggle = 0,
			lastSwing = -math.huge,
			lastRemote = 0,
			comboStep = 0,
			comboReadyAt = 0,
			grabReadyAt = 0,
			grabImmuneUntil = 0,
			actionId = 0,
			publishedAt = 0,
		}
		data[model] = d
	end
	return d
end

local function publishStamina(model, d, force)
	local now = os.clock()
	if not force and now - d.publishedAt < 0.25 then
		return
	end
	d.publishedAt = now
	setAttr(model, "RibcageStamina", math.floor(d.stamina * 10 + 0.5) / 10)
	setAttr(model, "RibcageStaminaMax", Tuning.StaminaMax)
end

local function publishAction(model, d, move)
	d.actionId = d.actionId + 1
	if model.Parent then
		model:SetAttribute("RibcageAction", string.format("%d;%s;%.3f", d.actionId, move, serverNow()))
	end
end

local function flatLook(hrp)
	local look = hrp.CFrame.LookVector
	local flat = Vector3.new(look.X, 0, look.Z)
	if flat.Magnitude < 0.001 then
		return Vector3.new(0, 0, -1)
	end
	return flat.Unit
end

-- The victim must be in front of the Ribcage, never behind it.
local function inFront(hrp, victimHrp)
	local delta = victimHrp.Position - hrp.Position
	local flat = Vector3.new(delta.X, 0, delta.Z)
	if flat.Magnitude < 0.5 then
		return true
	end
	return flat.Unit:Dot(flatLook(hrp)) > Tuning.FrontDot
end

-- Distance from a point to the victim's body (a vertical segment).
local function bodyDistance(point, victimHrp)
	local p = victimHrp.Position
	local y = math.clamp(point.Y, p.Y - BODY_DOWN, p.Y + BODY_UP)
	return (Vector3.new(p.X, y, p.Z) - point).Magnitude
end

local function debugSphere(point, radius, color)
	local ball = Instance.new("Part")
	ball.Name = "RibcageHitboxDebug"
	ball.Shape = Enum.PartType.Ball
	ball.Anchored = true
	ball.CanCollide = false
	ball.CanQuery = false
	ball.CanTouch = false
	ball.CastShadow = false
	ball.Material = Enum.Material.ForceField
	ball.Color = color or Color3.fromRGB(255, 60, 60)
	ball.Transparency = 0.4
	ball.Size = Vector3.new(radius * 2, radius * 2, radius * 2)
	ball.CFrame = CFrame.new(point)
	ball.Parent = workspace
	Debris:AddItem(ball, 0.25)
end

-- Why this model's Ribcage can't start a move right now (nil = it can).
local function whyNot(model, d)
	local alive, humanoid, hrp = ctx.getAlive(model)
	if not alive then
		return "dead"
	end
	if d.mode ~= 2 then
		return "stage" -- Stage 1 has no moves of its own; the fists do the fighting
	end
	local state = ctx.getState(model)
	local now = os.clock()
	if state.blocking then
		return "blocking"
	end
	if model:GetAttribute("Stunned") == true or now < (state.stunUntil or 0) then
		return "stunned"
	end
	if model:GetAttribute("KnockedDown") == true or model:GetAttribute("Downed") == true then
		return "down"
	end
	if model:GetAttribute("GuardBroken") == true or now < (state.blockBreakUntil or 0) then
		return "guardBroken"
	end
	if model:GetAttribute("RibcageGrabbed") == true then
		return "grabbed"
	end
	if state.gripping or model:GetAttribute("BeingGripped") == true then
		return "gripping"
	end
	if running[model] then
		return "busy"
	end
	return nil, humanoid, hrp
end

-- Something knocked this Ribcage's owner out of the move it is playing.
local function interrupted(model)
	return model:GetAttribute("Stunned") == true
		or model:GetAttribute("KnockedDown") == true
		or model:GetAttribute("Downed") == true
		or model:GetAttribute("RibcageGrabbed") == true
		or model:GetAttribute("BeingGripped") == true
end

----------------------------------------------------------------------
-- moves
----------------------------------------------------------------------

local release -- forward declaration

local function newAction(model, d, move, hrp)
	local baseCF, scale = Moves.groundFrame(model)
	if not baseCF then
		return nil
	end
	local act = {
		move = move,
		def = Moves.Defs[move],
		start = os.clock(),
		hits = {},
		pose = {},
		G = hrp.CFrame:ToObjectSpace(baseCF),
		skeleton = Moves.rig(ReplicatedStorage:FindFirstChild(Moves.TEMPLATE), scale),
		stage = d.mode,
	}
	running[model] = act
	setAttr(model, "RibcageBusy", true)
	publishAction(model, d, move)
	return act
end

local function finishAction(model, cancelled)
	local act = running[model]
	if not act then
		return
	end
	running[model] = nil
	if act.victim then
		release(model, act)
	end
	if act.rooted and model.Parent then
		local state = ctx.getState(model)
		if not state.knockedDown and not state.downed and model:GetAttribute("RibcageGrabbed") ~= true then
			ctx.restoreMovement(model, state)
		end
	end
	if model.Parent then
		setAttr(model, "RibcageBusy", false)
		if cancelled then
			publishAction(model, getData(model), "None")
		end
	end
end

-- Replaces the running move with another that carries straight on from it.
local function switchAction(model, act, move)
	local d = getData(model)
	local nextAct = {
		move = move,
		def = Moves.Defs[move],
		start = os.clock(),
		hits = {},
		pose = {},
		G = act.G,
		skeleton = act.skeleton,
		stage = act.stage,
		rooted = act.rooted,
	}
	running[model] = nextAct
	publishAction(model, d, move)
	return nextAct
end

local function worldPoint(act, hrp, t, which)
	local pose = Moves.sample(act.move, t, act.pose)
	return (hrp.CFrame * act.G) * Moves.point(act.skeleton, pose, which)
end

local function sweep(model, act, hrp, t)
	local point = worldPoint(act, hrp, t, act.def.hit.point)
	local radius = act.radius
	if Tuning.DebugHitboxes then
		debugSphere(point, radius)
	end
	for _, victim in ipairs(ctx.getCombatants()) do
		if victim ~= model and not act.hits[victim] then
			local alive, _, victimHrp = ctx.getAlive(victim)
			if alive
				and victim:GetAttribute("Downed") ~= true
				and victim:GetAttribute("KnockedDown") ~= true
				and inFront(hrp, victimHrp)
				and bodyDistance(point, victimHrp) <= radius + BODY_RADIUS then
				act.hits[victim] = true
				local dealt = ctx.applyDamage(model, victim, act.damage)
				RibcageRemote:FireAllClients("Hit", point, act.stage)
				if act.slam and dealt and victim:GetAttribute("Downed") ~= true and ctx.getAlive(victim) then
					-- the smash drives them into the floor
					local slam = act.slam
					ctx.knockback(victim, model, {
						speed = slam.SlamSpeed,
						up = -slam.SlamDown,
						duration = slam.SlamKnockdown,
						recovery = slam.SlamRecovery,
						slam = true,
						force = true,
					})
				end
			end
		end
	end
end

----------------------------------------------------------------------
-- Grab and Squeeze
----------------------------------------------------------------------

-- The grab zone sits in front of the Ribcage at body height, so it catches an
-- enemy anywhere in reach - close in, out at the fingertips, or off to a side -
-- and the hand then pulls them in.
local function grabZone(act, hrp)
	local center = hrp.Position + flatLook(hrp) * act.grabDistance
	return Vector3.new(center.X, hrp.Position.Y, center.Z)
end

local function findGrabTarget(model, act, hrp, zone)
	local best, bestDist = nil, act.reach + BODY_RADIUS
	local now = os.clock()
	for _, victim in ipairs(ctx.getCombatants()) do
		if victim ~= model then
			local alive, _, victimHrp = ctx.getAlive(victim)
			local vd = data[victim]
			if alive
				and victim:GetAttribute("Downed") ~= true
				and victim:GetAttribute("KnockedDown") ~= true
				and victim:GetAttribute("RibcageGrabbed") ~= true
				and victim:GetAttribute("BeingGripped") ~= true
				and not (vd and now < vd.grabImmuneUntil)
				and inFront(hrp, victimHrp) then
				local dist = bodyDistance(zone, victimHrp)
				if dist <= bestDist then
					best, bestDist = victim, dist
				end
			end
		end
	end
	return best
end

local function attach(model, act, victim)
	local victimHrp = victim:FindFirstChild("HumanoidRootPart")
	local victimHumanoid = victim:FindFirstChildOfClass("Humanoid")
	if not victimHrp or not victimHumanoid then
		return false
	end
	act.caught = true
	act.victim = victim
	act.victimHrp = victimHrp
	act.pulsed = {}
	act.snapFrom = victimHrp.Position
	act.snapStart = os.clock()

	-- whatever the victim was doing stops: their own Ribcage move, their guard
	finishAction(victim, true)
	local vd = getData(victim)
	vd.grabbedBy = model
	local vState = ctx.getState(victim)
	if vState.blocking then
		ctx.setBlocking(victim, false)
	end
	ctx.setRibcageActive(victim, false)
	victim:SetAttribute("RibcageGrabbed", true)
	victimHumanoid.WalkSpeed = 0
	victimHumanoid.AutoRotate = false
	victimHrp.Anchored = true

	ctx.addCombatTag(model)
	ctx.addCombatTag(victim)
	return true
end

-- throw = the grab finished: hurl them forward instead of dropping them.
release = function(model, act, throw)
	local victim = act.victim
	act.victim = nil
	if not victim then
		return
	end
	local vd = getData(victim)
	if vd.grabbedBy == model then
		vd.grabbedBy = nil
	end
	vd.grabImmuneUntil = os.clock() + (Tuning[2].GrabImmunity or 1.5)
	if not victim.Parent then
		return
	end
	victim:SetAttribute("RibcageGrabbed", false)
	local victimHrp = victim:FindFirstChild("HumanoidRootPart")
	if victimHrp then
		victimHrp.Anchored = false
		local victimPlayer = Players:GetPlayerFromCharacter(victim)
		pcall(function()
			-- a player's client flies its own body; the server flies a thrown NPC
			-- (handed back to automatic ownership once it has landed)
			victimHrp:SetNetworkOwner(victimPlayer)
		end)
		if not victimPlayer then
			task.delay(2.5, function()
				if victimHrp.Parent and not victimHrp.Anchored then
					pcall(function()
						victimHrp:SetNetworkOwnershipAuto()
					end)
				end
			end)
		end
	end
	local vState = ctx.getState(victim)
	if not vState.knockedDown and not vState.downed and victim:GetAttribute("BeingGripped") ~= true then
		ctx.restoreMovement(victim, vState)
	end
	local attackerHrp = model.Parent and model:FindFirstChild("HumanoidRootPart")
	if throw and victimHrp and attackerHrp and ctx.getAlive(victim)
		and victim:GetAttribute("Downed") ~= true and not vState.downed then
		local st = stats(2)
		RibcageRemote:FireAllClients("Throw", victimHrp.Position, 2)
		local thrown = ctx.knockback(victim, model, {
			direction = flatLook(attackerHrp),
			speed = st.ThrowSpeed or 65,
			up = st.ThrowUp or 30,
			duration = st.ThrowKnockdown or 1.3,
			recovery = st.ThrowRecovery or 0.6,
			force = true,
		})
		if thrown then
			return
		end
	end
	-- not thrown: an NPC is simulated by the server, so drop it with a small shove
	if victimHrp and not Players:GetPlayerFromCharacter(victim) then
		local push = attackerHrp and flatLook(attackerHrp) or Vector3.new(0, 0, 0)
		victimHrp.AssemblyLinearVelocity = push * 10 + Vector3.new(0, 4, 0)
	end
end

local function holdVictim(act, hrp, palm)
	local victimHrp = act.victimHrp
	if not victimHrp or not victimHrp.Parent then
		return
	end
	local spot = palm - Vector3.new(0, 0.5, 0)
	-- ease the victim from where they were caught into the hand
	if act.snapFrom then
		local u = (os.clock() - act.snapStart) / SNAP_TIME
		if u < 1 then
			spot = act.snapFrom:Lerp(spot, u * u * (3 - 2 * u))
		else
			act.snapFrom = nil
		end
	end
	local face = Vector3.new(hrp.Position.X, spot.Y, hrp.Position.Z)
	if (face - spot).Magnitude < 0.1 then
		victimHrp.CFrame = CFrame.new(spot)
	else
		victimHrp.CFrame = CFrame.lookAt(spot, face)
	end
end

local function stepGrab(model, act, hrp, t)
	local g = act.def.grab
	if not act.caught then
		if t < g.catchAt then
			return
		end
		local zone = grabZone(act, hrp)
		if Tuning.DebugHitboxes then
			debugSphere(zone, act.reach, Color3.fromRGB(170, 90, 255))
		end
		local victim = findGrabTarget(model, act, hrp, zone)
		if not victim or not attach(model, act, victim) then
			-- missed: short recovery and a shorter cooldown
			local d = getData(model)
			local cooldown = Tuning[2].GrabWhiffCooldown or 3
			d.grabReadyAt = os.clock() + cooldown
			setAttr(model, "RibcageGrabReadyAt", serverNow() + cooldown)
			switchAction(model, act, "S2GrabMiss")
		end
		return
	end

	local victim = act.victim
	if not victim then
		return
	end
	if not ctx.getAlive(victim) or victim:GetAttribute("Downed") == true then
		release(model, act)
		return
	end

	local palm = worldPoint(act, hrp, t, g.point)
	holdVictim(act, hrp, palm)

	-- each squeeze lands on the frame the hand clenches
	for i, at in ipairs(g.pulses) do
		if not act.pulsed[i] and t >= at then
			act.pulsed[i] = true
			ctx.applyDamage(model, victim, act.squeezeDamage)
			RibcageRemote:FireAllClients("Squeeze", palm, 2)
			if not act.victim or victim:GetAttribute("Downed") == true or not ctx.getAlive(victim) then
				if act.victim then
					release(model, act)
				end
				return
			end
		end
	end

	-- held right up to the end of the heave, then thrown on the release frame
	if t >= g.releaseAt then
		release(model, act, g.throw == true)
	end
end

local function stepAction(model, act, now)
	local d = getData(model)
	local def = act.def
	local attacking = def.hit ~= nil or def.grab ~= nil
	local alive, _, hrp = ctx.getAlive(model)
	if not alive or d.mode ~= 2 or (attacking and interrupted(model)) then
		finishAction(model, true)
		return
	end
	local t = now - act.start
	if def.hit then
		local hit = def.hit
		if t >= hit.from and t <= hit.to + 0.05 then
			sweep(model, act, hrp, math.min(t, hit.to))
		end
		if def.slamAt and not act.slammed and t >= def.slamAt then
			-- the fist meets the floor: everyone sees the impact, hit or miss
			act.slammed = true
			local pose = Moves.sample(act.move, def.slamAt, act.pose)
			local p = Moves.point(act.skeleton, pose, hit.point)
			local ground = (hrp.CFrame * act.G) * Vector3.new(p.X, 0.1, p.Z)
			RibcageRemote:FireAllClients("Slam", ground, 2)
		end
	elseif def.grab then
		stepGrab(model, act, hrp, t)
		if running[model] ~= act then
			return -- became the miss recovery
		end
	end
	if t >= def.duration then
		finishAction(model, false)
	end
end

----------------------------------------------------------------------
-- stamina
----------------------------------------------------------------------

local function stepStamina(dt)
	for model, d in pairs(data) do
		if model.Parent then
			if d.mode == 2 then
				-- only Stage 2 costs stamina; Stage 1 never touches it
				d.stamina = math.max(0, d.stamina - dt * Tuning.StaminaDrain)
				if d.stamina <= 0 then
					RibcageServer.setMode(model, 1, "depleted")
				end
			elseif d.stamina < Tuning.StaminaMax then
				d.stamina = math.min(Tuning.StaminaMax, d.stamina + dt * Tuning.StaminaRegen)
			end
			publishStamina(model, d, false)
		end
	end
end

----------------------------------------------------------------------
-- public API
----------------------------------------------------------------------

function RibcageServer.getMode(model)
	local d = data[model]
	return d and d.mode or 0
end

function RibcageServer.setMode(model, mode, reason)
	local d = getData(model)
	mode = math.clamp(math.floor(tonumber(mode) or 0), 0, 2)
	local prev = d.mode
	if prev == mode then
		return
	end
	d.mode = mode
	if mode ~= 2 then
		finishAction(model, true)
	end
	d.comboStep = 0
	if model.Parent then
		model:SetAttribute("RibcageMode", mode)
		model:SetAttribute("RibcageComboStep", 0)
		if reason == "depleted" then
			model:SetAttribute("RibcageDepletedAt", serverNow())
		end
		publishStamina(model, d, true)
	end
	if ctx and ctx.onModeChanged then
		ctx.onModeChanged(model, mode, prev)
	end
end

-- E: Stage 1 -> Stage 2 -> off -> Stage 1 (the original order). Stage 1 is
-- free; Stage 2 needs stamina, and without it E skips straight to off.
function RibcageServer.cycle(model)
	local d = getData(model)
	local now = os.clock()
	if now - d.lastToggle < 0.25 then
		return
	end
	d.lastToggle = now
	if not ctx.getAlive(model) then
		return
	end
	if model:GetAttribute("Downed") == true or model:GetAttribute("RibcageGrabbed") == true then
		return
	end
	if d.mode == 0 then
		RibcageServer.setMode(model, 1)
	elseif d.mode == 1 then
		if d.stamina < Tuning.MinStaminaToActivate then
			model:SetAttribute("RibcageDenied", serverNow())
			RibcageServer.setMode(model, 0)
			return
		end
		RibcageServer.setMode(model, 2)
	else
		RibcageServer.setMode(model, 0)
	end
end

-- Stage 2 M1: hook, hook, hook, overhand smash. The server owns the combo
-- count and the cooldown, so clicking faster can never skip or reset them.
function RibcageServer.swing(model)
	local d = getData(model)
	local why, _, hrp = whyNot(model, d)
	if why then
		return false, why
	end
	local st = stats(2)
	local now = os.clock()
	if now < d.comboReadyAt then
		return false, "comboCooldown"
	end
	if now - d.lastSwing < st.SwingCooldown - 0.05 then -- a hair of slack for network jitter
		return false, "cooldown"
	end
	if now - d.lastSwing > (st.ComboResetTime or 1.4) then
		d.comboStep = 0
	end
	local step = d.comboStep % #Moves.Combo + 1
	local move = Moves.Combo[step]
	local def = Moves.Defs[move]
	d.lastSwing = now
	d.comboStep = step
	if def.finisher then
		-- the smash ends the combo: locked until it finishes plus a short breather
		local lock = def.duration + (st.ComboCooldown or 0.9)
		d.comboReadyAt = now + lock
		d.comboStep = 0
		setAttr(model, "RibcageComboReadyAt", serverNow() + lock)
	end
	setAttr(model, "RibcageComboStep", step)
	local act = newAction(model, d, move, hrp)
	if not act then
		return false, "noRig"
	end
	if def.finisher then
		act.damage = st.SmashDamage or st.SwingDamage
		act.radius = st.SmashRadius or st.HitRadius
		act.slam = st
	else
		act.damage = st.SwingDamage
		act.radius = st.HitRadius
	end
	return true
end

function RibcageServer.grab(model)
	local d = getData(model)
	if d.mode ~= 2 then
		return false, "stage"
	end
	local why, humanoid, hrp = whyNot(model, d)
	if why then
		return false, why
	end
	local now = os.clock()
	if now < d.grabReadyAt then
		return false, "cooldown"
	end
	local st = stats(2)
	d.grabReadyAt = now + st.GrabCooldown
	setAttr(model, "RibcageGrabReadyAt", serverNow() + st.GrabCooldown)
	local act = newAction(model, d, "S2Grab", hrp)
	if not act then
		return false, "noRig"
	end
	local scale = act.skeleton.scale or 1
	act.reach = (st.GrabReach or 3) * scale
	act.grabDistance = (st.GrabDistance or 4) * scale
	act.squeezeDamage = st.GrabSqueezeDamage
	-- plant the owner while the enemy is held up
	humanoid.WalkSpeed = 0
	act.rooted = true
	return true
end

-- Raise / drop the Ribcage guard on an NPC (players use the Block remote).
-- Stage 1 shows while guarding, Stage 2 guards with its arms.
function RibcageServer.setGuard(model, on)
	local d = getData(model)
	local state = ctx.getState(model)
	if on then
		if d.mode == 0 or running[model] or model:GetAttribute("RibcageGrabbed") == true then
			return false
		end
		if model:GetAttribute("Stunned") == true or model:GetAttribute("GuardBroken") == true then
			return false
		end
		if not state.blocking then
			ctx.setBlocking(model, true)
		end
		ctx.setRibcageActive(model, os.clock() >= (state.ribcageCooldownUntil or 0))
	else
		if state.blocking then
			ctx.setBlocking(model, false)
		end
		ctx.setRibcageActive(model, false)
	end
	return true
end

-- How many blocked hits the guard takes before it breaks. Stage 1 keeps the
-- original limit; only the Stage 2 guard is sturdier.
function RibcageServer.blockLimit(model, default)
	if model:GetAttribute("RibcageActive") == true then
		local d = data[model]
		if d and d.mode == 2 then
			return stats(2).BlockHits or default
		end
	end
	return default
end

-- The Stage 2 guard broke: the Ribcage reels back but stays out. (Stage 1
-- shatters on the clients exactly as it always did.)
function RibcageServer.onGuardBreak(model)
	local d = data[model]
	if not d or d.mode ~= 2 then
		return
	end
	finishAction(model, false)
	local alive, _, hrp = ctx.getAlive(model)
	if alive then
		newAction(model, d, "S2Stagger", hrp)
	end
end

-- Knocked out or died: Stage 2 collapses back to Stage 1 (Stage 1 stays
-- equipped, as it always did), and anyone it held is dropped.
function RibcageServer.onDowned(model)
	local d = data[model]
	if not d then
		return
	end
	local holder = d.grabbedBy
	if holder then
		local act = running[holder]
		if act and act.victim == model then
			release(holder, act)
		end
	end
	finishAction(model, true)
	if d.mode == 2 then
		RibcageServer.setMode(model, 1)
	end
end

-- Fresh character: full stamina. startMode is the stage it spawns with
-- (players keep Stage 1 equipped unless they turned it off; never Stage 2).
function RibcageServer.resetCharacter(model, startMode)
	local old = data[model]
	if old then
		RibcageServer.onDowned(model)
	end
	finishAction(model, true)
	data[model] = nil
	local d = getData(model)
	d.mode = (startMode == 1) and 1 or 0
	model:SetAttribute("RibcageMode", d.mode)
	model:SetAttribute("RibcageBusy", false)
	model:SetAttribute("RibcageGrabbed", false)
	model:SetAttribute("RibcageGrabReadyAt", 0)
	model:SetAttribute("RibcageComboStep", 0)
	model:SetAttribute("RibcageComboReadyAt", 0)
	model:SetAttribute("RibcageAction", "")
	publishStamina(model, d, true)
	if ctx and ctx.onModeChanged then
		ctx.onModeChanged(model, d.mode, 0)
	end
end

function RibcageServer.isGrabbed(model)
	return model:GetAttribute("RibcageGrabbed") == true
end

function RibcageServer.init(context)
	ctx = context
	if started then
		return
	end
	started = true

	RibcageRemote.OnServerEvent:Connect(function(player, action)
		local model = player.Character
		if not model then
			return
		end
		local d = getData(model)
		local now = os.clock()
		if now - d.lastRemote < 0.06 then
			return
		end
		d.lastRemote = now
		if action == "Swing" then
			RibcageServer.swing(model)
		elseif action == "Grab" then
			RibcageServer.grab(model)
		end
	end)

	local staminaClock = 0
	RunService.Heartbeat:Connect(function(dt)
		local now = os.clock()
		-- snapshot: a hit can start another move (a guard-break stagger) mid-loop
		local list = {}
		for model, act in pairs(running) do
			list[#list + 1] = { model, act }
		end
		for _, item in ipairs(list) do
			local model, act = item[1], item[2]
			if running[model] == act then
				local ok, err = pcall(stepAction, model, act, now)
				if not ok then
					warn("[RibcageServer] " .. tostring(err))
					running[model] = nil
					pcall(function()
						if act.victim then
							release(model, act)
						end
						setAttr(model, "RibcageBusy", false)
					end)
				end
			end
		end
		staminaClock = staminaClock + dt
		if staminaClock >= 0.1 then
			stepStamina(staminaClock)
			staminaClock = 0
		end
	end)
end

return RibcageServer
