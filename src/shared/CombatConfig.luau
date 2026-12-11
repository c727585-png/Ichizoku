--[[
	Shared combat tuning. The server is authoritative; clients use the same
	numbers for prediction and animation timing.
]]

local Config = {}

Config.MaxHealth = 100
Config.NormalWalkSpeed = 16

-- Punch (hitbox is a sphere around the striking fist). Every punch, including
-- the finisher, deals exactly 3 damage.
Config.PunchDamage = 3
Config.PunchFinisherDamage = 3
Config.PunchCooldown = 0.5
Config.PunchDuration = 0.5
Config.PunchWindup = 0.16
-- Per combo step: 1 straight, 2 straight (other side), 3 hook, 4 roundhouse kick. Windup = seconds until the hit
-- lands; Cooldown = seconds until the next combo step may start.
Config.PunchWindups = {0.32, 0.32, 0.32, 0.32}
Config.MaybePunchWindups = {0.2, 0.2, 0.2, 0.2}
Config.MaybePunchCooldowns = {0.55, 0.55, 0.55, 0.9}
Config.PunchCooldowns = {0.6, 0.6, 0.6, 0.9}
Config.PunchFistForward = 1.6
Config.PunchFistSide = 0.9
Config.PunchHitboxRadius = 2.4
Config.PunchVerticalTolerance = 2.6

-- Combo: right, left, right, left finisher
Config.ComboLength = 4
Config.ComboResetTime = 1.6
Config.ComboFinisherCooldown = 2.4
Config.KnockdownDuration = 1.15
Config.KnockdownRecovery = 0.6
Config.KnockdownCooldown = 4
Config.KnockbackSpeed = 24
Config.KnockbackUp = 9

-- Hit stun. A clean hit staggers the victim; consecutive combo hits keep the
-- stagger alive. The stagger survives the combo and expires shortly after the
-- attacker stops. MaxStunChain is a hard cap so stun can never lock forever.
Config.HitStunDuration = 0.5
Config.StunChainWindow = 0.62
Config.MaxStunChain = 2.3
Config.StunImmunity = 0.9
Config.HitRegisterCooldown = 0.1

-- Block: the Stage One Ribcage guards all 360 degrees and can absorb 4 hits.
Config.BlockWalkSpeed = 8
Config.BlockHitLimit = 4
Config.BlockBreakDuration = 0.9        -- normal (no ribcage) guard-break stun/recovery
Config.RibcageBreakLock = 1.0          -- brief lock after the ribcage shatters
Config.RibcageCooldown = 12            -- per-player cooldown after the ribcage breaks

-- Parry: raising the guard just before a hit lands negates it and throws the
-- attacker off balance.
Config.ParryWindow = 0.25            -- seconds after raising the guard that a hit counts as a parry
Config.ParryStun = 0.9               -- how long the parried attacker is staggered

-- Dash (Q) and feint (X).
Config.DashCooldown = 1.0
Config.DashSpeed = 62
Config.DashDuration = 0.2
Config.DashInvulnerability = 0.2

-- Regeneration / combat tag
Config.CombatTagDuration = 60
Config.RegenRate = 4

-- Training NPC
Config.NPCMaxHealth = 120
Config.NPCDamage = 3
Config.NPCFinisherDamage = 3
Config.NPCDetectionRange = 30
Config.NPCAttackRange = 4
Config.NPCAttackCooldown = 1.15
Config.NPCRespawnDelay = 4
Config.NPCChaseSpeed = 10

-- Knocked + grip: at 0 HP you get knocked instead of dying. Press G next to
-- a knocked enemy to grip (execute) them. Getting hit cancels the grip.
Config.DownedDuration = 20          -- seconds knocked before getting back up
Config.DownedRecoverHealth = 0.25   -- fraction of max HP you get back up with
Config.GripRange = 6                -- how close you must be to grip
Config.GripDuration = 2.5           -- how long a grip takes

-- Ribcage ability. E: Stage 1 -> Stage 2 -> off -> Stage 1.
--   Stage 1 is the original guard cage: it only appears while you block with
--   F, shatters when the guard breaks, never touches stamina, and your normal
--   M1 punches work as usual.
--   Stage 2 stays out and fights on its own: LMB is a 4-hit combo (three
--   hooks, then an overhand smash), F guards with it, R grabs, squeezes and
--   throws. Only Stage 2 uses stamina.
Config.Ribcage = {
	StaminaMax = 180,            -- seconds of Stage 2 time (3 minutes)
	StaminaDrain = 1,            -- per second while Stage 2 is out
	StaminaRegen = 0.5,          -- per second while Stage 2 is not out
	MinStaminaToActivate = 10,   -- seconds needed to bring Stage 2 out
	GrabKey = "R",
	FrontDot = 0.05,             -- hits only land in front of the Ribcage
	DebugHitboxes = false,       -- true: show the server's hitboxes

	[1] = {},                    -- Stage 1 uses the normal block rules above

	[2] = {
		SwingDamage = 7,          -- hits 1-3 of the combo
		SwingCooldown = 0.85,
		HitRadius = 2.5,
		BlockHits = 7,            -- harder to break than Stage 1

		ComboResetTime = 1.4,     -- the combo starts over after this long without a swing
		ComboCooldown = 0.9,      -- after the smash finishes, before a new combo can start
		SmashDamage = 10,         -- hit 4: the overhand smash
		SmashRadius = 2.6,
		SlamSpeed = 8,            -- the smashed enemy is driven down and slightly away
		SlamDown = 55,
		SlamKnockdown = 0.95,
		SlamRecovery = 0.55,

		GrabDistance = 4,         -- the grab zone sits this far in front of the Ribcage
		GrabReach = 3,            -- radius of the grab zone
		GrabSqueezeDamage = 3.5,  -- dealt on each of the four squeezes
		GrabCooldown = 10,
		GrabWhiffCooldown = 3,    -- cooldown when the grab catches nobody
		GrabImmunity = 1.5,       -- a released enemy can't be grabbed again at once
		ThrowSpeed = 65,          -- the throw at the end of the grab
		ThrowUp = 30,
		ThrowKnockdown = 1.3,
		ThrowRecovery = 0.6,
	},
}

return Config
