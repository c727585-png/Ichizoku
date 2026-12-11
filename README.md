# Ichizoku

Roblox game development project.

## Description
This repository contains the scripts and systems for my Roblox game.

## Systems

### Combat
- An M1 punch combo with a knockdown finisher.
- Blocking that breaks after enough hits.
- Hit reactions, stun and knockback, and combat tagging.
- Downed players can be gripped (executed).
- Training NPCs.

### Ribcage ability
Press **E** to cycle: Stage 1 → Stage 2 → off → Stage 1.

**Stage 1** is a skeletal guard cage that forms around you while you block with **F**. It shatters when the guard breaks, never uses stamina, and your normal punches work as usual.

**Stage 2** is the same cage plus two large skeletal arms, and it stays out. Its moves:
- **LMB:** a 4-hit combo. Three hooks, then an overhand smash that slams the enemy into the ground, followed by a short combo cooldown.
- **F:** guards with the arms.
- **R:** grabs, squeezes and throws.

Stage 2 runs on a 3-minute stamina bar. When the bar runs out, the Ribcage drops back to Stage 1.

All hitboxes run on the server and follow the same keyframed poses the clients draw. Players and NPCs can both use the Ribcage.

## Layout

The files follow [Rojo](https://rojo.space)'s conventions, so they can be synced into Studio. `default.project.json` maps the folders to Roblox services.

| File | Goes to | Type |
|---|---|---|
| `src/shared/CombatConfig.luau` | ReplicatedStorage | ModuleScript: all combat and Ribcage tuning values |
| `src/shared/RibcageMoves.luau` | ReplicatedStorage | ModuleScript: Ribcage keyframed poses, shared by server and clients |
| `src/shared/RibcageBuilder.luau` | ReplicatedStorage | ModuleScript: builds and animates the worn Ribcage |
| `src/server/CombatServer.server.luau` | ServerScriptService | Script: server-side combat (damage, block, stun, knockback, NPCs) |
| `src/server/RibcageServer.luau` | ServerScriptService | ModuleScript: Ribcage stages, stamina, hitboxes, combo, grab and throw |
| `src/client/CombatClient.client.luau` | StarterPlayerScripts | LocalScript: combat input, animations and effects |
| `src/client/HealthHUD.client.luau` | StarterPlayerScripts | LocalScript: health bar and ability status |
| `src/client/RibcageController.client.luau` | StarterPlayerScripts | LocalScript: draws everyone's Ribcage and sends Stage 2 input |
| `src/client/RibcageHUD.client.luau` | StarterPlayerScripts | LocalScript: Stage 2 stamina, grab and combo cooldowns |
| `src/client/RibcageBuilder.client.luau` | StarterPlayerScripts | LocalScript: builds the display cage on the mannequin |

`CombatServer` requires `RibcageServer` and passes it the shared combat functions. `RibcageController` and `RibcageServer` both read the poses in `RibcageMoves`.

### Kept in the place file, not here
These scripts expect some instances that only exist in the Roblox place:

- `ReplicatedStorage.CombatRemotes`, the folder of RemoteEvents: Punch, Block, PunchFX, Damaged, Knockback, CombatTag, HitReact, BlockBreak and Ability. Grip and Ribcage are created by the scripts if missing.
- `ReplicatedStorage.SusanooRibcageModel` and `ReplicatedStorage.SusanooStage2Model`, the Ribcage models.
- `Workspace.VAIROTH_R6Base` (the mannequin) and `Workspace.CombatNPCs`.

The Rojo project only manages the scripts listed above. It leaves everything else in those services alone.
