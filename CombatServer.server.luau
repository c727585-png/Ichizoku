--[[
	RibcageMoves  (ModuleScript, ReplicatedStorage - shared by server and clients)

	Every Ribcage animation is a keyframed pose of the Ribcage's own bones: the
	cage itself and, in Stage Two, each arm. Clients draw the parts from these
	poses; the server samples the very same poses to place the hitbox and to
	hold a grabbed enemy, so the hitbox follows exactly what everyone sees. The
	player's own character is never animated by any of this.

	Pose fields (all default to 0):
	  cTw  cage twist, degrees (+ turns toward the player's left)
	  cLn  cage lean, degrees (+ forward)
	  cFw  cage lunge, studs (+ forward)
	  cUp  cage lift, studs
	  cFl  cage flare (+0.1 pushes the ribs 10% outward)
	  rP / lP  shoulder pitch (+ swings the arm forward and up)
	  rY / lY  shoulder yaw   (+ swings the arm forward across the body)
	  rR / lR  shoulder raise (+ lifts the arm out to the side)
	  rE / lE  elbow bend     (+ bends more)
	  rW / lW  wrist          (+ bends the hand up)
	  rC / lC  finger curl    (0 open hand, 1 fist)

	Stage One is the original guard cage: it has no moves and no idle motion
	here - it only appears while guarding. Everything below animates Stage Two.

	Balancing numbers live in CombatConfig.Ribcage.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage:WaitForChild("CombatConfig"))

local Moves = {}

Moves.Tuning = Config.Ribcage
Moves.TEMPLATE = "SusanooStage2Model"

local FIELDS = { "cTw", "cLn", "cFw", "cUp", "cFl", "rP", "rY", "rR", "rE", "rW", "rC", "lP", "lY", "lR", "lE", "lW", "lC" }
Moves.FIELDS = FIELDS

local SIDE_FIELDS = {
	R = { P = "rP", Y = "rY", R = "rR", E = "rE", W = "rW", C = "rC", sign = 1 },
	L = { P = "lP", Y = "lY", R = "lR", E = "lE", W = "lW", C = "lC", sign = -1 },
}

local REF_HEIGHT = 5.0
local rad = math.rad

----------------------------------------------------------------------
-- key helpers
----------------------------------------------------------------------

-- Left-hand / opposite-direction version of a set of keys.
local function mirror(keys)
	local out = {}
	for i, key in ipairs(keys) do
		local m = { t = key.t }
		for name, value in pairs(key) do
			if name ~= "t" then
				local first = string.sub(name, 1, 1)
				if first == "r" then
					m["l" .. string.sub(name, 2)] = value
				elseif first == "l" then
					m["r" .. string.sub(name, 2)] = value
				elseif name == "cTw" then
					m.cTw = -value
				else
					m[name] = value
				end
			end
		end
		out[i] = m
	end
	return out
end

local function with(base, t, extra)
	local key = { t = t }
	for name, value in pairs(base) do
		key[name] = value
	end
	for name, value in pairs(extra or {}) do
		key[name] = value
	end
	return key
end

----------------------------------------------------------------------
-- moves
----------------------------------------------------------------------

-- Stage Two: a heavy hook with one skeletal arm, the cage turning into it.
local S2_HOOK_R = {
	{ t = 0 },
	{ t = 0.18, rP = -12, rY = -38, rR = 22, rE = 40, rC = 0.6, cTw = -14 },
	{ t = 0.30, rP = 12, rY = 58, rR = 4, rE = -4, rC = 1, cTw = 16, cFw = 0.6 },
	{ t = 0.40, rP = 14, rY = 84, rR = 0, rE = 16, rC = 1, cTw = 22, cFw = 0.5 },
	{ t = 0.70 },
}

-- Stage Two combo finisher: the arm rises overhead, hangs for a beat, then
-- drives straight down in front - the hit lands on the frames it arrives.
local S2_SMASH = {
	{ t = 0 },
	{ t = 0.28, rP = 80, rY = 50, rR = -10, rE = 20, rW = 20, rC = 1, cTw = -12, cLn = -14, cUp = 0.3 },
	{ t = 0.36, rP = 86, rY = 50, rR = -10, rE = 28, rW = 20, rC = 1, cTw = -14, cLn = -16, cUp = 0.35 },
	{ t = 0.46, rP = 0, rY = 20, rR = -10, rE = 30, rW = -10, rC = 1, cTw = 10, cLn = 20, cFw = 0.6, cUp = -0.5 },
	{ t = 0.58, rP = -4, rY = 18, rR = -10, rE = 34, rW = -14, rC = 1, cTw = 10, cLn = 22, cFw = 0.65, cUp = -0.6 },
	{ t = 1.00 },
}

-- Stage Two grab: reach, close the hand, lift, four squeezes, then heave the
-- enemy overhead and hurl them forward - they leave the hand at THROW_AT.
local GRAB_LIFT = { rP = 32, rY = 40, rE = 20, rW = -10, rC = 0.9, cLn = -6, cFw = 0.3 }
local GRAB_PULSES = { 0.95, 1.25, 1.55, 1.85 }
local S2_GRAB = {
	{ t = 0 },
	{ t = 0.22, rP = 26, rY = 44, rE = -16, rW = 8, rC = 0, cFw = 0.6, cLn = 8 },
	{ t = 0.30, rP = 26, rY = 44, rE = -12, rW = 8, rC = 0.9, cFw = 0.6, cLn = 8 },
	with(GRAB_LIFT, 0.70),
}
for _, at in ipairs(GRAB_PULSES) do
	S2_GRAB[#S2_GRAB + 1] = with(GRAB_LIFT, at, { rC = 1, rE = 26, cFl = -0.05, cLn = -8 })
	S2_GRAB[#S2_GRAB + 1] = with(GRAB_LIFT, at + 0.15)
end
S2_GRAB[#S2_GRAB + 1] = { t = 2.30, rP = 82, rY = 48, rR = -10, rE = 24, rW = 15, rC = 0.95, cTw = -12, cLn = -15, cUp = 0.3 }
S2_GRAB[#S2_GRAB + 1] = { t = 2.36, rP = 86, rY = 48, rR = -10, rE = 28, rW = 15, rC = 0.95, cTw = -14, cLn = -16, cUp = 0.35 }
S2_GRAB[#S2_GRAB + 1] = { t = 2.48, rP = 30, rY = 30, rR = -10, rE = 8, rW = -5, rC = 0.15, cTw = 10, cLn = 18, cFw = 0.9, cUp = -0.2 }
S2_GRAB[#S2_GRAB + 1] = { t = 2.64, rP = 18, rY = 26, rR = -10, rE = 14, rW = -10, rC = 0, cTw = 12, cLn = 20, cFw = 0.9, cUp = -0.3 }
S2_GRAB[#S2_GRAB + 1] = { t = 3.15 }
local THROW_AT = 2.40 -- overhead, the hand snapping forward

-- Stage Two guard broken: the Ribcage is knocked back, then settles.
local S2_STAGGER = {
	{ t = 0 },
	{ t = 0.12, cTw = 8, cLn = -18, cFw = -0.8, cFl = 0.12, rP = -10, rR = 38, rE = -14, rC = 0, lP = -10, lR = 38, lE = -14, lC = 0 },
	{ t = 0.45, cTw = 4, cLn = -8, cFw = -0.4, cFl = 0.05, rP = -4, rR = 16, rE = -6, lP = -4, lR = 16, lE = -6 },
	{ t = 0.90 },
}

Moves.Defs = {
	S2SwingR = { stage = 2, duration = 0.70, keys = S2_HOOK_R, hit = { from = 0.20, to = 0.40, point = "palmR" } },
	S2SwingL = { stage = 2, duration = 0.70, keys = mirror(S2_HOOK_R), hit = { from = 0.20, to = 0.40, point = "palmL" } },
	S2Smash = { stage = 2, duration = 1.00, keys = S2_SMASH, finisher = true, slamAt = 0.45, hit = { from = 0.415, to = 0.50, point = "palmR" } },
	S2Grab = {
		stage = 2,
		duration = 3.15,
		keys = S2_GRAB,
		grab = { catchAt = 0.27, releaseAt = THROW_AT, throw = true, pulses = GRAB_PULSES, point = "palmR" },
	},
	S2Stagger = { stage = 2, duration = 0.90, keys = S2_STAGGER },
}

-- Stage Two M1 combo: three hooks, then the overhand smash.
Moves.Combo = { "S2SwingR", "S2SwingL", "S2SwingR", "S2Smash" }

-- Held guard poses (blended in while the Ribcage blocks). Stage One keeps its
-- original static cage, so it has no guard pose.
Moves.Guard = {
	[1] = {},
	[2] = { cLn = 6, cFl = -0.04, rP = 2, rY = 52, rR = 6, rE = 44, rW = 10, rC = 0.6, lP = 2, lY = 52, lR = 6, lE = 44, lW = 10, lC = 0.6 },
}

----------------------------------------------------------------------
-- sampling
----------------------------------------------------------------------

local function clearPose(out)
	for _, f in ipairs(FIELDS) do
		out[f] = 0
	end
	return out
end
Moves.clearPose = clearPose

local function smooth(u)
	return u * u * (3 - 2 * u)
end
Moves.smooth = smooth

function Moves.sample(name, t, out)
	out = clearPose(out or {})
	local def = Moves.Defs[name]
	if not def then
		return out
	end
	local keys = def.keys
	local n = #keys
	local a, b, u = keys[n], keys[n], 0
	if t <= keys[1].t then
		a, b = keys[1], keys[1]
	elseif t < keys[n].t then
		for i = 1, n - 1 do
			if t <= keys[i + 1].t then
				a, b = keys[i], keys[i + 1]
				u = smooth((t - a.t) / (b.t - a.t))
				break
			end
		end
	end
	for _, f in ipairs(FIELDS) do
		local va, vb = a[f] or 0, b[f] or 0
		out[f] = va + (vb - va) * u
	end
	return out
end

function Moves.addPose(into, from, weight)
	for _, f in ipairs(FIELDS) do
		local v = from[f]
		if v then
			into[f] = (into[f] or 0) + v * weight
		end
	end
	return into
end

-- Stage Two idle: heavy, hunched, looming breathing. stage2 (0..1) fades it in
-- and out; Stage One stays perfectly still, as it originally did.
function Moves.idle(stage2, clock, out)
	local breath2 = math.sin(clock * 1.15)
	out.cUp = out.cUp + 0.09 * breath2 * stage2
	out.cFl = out.cFl + 0.035 * breath2 * stage2
	out.cTw = out.cTw + 2.5 * math.sin(clock * 0.5) * stage2
	out.cLn = out.cLn + (5 + 2 * math.sin(clock * 0.6)) * stage2
	if stage2 > 0.001 then
		local swayR = math.sin(clock * 1.15 + 0.6)
		local swayL = math.sin(clock * 1.15 + 2.2)
		out.rP = out.rP + 5 * swayR * stage2
		out.lP = out.lP + 5 * swayL * stage2
		out.rE = out.rE + (6 + 5 * swayR) * stage2
		out.lE = out.lE + (6 + 5 * swayL) * stage2
		out.rC = out.rC + (0.3 + 0.15 * math.sin(clock * 2.1)) * stage2
		out.lC = out.lC + (0.3 + 0.15 * math.sin(clock * 2.1 + 1.3)) * stage2
	end
	return out
end

-- The second move of a grab that missed: settles back from the reach pose.
do
	local reach = Moves.sample("S2Grab", 0.30)
	reach.t = 0
	Moves.Defs.S2GrabMiss = { stage = 2, duration = 0.45, keys = { reach, { t = 0.45 } } }
end

----------------------------------------------------------------------
-- rig maths (template space: feet at y = 0, facing -Z)
----------------------------------------------------------------------

-- Ground-level frame under a rig, facing where it faces, plus a size scale.
function Moves.groundFrame(character)
	local hrp = character:FindFirstChild("HumanoidRootPart")
	if not hrp then
		return nil
	end
	local minY, maxY = math.huge, -math.huge
	for _, p in ipairs(character:GetChildren()) do
		if p:IsA("BasePart") and p.Name ~= "HumanoidRootPart" then
			minY = math.min(minY, p.Position.Y - p.Size.Y * 0.5)
			maxY = math.max(maxY, p.Position.Y + p.Size.Y * 0.5)
		end
	end
	if minY == math.huge then
		return nil
	end
	local look = hrp.CFrame.LookVector
	local flat = Vector3.new(look.X, 0, look.Z)
	if flat.Magnitude < 0.001 then
		flat = Vector3.new(0, 0, -1)
	end
	flat = flat.Unit
	local origin = Vector3.new(hrp.Position.X, minY, hrp.Position.Z)
	return CFrame.lookAt(origin, origin + flat), math.clamp((maxY - minY) / REF_HEIGHT, 0.5, 2.5)
end

-- Joint positions of the Stage Two template, scaled to a character.
function Moves.rig(template, scale)
	scale = scale or 1
	local function vec(name, default)
		local v = template and template:GetAttribute(name)
		if typeof(v) ~= "Vector3" then
			return default
		end
		return v
	end
	local rig = {
		scale = scale,
		center = vec("S2CoreCenter", Vector3.new(0, 2.8, 0)) * scale,
		front = vec("S2CoreFront", Vector3.new(0, 3.2, -1.6)) * scale,
	}
	local sides = {}
	for side in pairs(SIDE_FIELDS) do
		local sh = vec("S2Shoulder" .. side)
		local el = vec("S2Elbow" .. side)
		local wr = vec("S2Wrist" .. side)
		local palm = vec("S2Palm" .. side)
		local elAxis = vec("S2ElbowAxis" .. side)
		local wrAxis = vec("S2WristAxis" .. side)
		if sh and el and wr and palm and elAxis and wrAxis then
			sides[side] = {
				sh = sh * scale,
				el = el * scale,
				wr = wr * scale,
				palm = palm * scale,
				elAxis = elAxis.Unit,
				wrAxis = wrAxis.Unit,
			}
		end
	end
	if next(sides) then
		rig.sides = sides
	end
	return rig
end

-- Bone transforms for a pose. Every arm transform already includes the cage's.
function Moves.solve(rig, pose, out)
	out = out or {}
	local s = rig.scale
	local c = rig.center
	local core = CFrame.new(c + Vector3.new(0, pose.cUp * s, -pose.cFw * s))
		* CFrame.Angles(0, rad(pose.cTw), 0)
		* CFrame.Angles(rad(-pose.cLn), 0, 0)
		* CFrame.new(-c)
	out.core = core
	out.flare = pose.cFl
	if rig.sides then
		for side, j in pairs(rig.sides) do
			local f = SIDE_FIELDS[side]
			local sg = f.sign
			local shoulder = CFrame.new(j.sh)
				* CFrame.fromEulerAnglesYXZ(rad(pose[f.P]), rad(pose[f.Y] * sg), rad(pose[f.R] * sg))
				* CFrame.new(-j.sh)
			local elbow = CFrame.new(j.el) * CFrame.fromAxisAngle(j.elAxis, rad(pose[f.E])) * CFrame.new(-j.el)
			local wrist = CFrame.new(j.wr) * CFrame.fromAxisAngle(j.wrAxis, rad(pose[f.W])) * CFrame.new(-j.wr)
			local arm = out[side] or {}
			arm.upper = core * shoulder
			arm.fore = arm.upper * elbow
			arm.hand = arm.fore * wrist
			arm.curl = pose[f.C]
			out[side] = arm
		end
	end
	return out
end

-- A named point of the posed Ribcage in template space: "core" (front of the
-- cage), "palmR" or "palmL" (centre of a hand).
function Moves.point(rig, pose, which)
	local solved = Moves.solve(rig, pose)
	if which == "palmR" or which == "palmL" then
		local side = string.sub(which, 5)
		local arm = solved[side]
		if arm and rig.sides and rig.sides[side] then
			return arm.hand * rig.sides[side].palm
		end
	end
	return solved.core * rig.front
end

return Moves
