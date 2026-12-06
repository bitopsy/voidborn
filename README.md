![VOIDBORN](card.png)

# VOIDBORN

A free, open-source 3D space RTS for the Spring/Recoil engine, in the Total Annihilation tradition. Five factions of surreal, cute alien monsters, one for each sense organ, fight over floating asteroids. **Every mobile unit flies**, and you can **design your own units in-game**: the unit forge takes any unit, changes its numbers, gives it a new 3D body and puts a fair price on it.

## Play

1. **Easiest:** the [Voidborn page on the Coilbox hub](https://hub.coilbox.org/games/VB) has the game, the map and the running servers, for single player and multiplayer alike.
2. **Launcher:** grab the pre-compiled launcher for Linux, Windows, or macOS (ARM64) from the [latest release](https://github.com/bitopsy/voidborn/releases/latest).
3. **By hand:** put `voidborn.sdz` in the `games/` folder and `voidborn_rift.sd7` in the `maps/` folder of your Spring data directory, then start the engine with a start script:

```
spring Play_Choir_vs_Bot.txt
```

When the game screen loads, press Enter or the Start button. Use `Watch_Bot_vs_Bot.txt` to spectate two bots, or `Play_Choose_Faction_vs_Bot.txt` to pick your faction from an in-game menu. Voidborn is its own game, not a BAR mod, so it does not start from the BAR lobby.

More detail, Flatpak paths and multiplayer: [docs/play.md](docs/play.md). Website: <https://f33.fr/vb/>

## The five factions

| Faction | Sense | Style |
|---|---|---|
| **Choir of the Eye** | Sight | Pale, many-eyed cyclopes. Long-range lasers, fragile up close. |
| **Maw Swarm** | Taste | Chitinous, toothed, many-legged. Short reach, tough, regenerating, cheap. |
| **Tympan Conclave** | Hearing | Floating ears, horns and drums. Sound waves with wide splash that hit harder when many land on one target. |
| **Miasma Bloom** | Smell | Drifting snouts and flowers. Slow and tough; every hit poisons and scents its target. |
| **Haptic Grasp** | Touch | Slow and short-sighted, but very explosive and damaging. |

Each faction has more than 25 units across three tiers; the full list is in [docs/units.md](docs/units.md) and on the [build tree](https://f33.fr/vb/units.html).

## What makes it different

* **Layers are real.** Scouts and raiders hover at 60–95 elmos, assaults around 90, artillery near 150, titans at 210–230. The official map, **Voidborn Rift**, is a tiered void of floating asteroids with no water.
* **You create the units.** Open the forge from the `[+]` tile in the build panel (it unlocks with a Tier 2 factory). Whatever you make costs more the stronger it is than the unit you started from. See [docs/forge.md](docs/forge.md).
* **Units grow and split.** Experience makes a unit bigger; at the split threshold it becomes two. The host can tune both numbers.

## Maps

**Voidborn Rift** ships with the game (2–4 players, 43 metal spots). More arenas are in the [BAR-Maps repository](https://github.com/bitopsy/BAR-Maps): drop a `.sd7` into your `maps/` folder and it appears in the map list. Full list with previews and statistics: [docs/maps.md](docs/maps.md) or the [website](https://f33.fr/vb/maps.html).

## More documentation

| | |
|---|---|
| [docs/play.md](docs/play.md) | running the game, the faction menu, multiplayer |
| [docs/units.md](docs/units.md) | every unit, faction mechanics, factory tiers |
| [docs/forge.md](docs/forge.md) | the unit forge, the console, how custom units are priced |
| [docs/systems.md](docs/systems.md) | experience, mushrooms, production queue, dashboard, UI widgets, sound |
| [docs/maps.md](docs/maps.md) | all maps with statistics |
| [docs/building.md](docs/building.md) | building from source, repository layout, releasing |

## Community and contributing

* **Discord:** <https://discord.com/channels/1481771055063502925>
* **Multiplayer:** [SkyLobby](https://github.com/skynet-gh/skylobby/releases/latest) is the lobby client for Spring games; the [Coilbox hub](https://hub.coilbox.org/games/VB) lists running servers.
* **Roadmap:** <https://f33.fr/vb/roadmap.html>
* **Help wanted:** volunteer 24/7 servers, playtesters and balance feedback, and streamers or curators who could help the game reach Steam. Say hello on Discord or open an issue.
