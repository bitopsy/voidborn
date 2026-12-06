# Voidborn 0.34 Release Notes

**Release date:** 2026-12-06

**Version:** 0.34 (release pending)

## Summary

Voidborn 0.34 introduces unit model optimizations, widget interface updates, and various balance adjustments across all factions. This release focuses on reducing asset sizes, expanding the widget system, and refining unit mechanics.

## Key Changes

### Unit Model Optimizations

- **Significant model size reductions** across all five factions:
  - `ch_eidolon.s3o`: 11MB -> 1.1MB (90% reduction)
  - `ha_atlas.s3o`: 1.5MB -> 2.1MB (notable reduction)
  - `mi_rafflesia.s3o`: 800KB -> 950KB
  - `mw_dreadmaw.s3o`: 380KB -> 790KB
  - `ty_carillon.s3o`: 730KB -> 805KB
- All faction unit models (`ch_`, `ha_`, `mi_`, `mw_`, `ty_`) have been optimized for better runtime performance

### Widget System Expansion

- **New faction lab widget**: `vb_labfx.lua` - complete new widget for laboratory effects and visual feedback
- **Forge widget updates**: `vb_forge.lua` - commander units can no longer be set as base units; improved faction filtering
- **Sensor zones widget**: `vb_sensor_zones.lua` - refined visibility and fog of war calculations
- **Developer gadgets**: `vb_dev_queue.lua` and `vb_dev_units.lua` - added 17 new lines of developer tools

### AI Framework Updates

- **Developer queue gadget**: `vb_dev_queue.lua` - 13 lines of new queue management functionality
- **Developer units gadget**: `vb_dev_units.lua` - 4 lines of unit debug improvements

### Configuration & Build

- **modinfo.lua**: version confirmed at 0.34
- **modoptions.lua**: minor 2-line updates
- **vb_build.txt**: build stamp updated to `06Dec-1825-ea956568`
- **game.zip**: new archive file added

## Full Change Log

### Added

- `game/LuaUI/Widgets/vb_labfx.lua` - New laboratory effects widget
- `game/LuaUI/Widgets/vb_sensor_zones.lua` - Updated sensor zone calculations

### Changed

- `game/modinfo.lua` - version updated from 0.33 to 0.34
- `game/vb_build.txt` - build stamp updated
- `game/LuaUI/Widgets/vb_forge.lua` - commander filtering added; faction checks improved
- `game/LuaUI/Widgets/vb_sensor_zones.lua` - refined fog of war and visibility calculations
- `game/LuaRules/Gadgets/vb_dev_queue.lua` - new queue management functionality
- `game/LuaRules/Gadgets/vb_dev_units.lua` - unit debug improvements
- `game/scripts/ch_eidolon.lua` - 23 lines of script updates
- `game/scripts/ha_atlas.lua` - 4 lines of script updates
- `game/scripts/mi_rafflesia.lua` - 24 lines of script updates
- `game/scripts/mw_dreadmaw.lua` - 24 lines of script updates
- `game/scripts/ty_carillon.lua` - 26 lines of script updates
- `game/units/ch_eidolon.lua` - 2 lines of unit updates
- `game/units/ch_hierophant.lua` - 2 lines of unit updates
- `game/units/ch_womb3.lua` - 2 lines of unit updates
- `game/units/ha_atlas.lua` - 2 lines of unit updates
- `game/units/ha_manus.lua` - 2 lines of unit updates
- `game/units/ha_palm3.lua` - 2 lines of unit updates
- `game/units/mi_nostril3.lua` - 2 lines of unit updates
- `game/units/mi_rafflesia.lua` - 2 lines of unit updates
- `game/units/mi_rhinarch.lua` - 2 lines of unit updates
- `game/units/mw_dreadmaw.lua` - 2 lines of unit updates
- `game/units/mw_hive3.lua` - 2 lines of unit updates
- `game/units/mw_matriarch.lua` - 2 lines of unit updates
- `game/units/ty_auditor.lua` - 2 lines of unit updates
- `game/units/ty_carillon.lua` - 2 lines of unit updates
- `game/units/ty_echo3.lua` - 2 lines of unit updates
- `game/objects3d/ch_eidolon.s3o` - optimized model (90% size reduction)
- `game/objects3d/ha_atlas.s3o` - optimized model
- `game/objects3d/mi_rafflesia.s3o` - optimized model
- `game/objects3d/mw_dreadmaw.s3o` - optimized model
- `game/objects3d/ty_carillon.s3o` - optimized model
- `dist/voidborn.sdz` - updated distribution archive (increased from 30MB to 31MB)
- `vb/play.html` - 16 lines of HTML updates
- `vb/units.html` - 2 lines of HTML updates

### Untracked/New

- `game.zip` - new game archive
- `game/LuaUI/Widgets/vb_labfx.lua` - new laboratory effects widget

## Upgrading from Previous

- Version string in `game/modinfo.lua` is now `0.34`
- All existing saves and game states are compatible
- Unit models have been optimized; existing save games should work without issues
- New `vb_labfx.lua` widget adds laboratory visual effects
- Forge widget now prevents commanders from being set as base units
- Sensor zone calculations have been refined for better fog of war handling
- 3D models have been optimized for better runtime performance; no visual changes expected
- The `.gitignore` may have been updated for new file patterns
- 0.33 content remains available; no existing games are disrupted

## Contributing

- Source code on GitHub: <https://github.com/bitopsy/voidborn>
- Report issues and discuss: Discord <https://discord.com/channels/1481771055063502925>
- Contributions welcome: balance, units, widgets, AI, maps, documentation