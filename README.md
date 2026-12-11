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
- Parry, dash (Q) and feint (X).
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

### Rock Lee style
A separate combat style for players who are given it: a 5-hit M1 combo, Leaf Hurricane (Z), Rising Kick (X) and a dash (Q). It has its own remotes and cooldowns, and it doesn't change the normal combat system.

### Scroll menu
A summoning-scroll side menu that only one allowed player can open, with M.

## Layout

The files follow [Rojo](https://rojo.space)'s conventions, so they can be synced into Studio. `default.project.json` maps the folders to Roblox services.

| File | Goes to | Type |
|---|---|---|
| `src/shared/CombatConfig.luau` | ReplicatedStorage | ModuleScript: all combat and Ribcage tuning values |
| `src/shared/RibcageMoves.luau` | ReplicatedStorage | ModuleScript: Ribcage keyframed poses, shared by server and clients |
| `src/shared/RibcageBuilder.luau` | ReplicatedStorage | ModuleScript: builds and animates the worn Ribcage |
| `src/shared/LeeStyleConfig.luau` | ReplicatedStorage | ModuleScript: Rock Lee style tuning |
| `src/server/CombatServer.server.luau` | ServerScriptService | Script: server-side combat (damage, block, stun, knockback, NPCs) |
| `src/server/RibcageServer.luau` | ServerScriptService | ModuleScript: Ribcage stages, stamina, hitboxes, combo, grab and throw |
| `src/server/LeeStyleServer.server.luau` | ServerScriptService | Script: Rock Lee style hits, cooldowns and remotes |
| `src/client/CombatClient.client.luau` | StarterPlayerScripts | LocalScript: combat input, animations and effects |
| `src/client/HealthHUD.client.luau` | StarterPlayerScripts | LocalScript: health bar and ability status |
| `src/client/RibcageController.client.luau` | StarterPlayerScripts | LocalScript: draws everyone's Ribcage and sends Stage 2 input |
| `src/client/RibcageHUD.client.luau` | StarterPlayerScripts | LocalScript: Stage 2 stamina, grab and combo cooldowns |
| `src/client/RibcageBuilder.client.luau` | StarterPlayerScripts | LocalScript: builds the display cage on the mannequin |
| `src/client/LeeStyleClient.client.luau` | StarterPlayerScripts | LocalScript: Rock Lee style input, animations and movement |
| `src/client/ScrollMenu.client.luau` | StarterPlayerScripts | LocalScript: the scroll side menu (M) |

`CombatServer` requires `RibcageServer` and passes it the shared combat functions. `RibcageController` and `RibcageServer` both read the poses in `RibcageMoves`.

### Kept in the place file, not here
These scripts expect some instances that only exist in the Roblox place:

- `ReplicatedStorage.CombatRemotes`, the folder of RemoteEvents: Punch, Block, PunchFX, Damaged, Knockback, CombatTag, HitReact, BlockBreak and Ability. The scripts create the rest (Grip, Ribcage, Parry, Dash and so on) if they're missing.
- `ReplicatedStorage.SusanooRibcageModel` and `ReplicatedStorage.SusanooStage2Model`, the Ribcage models.
- `Workspace.VAIROTH_R6Base` (the mannequin) and `Workspace.CombatNPCs`.

- The backup copies of older scripts in `ServerStorage`.

The Rojo project only manages the scripts listed above. It leaves everything else in those services alone.

## Live sync on this PC
Double-click **Start Rojo.bat** and keep its window open. Then, in Studio, click **Connect** in the Rojo plugin. From then on, saving a file in `src` updates the matching script in Studio straight away. Edit these scripts in the files, not in Studio: Studio edits to them get overwritten. `tools/` holds Rojo itself and isn't part of the repository.
