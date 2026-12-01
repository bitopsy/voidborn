# Voidborn 0.29 Release Notes

**Release date:** 2026-12-01

**Version:** 0.29 (tagged)

## Summary

Voidborn 0.29 is an AI update that adds six new skirmish AI bots — one per major LLM provider family — alongside the existing VoidBot, Darwin, llmAI and Learner bots. Each new bot is a standalone synced gadget under `game/LuaRules/Gadgets/` that plays with fair intel (LOS/radar only by default), manages its own economy, expansion, factory queues, T2 upgrades and army waves, and is registered in `game/LuaAI.lua` so it can be selected via start script `LuaAI=<name>` or mod options.

## Key Changes

### Six New AI Bots

| Bot | Gadget file | Description |
| --- | --- | --- |
| **gemini** | `game/LuaRules/Gadgets/ai_gemini_apexbot.lua` | Adaptive tactical, economic, and ecological skirmish AI (gemini 4.0 neon) |
| **claude** | `game/LuaRules/Gadgets/ai_claude_overmind.lua` | Overmind-style advanced skirmish AI with layered director design (claude 5.5 opus) |
| **gpt** | `game/LuaRules/Gadgets/ai_chatgpt_voidmind.lua` | VoidMind adaptive, faction-aware skirmish AI (chatgpt 6.1 sol) |
| **glm** | `game/LuaRules/Gadgets/ai_glm_overmind.lua` | Overmind layered-director AI with threat grid, economy and production layers (glm 5.3) |
| **mistral** | `game/LuaRules/Gadgets/ai_mistral_apex.lua` | VBAPEX advanced AI bot with per-faction-agnostic unit classification (mistral 4) |
| **nemotron** | `game/LuaRules/Gadgets/ai_nemotron_advanced.lua` | Advanced single-file skirmish AI: macro economy/tech, army waves, kiting, focus-fire, scouting (nvidia nemotron 3.5 super vl) |

All six bots:
- are synced gadgets that never read hidden enemy positions (fair intel by default);
- run a closed-loop economy (metal/energy stalls and floating decide what to build next);
- handle expansion, factories, T2 upgrades and unit production;
- manage attack groups with focus-fire, kiting, retreat-on-low-HP and pursuit of wounded targets;
- are deterministic (sorted iteration, no `pairs()` over game-affecting tables).

### LuaAI Registration

`game/LuaAI.lua` gains six new entries — `gemini`, `claude`, `gpt`, `glm`, `mistral`, `nemotron` — so each bot can be selected in a start script with `LuaAI=<name>` or adopted by bot teams via mod options, exactly like the stock bots. No existing bot (VoidBot, Darwin, llmAI, Learner) is modified or replaced.

### Version Bump

- `game/modinfo.lua`: version bumped from "0.28" to "0.29".

## Full Change Log

### Added

- `game/LuaAI.lua` — six new AI bot entries: gemini, claude, gpt, glm, mistral, nemotron
- `game/LuaRules/Gadgets/ai_gemini_apexbot.lua` — gemini skirmish AI bot
- `game/LuaRules/Gadgets/ai_claude_overmind.lua` — claude Overmind skirmish AI bot
- `game/LuaRules/Gadgets/ai_chatgpt_voidmind.lua` — gpt VoidMind skirmish AI bot
- `game/LuaRules/Gadgets/ai_glm_overmind.lua` — glm Overmind layered-director AI bot
- `game/LuaRules/Gadgets/ai_mistral_apex.lua` — mistral VBAPEX skirmish AI bot
- `game/LuaRules/Gadgets/ai_nemotron_advanced.lua` — nemotron advanced skirmish AI bot

### Changed

- `game/modinfo.lua`: version "0.28" -> "0.29"

### Deprecated/Removed

- None

### Fixed

- None

## Build Information

- **Dist archive** `dist/voidborn.sdz` rebuilt with `--no-install --no-engine-check`
- **Engine:** Spring/Recoil 2026.07.04
- **Tested:** New bots load as synced gadgets and register in `game/LuaAI.lua`; version string in `game/modinfo.lua` is `0.29`

## Upgrading from 0.28

- Version string in `game/modinfo.lua` automatically becomes `0.29`
- All existing saves and game states are compatible
- The six new AI bots are available immediately via `LuaAI=<name>` in start scripts or bot team mod options
- No existing bot behaviour is changed

## Contributing

- Source code on GitHub: <https://github.com/bitopsy/voidborn>
- Report issues and discuss: Discord <https://discord.com/channels/1481771055063502925>
- Contributions welcome: balance, units, widgets, AI, maps, documentation
