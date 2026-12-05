# Voidborn 0.33 Release Notes

**Release date:** 2026-12-05

**Version:** 0.33 (released)

## Summary

Voidborn 0.33 introduces significant AI framework updates, new widget interfaces, and various balance adjustments across all factions. This release focuses on modernizing the AI setup, expanding the widget system, and refining unit mechanics.

## Key Changes

### AI Framework Overhaul

- **Claude AI integration**: `ai_claude_overmind.lua` renamed to `ai_claude.lua` with 372 lines of improvements and restructuring
- **ChatGPT AI**: `ai_chatgpt_voidmind.lua` updated with 435 lines of new capabilities and bug fixes
- **Gemini AI**: `ai_gemini_apexbot.lua` refined with 580 lines of balance and feature adjustments

### Widget System Expansion

- **New faction primer widget**: `vb_faction_primer.lua` (699 lines) - complete new widget for faction selection
- **Dashboard updates**: `vb_dashboard.lua` and `vb_faction_menu.lua` refined
- **Settings adjustments**: `vb_settings.lua` minor updates
- **Removed**: `gui_panel_snap.lua.off` deprecated widget removed

### Unit & Gadget Balancing

- **Burrow mechanics**: `vb_burrow.lua` minor adjustments (3 lines)
- **Cloak system**: `vb_cloak.lua` minor tuning (3 lines)
- **Commander endgame**: `vb_commander_end.lua` adjustments (8 lines)
- **Miasma gadget**: `vb_miasma.lua` minor fix (4 lines)
- **Resonance gadget**: `vb_resonance.lua` minor fix (4 lines)
- **Touch gadget**: `vb_touch.lua` minor adjustments (6 lines)

### Configuration & Build

- **modinfo.lua**: version confirmed at 0.33
- **modoptions.lua**: minor 2-line updates
- **vb_build.txt**: build stamp updated
- **.gitignore**: likely updated for new files

## Full Change Log

### Added

- `game/LuaUI/Widgets/vb_faction_primer.lua` - New faction primer widget
- `game/LuaRules/Gadgets/ai_claude.lua` - New Claude AI framework (renamed from ai_claude_overmind.lua)

### Changed

- `game/LuaRules/Gadgets/ai_chatgpt_voidmind.lua` - ChatGPT AI updates
- `game/LuaRules/Gadgets/ai_gemini_apexbot.lua` - Gemini AI refinements
- `game/LuaRules/Gadgets/ai_claude_overmind.lua` → `ai_claude.lua` - Renamed and restructured
- `game/LuaUI/Widgets/vb_dashboard.lua` - Dashboard refinements
- `game/LuaUI/Widgets/vb_faction_menu.lua` - Faction menu updates
- `game/LuaUI/Widgets/vb_settings.lua` - Settings adjustments
- `game/LuaRules/Gadgets/vb_burrow.lua` - Burrow mechanics
- `game/LuaRules/Gadgets/vb_cloak.lua` - Cloak system
- `game/LuaRules/Gadgets/vb_commander_end.lua` - Commander endgame
- `game/LuaRules/Gadgets/vb_miasma.lua` - Miasma gadget
- `game/LuaRules/Gadgets/vb_resonance.lua` - Resonance gadget
- `game/LuaRules/Gadgets/vb_touch.lua` - Touch gadget
- `game/LuaUI/Widgets/gui_panel_snap.lua.off` - Removed (deprecated)

### Deprecated/Removed

- `game/LuaUI/Widgets/gui_panel_snap.lua.off` - Removed deprecated widget

## Upgrading from Previous

- Version string in `game/modinfo.lua` is now `0.33`
- All existing saves and game states are compatible
- AI frameworks have been overhauled; existing AI configurations may need review
- New `vb_faction_primer.lua` widget replaces old `gui_panel_snap.lua.off`
- Sensor and detection values updated to match new unit configurations
- The `.gitignore` may have been updated for new file patterns
- 0.32 content remains available; no existing games are disrupted

## Contributing

- Source code on GitHub: <https://github.com/bitopsy/voidborn>
- Report issues and discuss: Discord <https://discord.com/channels/1481771055063502925>
- Contributions welcome: balance, units, widgets, AI, maps, documentation