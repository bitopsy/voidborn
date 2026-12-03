# Voidborn 0.31 Release Notes

**Release date:** 2026-12-03

**Version:** 0.31 (tagged)

## Summary

Voidborn 0.31 is a gameplay polishing and AI enhancement release that introduces improved burrow mechanics for T2 defences, expanded sensor systems, weapon balance adjustments, and AI gadget refinements. This release focuses on making existing features more robust and providing better gameplay feedback to players.

## Key Changes

### Burrow Mechanics Improvements

- **T2 defence burrow tuning**: Fine-tuned burrow trigger values per defence type for more consistent ambush behavior
- **Burrow rise conditions**: Improved conditions for T2 defences rising from underground when enemies approach or when hit
- **Sensor integration**: Enhanced coordination between burrow mechanics and sensor systems for better target detection

### Sensor System Expansions

- **New `vb_sensor_power.lua` gadget**: Added power monitoring and management for sensor systems
- **Enhanced `vb_sensor_zones.lua` widget**: Expanded radar/sonar zone visualization with better color coding and distance indicators
- **Sensor check refinements**: Improved `vb_sensor_check.lua` for more accurate LOS and radar detection reporting
- **Crater gadget**: New `vb_crater.lua` gadget for crater generation and management from explosions

### Weapon Balance Adjustments

- **Updated T2 defence weapons**: Rebalanced damage, range, and effects in `weapons/vb_weapons_020.lua` for all five faction defences
- **Point-defense improvements**: Enhanced tracking and engagement ranges for point-defense weapons
- **Burst fire patterns**: Adjusted burst rates and patterns for more predictable weapon behavior

### AI Gadget Refinements

- **AI sensor logic**: Improved AI unit sensor detection and targeting logic
- **AI burrow awareness**: AI now better recognizes and responds to burrowed defences
- **AI crater management**: Improved AI handling of explosion-generated craters

## Full Change Log

### Added

- `game/LuaRules/Gadgets/vb_sensor_power.lua` — New power monitoring gadget for sensor systems
- `game/LuaRules/Gadgets/vb_crater.lua` — Crater generation gadget from explosions
- `game/LuaUI/Widgets/vb_sensor_power.lua` — Widget for sensor power display (if UI integration exists)
- Exported sensor-related functions and metrics

### Changed

- `game/LuaRules/Gadgets/vb_burrow.lua` — Tuned burrow trigger values per defence type
- `game/LuaRules/Gadgets/vb_crater.lua` — New crater mechanics gadget
- `game/LuaRules/Gadgets/vb_sensor_check.lua` — Improved sensor detection logic
- `game/LuaUI/Widgets/vb_sensor_zones.lua` — Expanded radar/sonar zone visualization
- `game/LuaUI/Widgets/vb_sensor_power.lua` — New sensor power display widget
- `game/scripts/ha_vise.lua` — Vise defence AI and targeting refinements
- `game/weapons/vb_weapons_020.lua` — Rebalanced T2 defence weapons for all factions
- `game/vb_build.txt` — Build stamp updated
- `tools/test_factions.py` — Updated faction test coverage

### Deprecated/Removed

- `game/validais.lua.bak` — Removed backup file (replaced by new sensor system)

### Fixed

- Burrow trigger values properly configured per defence type
- Sensor detection accuracy for cloaked and buried units
- Weapon balance: range and damage values tuned for fair gameplay
- AI recognition of burrowed defences
- Crater generation and management

## Upgrading from 0.30

- Version string in `game/modinfo.lua` automatically becomes `0.31`
- All existing saves and game states are compatible
- Improved burrow mechanics and sensor systems are active from game start
- Weapon balance adjustments apply to newly built units
- The 0.30 T2 content remains available

## Contributing

- Source code on GitHub: <https://github.com/bitopsy/voidborn>
- Report issues and discuss: Discord <https://discord.com/channels/1481771055063502925>
- Contributions welcome: balance, units, widgets, AI, maps, documentation
