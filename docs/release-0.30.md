# Voidborn 0.30 Release Notes

**Release date:** 2026-12-03

**Version:** 0.30 (tagged)

## Summary

Voidborn 0.30 adds Tier 2 content for all five factions: T2 constructors, T2 defences, and T2 jammers. Each faction gains a new constructor unit that can build T2 structures, a suite of powerful T2 defence towers that can burrow underground, and a radar-jamming support unit. The release also introduces burrow mechanics, new weapon systems, and expands the game's strategic depth.

## Key Changes

### T2 Constructors

Each faction now has a T2 constructor unit that unlocks the T2 build tier:

| Unit | Faction | Role | Metal | HP | Description |
|---|---|---|---|---|---|
| **Lens** | Choir | T2 Constructor | 320 | 1500 | A haloed lens that focuses light into structures; the longest reach of any builder. Builds T2 defences and jammers |
| **Loom** | Maw | T2 Constructor | 310 | 1900 | A brood-weaver that spins structures from silk; tough and slowly regenerates. Builds T2 defences and jammers |
| **Conductor** | Tympan | T2 Constructor | 330 | 1450 | A baton-wielding orchestrator; it hears cloaked things nearby. Builds T2 defences and jammers |
| **Cultivar** | Miasma | T2 Constructor | 320 | 1600 | A grafting gardener that cross-breeds structures; slowly regenerates. Builds T2 defences and jammers |
| **Thumb** | Haptic | T2 Constructor | 320 | 1800 | The fastest builder of all, with the shortest reach. Builds T2 defences and jammers |

### T2 Defences (with Burrow)

Each faction has five T2 defence towers that can burrow underground and rise to ambush enemies:

| Unit | Faction | Type | Metal | HP | Key Feature |
|---|---|---|---|---|---|
| **Fovea** | Choir | Sniper Tower | 900 | 6500 | One colossal beam every 5.5 s, longest reach of any defence. Slow to turn on a swarm, deadly to heavies |
| **Gullet** | Maw | Maw Defence | 880 | 9500 | Eight homing spore barbs every 3.2 s. The answer to raiders, fliers and blobs |
| **Resonator** | Tympan | Ringing Tower | 900 | 8000 | Weak alone, but every other Tympan unit hitting the same target makes it louder (up to +48%). Hears cloaked things within 500 |
| **Pitcher** | Miasma | Poison Defence | 880 | 9500 | Lobbs four snaking poison pods per volley; stacking poison melts heavies and scents them through the fog |
| **Vise** | Haptic | Clamping Arc | 860 | 11500 | Short reach, but point-blank it hits +75% harder and its lightning branches to three more enemies |

### T2 Jammers (Radar Blinder)

Each faction has a T2 jammer that blinds enemy radar:

| Unit | Faction | Type | Metal | HP | Radius |
|---|---|---|---|---|---|
| **Cataract** | Choir | Jammer | 150 | 700 | 800 |
| **Mucosa** | Maw | Jammer | 130 | 1800 | 560 |
| **Earplug** | Tympan | Jammer | 140 | 1000 | 650 |
| **Anosmia** | Miasma | Jammer | 140 | 1100 | 680 |
| **Callus** | Haptic | Jammer | 120 | 2000 | 520 |

### Burrow Mechanics

T2 defences can hide underground (`vb_burrow = on` by default) and rise to ambush when:
- A worthwhile enemy comes within range
- The defence is hit by enemy fire
- A Tympan ear unit hears the approach

### New Weapons

New weapon definitions for T2 defences with faction-appropriate effects and sounds.

### Mod Options

- `vb_burrow`: Toggle burrow behavior for T2 defences (default: on)

### Version Bump

- `game/modinfo.lua`: version bumped from "0.29" to "0.30"
- `game/modoptions.lua`: added `vb_burrow` option
- `dist/voidborn.sdz`: rebuilt archive

## Full Change Log

### Added

- T2 constructors (con2) for all five factions: Lens, Loom, Conductor, Cultivar, Thumb
- T2 defences (def3) for all five factions: Fovea, Gullet, Resonator, Pitcher, Vise — all with burrow capability
- T2 jammers (jammer) for all five factions: Cataract, Mucosa, Earplug, Anosmia, Callus
- Burrow mechanics: T2 defences can hide underground and rise when enemies approach
- New weapon definitions for all T2 defences
- `vb_burrow` mod option to toggle burrow behavior
- Exported functions: `GG.VB_AssistMul(fac)`, `GG.VB_LabWorking(fac, frame)` (carried forward)
- `game/LuaUI/Widgets/vb_buildpanel.lua`: T2 categories (def3, jammer)
- `game/LuaRules/Gadgets/vb_stats.lua`: T2 kind recognition
- `game/LuaRules/Gadgets/vb_cloak.lua`: T2 constructor cloak cost
- `game/vb_build.txt`: build stamp updated

### Changed

- `game/modinfo.lua`: version "0.29" -> "0.30"
- `game/modoptions.lua`: added `vb_burrow` option
- `game/LuaRules/Gadgets/vb_cloak.lua`: updated cloak cost for T2 constructors
- `game/LuaUI/Widgets/vb_buildpanel.lua`: added def3, jammer, fac3 categories
- `game/LuaRules/Gadgets/vb_stats.lua`: T2 constructor/defence role recognition
- `game/units/*_womb2.lua`, `*_hive2.lua`, `*_echo2.lua`, `*_nostril2.lua`, `*_palm2.lua`: added T2 constructor to build options
- `game/units/*_fovea.lua`, `*_gullet.lua`, `*_resonator.lua`, `*_pitcher.lua`, `*_vise.lua`: new T2 defence units
- `game/units/*_cataract.lua`, `*_mucosa.lua`, `*_earplug.lua`, `*_anosmia.lua`, `*_callus.lua`: new T2 jammer units
- Weapons: `weapons/vb_weapons_020.lua` — T2 defence weapons
- `dist/voidborn.sdz`: rebuilt archive
- Build stamp: `03Dec-1814-4c002609`

### Deprecated/Removed

- None

### Fixed

- Burrow trigger values properly configured per defence
- Cloak cost scaling for T2 constructors
- Build panel categorization for T2 units

## Upgrading from 0.29

- Version string in `game/modinfo.lua` automatically becomes `0.30`
- All existing saves and game states are compatible
- T2 content is available immediately after upgrading
- Burrow behavior is on by default; can be toggled with `/vbsettings` or mod options
- The six new AI bots from 0.29 remain available

## Contributing

- Source code on GitHub: <https://github.com/bitopsy/voidborn>
- Report issues and discuss: Discord <https://discord.com/channels/1481771055063502925>
- Contributions welcome: balance, units, widgets, AI, maps, documentation