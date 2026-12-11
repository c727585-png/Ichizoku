-- Rock Lee Style: tuning shared by the server and client.
-- Completely separate from CombatConfig / the normal combat system.
local Config = {}

Config.ComboResetTime = 1.3          -- idle this long and the combo starts over
Config.BlockedDamageMultiplier = 0.25 -- a guarded target only takes this much

-- 5-hit M1 combo: the same wide left-arm swing from the video every hit,
-- one swing about every 0.6s; the 5th hit knocks the target back.
-- windup = seconds until the hit lands, lock = time before the next input.
Config.Combo = {
	{ anim = "Swing", damage = 4, windup = 0.18, lock = 0.60, range = 5.5, halfWidth = 3.4, lunge = 8 },
	{ anim = "Swing", damage = 4, windup = 0.18, lock = 0.60, range = 5.5, halfWidth = 3.4, lunge = 8 },
	{ anim = "Swing", damage = 5, windup = 0.18, lock = 0.60, range = 5.5, halfWidth = 3.4, lunge = 8 },
	{ anim = "Swing", damage = 5, windup = 0.18, lock = 0.60, range = 5.5, halfWidth = 3.4, lunge = 8 },
	{ anim = "Swing", damage = 9, windup = 0.18, lock = 0.90, range = 6.0, halfWidth = 3.6, lunge = 10,
		knock = { speed = 30, up = 14, duration = 0.9, recovery = 0.45 } },
}

-- Z: Leaf Hurricane, a double spinning sweep that hits everyone around you.
Config.Leaf = {
	anim = "Leaf", damage = 10, windup = 0.34, lock = 0.85, cooldown = 6, radius = 8.5,
	knock = { speed = 34, up = 14, duration = 0.8, recovery = 0.45 },
}

-- X: Rising Kick, a backflip kick that launches whatever is in front of you.
Config.Rising = {
	anim = "Rising", damage = 9, windup = 0.18, lock = 0.60, cooldown = 5, range = 6.5, halfWidth = 3.6,
	knock = { speed = 6, up = 44, duration = 1.0, recovery = 0.5 },
}

-- Q: Dash, a quick burst of speed in the direction you're moving.
Config.Dash = { anim = "Dash", lock = 0.25, cooldown = 1.8, speed = 62, duration = 0.17 }

return Config
