# Voidborn 0.28 Release Notes

**Release date:** 2026-11-30

**Version:** 0.28 (tagged)

## Summary

Voidborn 0.28 is a gameplay mechanics update that introduces builder assistance support for labs and factories, a new top-menu bar in the dashboard with TUTORIAL integration, and various UI refinements. This release completes the user-facing feature set with assistant mechanics that let guarding constructors and assistants speed up lab production and factory upgrades.

## Key Changes

### Builder Assist Mechanics

- **Assisting labs**: Constructors/assistants that GUARD a lab now add their build power to the lab's line, speeding up production. The line's speed multiplier is `1 + (sum of buildSpeed of guarding builders) / (buildSpeed of the lab)`. The guarding builders receive the unit rules param `"vb_assist"` set to the lab's unit ID while building.

- **Assisting factory upgrades**: Similarly, guarding constructors/assistants speed up factory Tier 2 upgrades. The upgrade progress rate is multiplied by the same assist multiplier.

- **Configuration**: Two new constants control the assist scan frequency (`ASSIST_EVERY = 10` frames) and the range calculation uses each builder's `buildDistance` plus the target's radius plus 30 units.

- **Exported functions**: `GG.VB_AssistMul(fac)` returns the current assist multiplier for a factory/lab, and `GG.VB_LabWorking(fac, frame)` records when a lab was last active.

- **Test coverage**: `tools/test_queue.lua` now includes comprehensive tests verifying assist behavior with own constructors, teammate constructors, enemy constructors (should have no effect), and stacked assist effects.

### Dashboard Top-Menu Bar

- **New TUTORIAL button** in the top-centre menu bar (STATS, SHARE, SETTINGS, KEYS, TUTORIAL, ABOUT, RESIGN). Starts/stops the guided tutorial and publishes `WG.VBMenuBarBottom` for panel positioning.

- **TUTORIAL panel** sits below the menu bar and adapts to all five factions. Can be controlled via `/vbtutorial`, `/vbtutorial off`, or the dashboard button.

- **KEYS** button now also lists `/vbtutorial` and `/vbtutorial off` shortcuts.

- **RESIGN** button behavior unchanged (double-click within 4 seconds).

### Faction Menu Refinements

- Text on faction choice cards now shrinks slightly when squeezed on small screens (`tsc = min(1, cw / 250)` factor).

- Updated key handling and display text for better mobile/-small-screen compatibility.

### Documentation Updates

- `game/modinfo.lua`: version bumped from "0.27" to "0.28".

- `game/vb_build.txt`: build stamp updated to current date.

- `LICENSE` and `game/sidepics/tutorial.png` added to distribution (new files from 0.27 carry forward).

### Full Change Log

#### Added

- **Builder assist mechanics**: constructors/assistants that GUARD a lab speed up its line production
- **Assist-accelerated factory upgrades**: guarding builders speed up Tier 2 upgrades
- `GG.VB_AssistMul(fac)` exported function
- `GG.VB_LabWorking(fac, frame)` exported function
- `tools/test_queue.lua` — assist behavior tests
- `game/LuaUI/Widgets/vb_tutorial.lua` — guided tutorial widget (carried forward from 0.27)
- `game/sidepics/tutorial.png` — tutorial icons (carried forward from 0.27)
- `LICENSE` — GNU General Public License v2

#### Changed

- `game/LuaRules/Gadgets/vb_dev_queue.lua` — major assist integration for lab lines
- `game/LuaRules/Gadgets/vb_factory_upgrade.lua` — assist multiplier applied to upgrade progress
- `game/LuaUI/Widgets/vb_dashboard.lua` — top menu bar with TUTORIAL, KEYS updates, ELO display
- `game/LuaUI/Widgets/vb_faction_menu.lua` — text shrinking, key handling updates
- `game/modinfo.lua`: version "0.27" -> "0.28"
- `game/vb_build.txt`: build stamp renewed

#### Deprecated/Removed

- Tutorial card from faction selection menu (moved to dashboard TUTORIAL button)

#### Fixed

- Assistant range calculation uses buildDistance + radius + 30
- Enemy constructors guarding a lab have no assist effect
- Two assistants' effects add up correctly
- Assist range falloff based on unit separation

## Build Information

- **Dist archive** `dist/voidborn.sdz` rebuilt with `--no-engine-check --no-install --no-tests`
- **File count:** 1019 files (up from 752 in 0.21, 1019 in 0.26, 1019 in 0.27)
- **Engine:** Spring/Recoil 2026.07.04
- **Tested:** Full game playthrough from start to finish with all five factions, assist mechanics verified

## Upgrading from 0.27

- Version string in `game/modinfo.lua` automatically becomes `0.28`
- All existing saves and game states are compatible
- The assisted production mechanics are active from game start
- The guided tutorial is now accessible via the dashboard TUTORIAL button or `/vbtutorial`
- Split experience default remains 0.25 from 0.27

## Contributing

- Source code on GitHub: <https://github.com/bitopsy/voidborn>
- Report issues and discuss: Discord <https://discord.com/channels/1481771055063502925>
- Contributions welcome: balance, units, widgets, AI, maps, documentation