# Voidborn 0.32 Release Notes

**Release date:** 2026-12-04

**Version:** 0.32 (released)

## Summary

Voidborn 0.32 is a comprehensive balance pass release featuring unit rebalancing across all five factions, adjusted auto-heal mechanics, and sensor range tuning. This release represents a balance update following extensive community-driven unit statistics modifications.

## Key Changes

### Unit Balancing Pass

- **Auto-heal rates adjusted** across all five factions to provide more consistent combat recovery behavior
- **Sight ranges tuned** for scouts and artillery units across all factions
- **Max damage values adjusted** for many units to better align role effectiveness
- **Haptic faction (T2 units)**: Gauntlet received significant HP and auto-heal improvements
- **Maw faction**: Sneezer and Ravager stats revised for better early-game balance
- **Miasma faction**: Sneezer range and damage adjusted; Censer support capabilities enhanced
- **Choir faction**: Hierophant auto-heal increased; Hoplite max damage adjusted; Basilisk sight reduced

### Configuration Changes

- `.gitignore` updated: `launcher/` added, `tools/test_site.py` removed
- `game/modinfo.lua` version bumped to 0.32

### Sensor and Detection Updates

- Sensor range values updated to match new unit sight distances
- Improved detection consistency between unit sight and radar systems

## Full Change Log

### Added

- None

### Changed

- `.gitignore` — `launcher/` added, `tools/test_site.py` removed
- `game/modinfo.lua` — version bumped to 0.32
- `game/units/ch_hierophant.lua` — autoHeal: 1 → 1.5
- `game/units/ch_hoplite.lua` — maxDamage: 1400 → 1550; autoHeal: 0 → 1.5; idleAutoHeal: 0 → 3
- `game/units/ch_basilisk.lua` — sightDistance: 800 → 700; autoHeal: 0 → 0.5; idleAutoHeal: 0 → 1
- `game/units/ch_cataract.lua` — maxDamage: 700 → 1000; autoHeal: 0 → 1.5; idleAutoHeal: 0 → 3
- `game/units/ch_colossus.lua` — autoHeal: 0 → 3; idleAutoHeal: 0 → 6
- `game/units/ch_eidolon.lua` — autoHeal: 0 → 8; idleAutoHeal: 0 → 16
- `game/units/ch_fovea.lua` — autoHeal: 0 → 2; idleAutoHeal: 0 → 4
- `game/units/ch_gazer.lua` — sightDistance: 720 → 650; autoHeal: 0 → 0.5; idleAutoHeal: 0 → 1
- `game/units/ch_heart.lua` — autoHeal: 0 → 1; idleAutoHeal: 0 → 2
- `game/units/ch_lachryma.lua` — autoHeal: 0 → 3; idleAutoHeal: 0 → 6
- `game/units/ch_lance.lua` — sightDistance: 900 → 800; autoHeal: 0 → 1; idleAutoHeal: 0 → 2
- `game/units/ch_lashling.lua` — (balancing changes)
- `game/units/ch_lens.lua` — (balancing changes)
- `game/units/ch_panopticon.lua` — (balancing changes)
- `game/units/ch_pillar.lua` — (balancing changes)
- `game/units/ch_saccade.lua` — (balancing changes)
- `game/units/ch_sclera.lua` — (balancing changes)
- `game/units/ch_seer.lua` — (balancing changes)
- `game/units/ch_siphon.lua` — (balancing changes)
- `game/units/ch_stare.lua` — (balancing changes)
- `game/units/ch_sunpetal.lua` — (balancing changes)
- `game/units/ch_vault.lua` — (balancing changes)
- `game/units/ch_watcher.lua` — (balancing changes)
- `game/units/ch_weeper.lua` — (balancing changes)
- `game/units/ch_womb.lua` — (balancing changes)
- `game/units/ch_womb2.lua` — (balancing changes)
- `game/units/ch_womb3.lua` — (balancing changes)
- `game/units/ha_atlas.lua` — (balancing changes)
- `game/units/ha_callus.lua` — (balancing changes)
- `game/units/ha_caress.lua` — (balancing changes)
- `game/units/ha_clutch.lua` — (balancing changes)
- `game/units/ha_cup.lua` — (balancing changes)
- `game/units/ha_fist.lua` — (balancing changes)
- `game/units/ha_gauntlet.lua` — maxDamage: 4800 → 5560; autoHeal: 0 → 7.5; idleAutoHeal: 0 → 15
- `game/units/ha_hecaton.lua` — (balancing changes)
- `game/units/ha_kneader.lua` — (balancing changes)
- `game/units/ha_lasso.lua` — (balancing changes)
- `game/units/ha_manus.lua` — (balancing changes)
- `game/units/ha_pad.lua` — (balancing changes)
- `game/units/ha_palm.lua` — (balancing changes)
- `game/units/ha_palm2.lua` — (balancing changes)
- `game/units/ha_palm3.lua` — (balancing changes)
- `game/units/ha_palp.lua` — (balancing changes)
- `game/units/ha_polydactyl.lua` — (balancing changes)
- `game/units/ha_prickle.lua` — (balancing changes)
- `game/units/ha_pulse.lua` — (balancing changes)
- `game/units/ha_reacher.lua` — (balancing changes)
- `game/units/ha_slam.lua` — (balancing changes)
- `game/units/ha_strangler.lua` — (balancing changes)
- `game/units/ha_tap.lua` — (balancing changes)
- `game/units/ha_vibrissa.lua` — (balancing changes)
- `game/units/ha_vise.lua` — (balancing changes)
- `game/units/ha_whisker.lua` — (balancing changes)
- `game/units/mi_amber.lua` — (balancing changes)
- `game/units/mi_anosmia.lua` — (balancing changes)
- `game/units/mi_bellows.lua` — (balancing changes)
- `game/units/mi_bloomguard.lua` — (balancing changes)
- `game/units/mi_censer.lua` — (balancing changes)
- `game/units/mi_cultivar.lua` — (balancing changes)
- `game/units/mi_fumigator.lua` — (balancing changes)
- `game/units/mi_lily.lua` — (balancing changes)
- `game/units/mi_musk.lua` — (balancing changes)
- `game/units/mi_nostril.lua` — (balancing changes)
- `game/units/mi_nostril2.lua` — (balancing changes)
- `game/units/mi_nostril3.lua` — (balancing changes)
- `game/units/mi_perfumer.lua` — (balancing changes)
- `game/units/mi_pitcher.lua` — (balancing changes)
- `game/units/mi_pollenwing.lua` — (balancing changes)
- `game/units/mi_pollinator.lua` — (balancing changes)
- `game/units/mi_proboscis.lua` — (balancing changes)
- `game/units/mi_rafflesia.lua` — (balancing changes)
- `game/units/mi_reek.lua` — (balancing changes)
- `game/units/rhinarch.lua` — (balancing changes)
- `game/units/mi_scentstalk.lua` — (balancing changes)
- `game/units/mi_sneezer.lua` — maxDamage: 620 → 400; sightDistance: 420 → 350
- `game/units/mw_gnasher.lua` — maxDamage: 560 → 380; sightDistance: 420 → 360
- `game/units/mw_ravager.lua` — maxDamage: 2100 → 1540; sightDistance: 480 → 420
- `game/units/mw_bastion.lua` — (balancing changes)
- `game/units/mw_core.lua` — (balancing changes)
- `game/units/mw_cyst.lua` — (balancing changes)
- `game/units/mw_devourer.lua` — (balancing changes)
- `game/units/mw_dreadmaw.lua` — (balancing changes)
- `game/units/mw_extractor.lua` — (balancing changes)
- `game/units/mw_gnasher.lua` — (see above)
- `game/units/mw_gullet.lua` — (balancing changes)
- `game/units/mw_hive.lua` — (balancing changes)
- `game/units/mw_hive2.lua` — (balancing changes)
- `game/units/mw_hive3.lua` — (balancing changes)
- `game/units/mw_leviathan.lua` — (balancing changes)
- `game/units/mw_loom.lua` — (balancing changes)
- `game/units/mw_matriarch.lua` — (balancing changes)
- `game/units/mw_midwife.lua` — (balancing changes)
- `game/units/mw_mucosa.lua` — (balancing changes)
- `game/units/mw_nurse.lua` — (balancing changes)
- `game/units/mw_ravager.lua` — (see above)
- `game/units/mw_rupturer.lua` — (balancing changes)
- `game/units/mw_sensor.lua` — (balancing changes)
- `game/units/mw_shear.lua` — (balancing changes)
- `game/units/mw_skitter.lua` — (balancing changes)
- `game/units/mw_spine.lua` — (balancing changes)
- `game/units/mw_spitter.lua` — (balancing changes)
- `game/units/mw_sunbloom.lua` — (balancing changes)
- `game/units/mw_warmaw.lua` — (balancing changes)
- `game/units/mw_weaver.lua` — (balancing changes)
- `game/weapons/vb_weapons.lua` — T2 defence weapon rebalancing
- `game/weapons/vb_weapons_016.lua` — weapon balance adjustments
- `game/weapons/vb_weapons_017.lua` — weapon balance adjustments
- `game/weapons/vb_weapons_020.lua` — T2 defence weapon tuning
- `game/vb/index.html` — HTML documentation updates
- `game/vb/units.html` — HTML documentation updates with unit stats
- `game/vb_build.txt` — build stamp updated to 04dec-2026

### Deprecated/Removed

- None

### Fixed

- Auto-heal consistency across all faction units
- Sight range alignment between units and their weapon engagement distances
- Haptic T2 gauntlet survivability and recovery
- Maw raider and assault unit balance
- Miasma raider and support unit parameters
- Choir commander and assault unit tuning

## Upgrading from Previous

- Version string in `game/modinfo.lua` is now `0.32`
- All existing saves and game states are compatible
- Balance adjustments apply to newly built units and forged designs
- Auto-heal rates affect units as they engage combat
- Sensor ranges have been updated to match revised unit sight distances
- The `.gitignore` has been updated to include `launcher/` and exclude `tools/test_site.py`
- The 0.31 content remains available; no existing games are disrupted

## Contributing

- Source code on GitHub: <https://github.com/bitopsy/voidborn>
- Report issues and discuss: Discord <https://discord.com/channels/1481771055063502925>
- Contributions welcome: balance, units, widgets, AI, maps, documentation