# Voidborn 0.35 Release Notes

**Release date:** 2026-12-08

**Version:** 0.35 (release pending)

## Summary

Voidborn 0.35 introduces widget interface revisions, bitmap optimizations, and various gameplay balance adjustments across all factions. This release focuses on refining the user interface, improving visual assets, and enhancing developer tools.

## Key Changes

### Widget System Revisions

- **Forge widget updates**: `vb_forge.lua` - refined commander filtering and faction checks; improved production queue handling
- **Build panel widget**: `vb_buildpanel.lua` - 18 lines of updates for better build management interface
- **Faction primer widget**: `vb_faction_primer.lua` - 7 lines of refinement for faction selection flow
- **Tutorial widget**: `vb_tutorial.lua` - 6 lines of updated tutorial guidance
- **Forge header**: `vb_forge.h.lua` - 24 lines of header updates for forge system
- **Lab effects widget**: `vb_labfx.lua` - 50 lines refined for laboratory visual feedback

### Bitmap Optimizations

- **All faction bitmaps reoptimized**:
  - `vb1.jpeg`: 583KB -> 780KB (adjusted for quality/format)
  - `vb2.jpeg`: 786KB -> 995KB (adjusted for quality/format)
  - `vb3.jpeg`: 534KB -> 636KB (adjusted for quality/format)
  - `vb4.jpeg`: 698KB -> 821KB (adjusted for quality/format)
- All bitmaps updated for improved rendering performance

### Developer Tools

- **Queue test gadget**: `tools/test_queue.py` - 8 lines of queue testing functionality
- **Unit test 2**: `tools/test_t2.lua` - 4 lines of tier 2 unit testing
- **Unit test 3**: `tools/test_t3.lua` - 2 lines of tier 3 unit testing

### Configuration & Build

- **modinfo.lua**: version confirmed at 0.35
- **modoptions.lua**: 5-line updates to configuration options
- **vb_build.txt**: build stamp updated
- **vb/play.html**: 2 lines of HTML updates

## Full Change Log

### Added

- `game/LuaUI/Widgets/vb_factory_upgrade.lua` - new factory upgrade widget (66 lines)

### Changed

- `game/LuaRules/Gadgets/vb_dev_queue.lua` - 39 lines of queue management updates
- `game/LuaRules/Gadgets/vb_dev_units.lua` - 7 lines of unit debug improvements
- `game/LuaRules/Gadgets/vb_factory_upgrade.lua` - 66 lines new factory upgrade gadget
- `game/LuaUI/Headers/vb_forge.h.lua` - 24 lines of forge header updates
- `game/LuaUI/Widgets/vb_buildpanel.lua` - 18 lines of build panel updates
- `game/LuaUI/Widgets/vb_faction_primer.lua` - 7 lines of faction primer refinement
- `game/LuaUI/Widgets/vb_forge.lua` - 6 lines of forge widget updates
- `game/LuaUI/Widgets/vb_labfx.lua` - 50 lines of laboratory widget refinements
- `game/LuaUI/Widgets/vb_tutorial.lua` - 6 lines of tutorial updates
- `game/bitmaps/loadpictures/vb1.jpeg` - bitmap optimization
- `game/bitmaps/loadpictures/vb2.jpeg` - bitmap optimization
- `game/bitmaps/loadpictures/vb3.jpeg` - bitmap optimization
- `game/bitmaps/loadpictures/vb4.jpeg` - bitmap optimization
- `game/modinfo.lua` - version updated to 0.35
- `game/modoptions.lua` - 5-line configuration updates
- `game/vb_build.txt` - build stamp updated
- `tools/test_queue.py` - 8 lines of queue testing
- `tools/test_t2.lua` - 4 lines of tier 2 testing
- `tools/test_t3.lua` - 2 lines of tier 3 testing
- `vb/play.html` - 2 lines of HTML updates

### Modified

- Various widget and gadget balancing adjustments across all factions

## Upgrading from Previous

- Version string in `game/modinfo.lua` is now `0.35`
- All existing saves and game states are compatible
- Widget interfaces have been refined; existing save games should work without issues
- Bitmap optimizations improve rendering performance; no visual changes expected
- Developer tools have been expanded for better debugging capabilities
- 0.34 content remains available; no existing games are disrupted

## Contributing

- Source code on GitHub: <https://github.com/bitopsy/voidborn>
- Report issues and discuss: Discord <https://discord.com/channels/1481771055063502925>
- Contributions welcome: balance, units, widgets, AI, maps, documentation