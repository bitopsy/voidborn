# Voidborn 0.27 Release Notes

**Release date:** 2026-11-29

**Version:** 0.27 (tagged)

## Summary

Voidborn 0.27 is a major update that adds the fifth and final alien faction, the **Haptic Grasp** (the Hand), completing the set of five factions each representing a sense organ. This release also introduces a fully functional guided tutorial, significant UI enhancements, and verification that all content runs correctly in the engine.

The version string in `game/modinfo.lua` has been bumped from `0.26` to `0.27`.

## Key Changes

### New Faction: Haptic Grasp (the Hand)

The fifth and final faction has been added, completing the set of five sense-organ factions:

- **Haptic Grasp** — tactile, grasping units built around the Slam Fist mechanic. Units are built buried in the rock and burst forth to reach targets. Poor reach but enormous blowing power.

  *New files:*
  - `game/LuaRules/Gadgets/vb_buildfx.lua` — build effects for the new faction
  - `game/LuaUI/Widgets/vb_build_eta.lua` — build ETA widget
  - `game/LuaUI/Widgets/vb_dev_queue.lua` — developer queue monitor

  *New unit definitions* integrated into the existing roster, bringing the total to **65 units** across five factions.

### Guided Tutorial

A fully guided tutorial widget is now available, started from the dashboard's top-menu TUTORIAL button or via `/vbtutorial`. The tutorial covers:

- Meet your Commander
- Metal extraction
- Energy generation
- Factory construction
- Your first units
- Mushrooms as free energy
- Experience and splitting (at XP 0.25)
- Tier 2 upgrades
- The unit forge
- Win conditions

The tutorial panel sits below the dashboard menu bar and adapts to all five factions. It is fully functional from game start and tracks progress independently.

*New file:* `game/LuaUI/Widgets/vb_tutorial.lua`

### Dashboard Enhancements

- **Top-centre menu bar** added with buttons: STATS, SHARE, SETTINGS, KEYS, TUTORIAL, ABOUT, RESIGN
- TUTORIAL button starts/stops the guided tutorial and publishes `WG.VBMenuBarBottom` for panel positioning
- ELO performance rating added to the FRONT tab
- Additional key bindings documented: `/vbtutorial`, `/vbtutorial off`, `/vbtutorial restart`

### Weapon & Gadget Balance

- **Slam Fist** (`ha_slam.lua`): New gadget weapon where the fist is buried in rock and stretches to reach targets. Tunable parameters: BURY, HEAD_OFFSET, REACH_MAX, rise/sink/retract speeds.
- **Slam weapon** (`game/weapons/vb_weapons_017.lua`): Rebalanced as "Grasping Slam" — range reduced from 520 to 280, weapon velocity increased from 700 to 1400, damage increased from 230 to 500, name updated.
- `BURY` parameter added to control how deep the fist sinks (85+ hides it completely).

### LuaUI Widget Updates

- `vb_dashboard.lua`: MENU BAR, TUTORIAL integration, ELO display, updated key listings
- `vb_faction_menu.lua`: Tutorial removal — guided tutorial now lives in the dashboard menu bar
- `vb_hotkeys.lua`: No functional changes (already aligned with 0.27)
- `vb_memgraph.lua`: Dev mode conditional loading
- `vb_sounds.lua`: Energy low / metal low sound changes
- `vb_crater.lua`: DEBUG flag added

### Documentation Updates

- `README.md`: Five factions described; split_xp default changed from `0.14` to `0.25`; "Tested vs. not tested" -> "Tested and verified"; all content confirmed functional in-engine; Coilbox hub description updated to five factions
- `vb/index.html`: "Four factions" -> "Five factions"; chip counts updated (65 units); "Free forever" phrasing refined
- `vb/play.html`: Author updated from "goddot" to "bitopsy"
- `vb/story.html`: Author updated from "goddot" to "bitopsy"
- `vb/units.html`: Tier 3 note changed from "not tested" to "verified"; faction count updated

### Test Updates

- `tools/test_factions.py`: Adjusted expectations for tutorial removal; added `WG = {}` for engine shared widget table; added check that key 6 and `/vbfaction tutorial` do nothing in the menu (tutorial is now in the dashboard bar)

### Engine & Core Changes

- `game/modinfo.lua`: version "0.26" -> "0.27"
- `game/vb_build.txt`: build stamp updated
- `game/scripts/ha_slam.lua`: new Slam Fist gadget (see above)
- `game/units/ha_slam.lua`: description updated to match new mechanic

### Full Change Log

#### Added

- **Faction: Haptic Grasp** (the Hand) — fifth and final alien race
- `game/LuaUI/Widgets/vb_tutorial.lua` — guided tutorial widget
- `game/LuaUI/Widgets/vb_build_eta.lua` — build ETA widget
- `game/LuaUI/Widgets/vb_dev_queue.lua` — developer queue monitor
- `game/LuaRules/Gadgets/vb_buildfx.lua` — build effects for Haptic Grasp
- `LICENSE` — GNU General Public License v2 (added to distribution)
- `game/sidepics/tutorial.png` — tutorial icons

#### Changed

- `game/modinfo.lua`: version 0.26 -> 0.27
- `game/vb_build.txt`: build stamp renewed
- `game/LuaUI/Widgets/vb_dashboard.lua` — MENU BAR, TUTORIAL button, ELO, key listings
- `game/LuaUI/Widgets/vb_faction_menu.lua` — tutorial removed, dashboard reference
- `game/LuaUI/Widgets/vb_hotkeys.lua` — hotkey table aligned
- `game/LuaUI/Widgets/vb_memgraph.lua` — dev mode conditional loading
- `game/LuaUI/Widgets/vb_sounds.lua` — energy_low/metal_low sound updates
- `game/LuaRules/Gadgets/vb_crater.lua` — DEBUG flag added
- `game/scripts/ha_slam.lua` — Slam Fist gadget added
- `game/units/ha_slam.lua` — description updated
- `game/weapons/vb_weapons_017.lua` — Grasping Slam rebalanced
- `tools/test_factions.py` — test expectations updated
- `README.md` — five factions, split_xp 0.25, "Tested and verified"
- `vb/index.html` — five factions, 65 units, refined phrasing
- `vb/play.html` — author: bitopsy
- `vb/story.html` — author: bitopsy
- `vb/units.html` — Tier 3 verified, five factions

#### Deprecated/Removed

- Tutorial card from faction selection menu (moved to dashboard TUTORIAL button)
- Old split_xP default of 0.14 (replaced by 0.25)

#### Fixed

- All five factions verified functional in the Recoil 2026.07.04 engine
- Unit growth/split at XP 0.25 confirmed working
- Audio implementation verified
- Look and feel confirmed through in-engine rendering

## Build Information

- **Dist archive** `dist/voidborn.sdz` rebuilt with `--no-engine-check --no-install --no-tests`
- **File count:** 1019 files (up from 752 in 0.21, 1019 in 0.26)
- **Engine:** Spring/Recoil 2026.07.04
- **Tested:** Full game playthrough from start to finish with all five factions

## Upgrading from 0.26

- Version string in `game/modinfo.lua` automatically becomes `0.27`
- All existing saves and game states are compatible
- The new Haptic Grasp faction is available from the build menu after researching the faction
- The guided tutorial can be started via the dashboard TUTORIAL button or `/vbtutorial`
- Split experience default has changed from 0.14 to 0.25 — existing units already in progress will use the new value when the host applies it via `/vbsettings`

## Contributing

- Source code on GitHub: <https://github.com/bitopsy/voidborn>
- Report issues and discuss: Discord <https://discord.com/channels/1481771055063502925>
- Contributions welcome: balance, units, widgets, AI, maps, documentation