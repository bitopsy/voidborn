# Play, step by step

The short version is in the [README](../README.md). This page has the details.

## How to run it

Voidborn is its own game (not a BAR mod), so you start it with an engine binary and a start script, not from the BAR lobby.

**The easiest way — [the Voidborn page on the Coilbox hub](https://hub.coilbox.org/games/VB)** — for both single player
and multiplayer: it carries the game, the map, the faction art and the links, and it is where the running servers are
listed. Everything below is what to do if you would rather set it up yourself.

### Latest Release with Launcher

The latest release on GitHub includes a pre-compiled launcher for Linux and Windows,
attached to the release page. This launcher provides an easy way to start Voidborn
without manually building the archive or using the command line.

- **Linux (x86_64):** [voidborn launcher](https://github.com/bitopsy/voidborn/releases/latest) — pre-compiled launcher for Linux
- **Windows:** [voidborn launcher](https://github.com/bitopsy/voidborn/releases/latest) — pre-compiled launcher for Windows (EXE)

### How to run it directly from Spring

If you have the Spring engine installed (not BAR), you can launch Voidborn directly:

```
spring Play_Choir_vs_Bot.txt
```

The game archive (`voidborn.sdz`) and the map (`voidborn_rift.sd7`) must be in the `games/` and `maps/` folders of your Spring data directory; the start script names the game.

Versions are numbered in the 0.x series, one release at a time: the releases so far are
**0.1** (the first public version, previously numbered 1.0), **0.14** (previously 1.4),
and the later ones up to the latest. The release tags on GitHub carry the same numbers; the [Releases page](https://github.com/bitopsy/voidborn/releases/latest) always has the current one.

For a Flatpak install of BAR the data directory is typically under `~/.var/app/info.beyondallreason.bar/`
(look for the folder that already contains BAR's own `games/` and `maps/`). Copy the two archives
there, then launch that install's `spring` binary with a start script (you may need to run it
from a Flatpak shell).

When the game screen loads, press **Enter / the Start button** (you can also place your start spot first).
`Watch_Bot_vs_Bot.txt` starts two bots against each other so you can spectate; `Watch_4Factions_FFA.txt`
starts four, one of each faction, in a free-for-all on the four start spots of Voidborn Rift.
`Play_Tympan_vs_Bot.txt` and `Play_Miasma_vs_Bot.txt` put you in the new factions against a bot
of the other one. `Play_Choose_Faction_vs_Bot.txt` sets no side at all, so the **faction menu**
appears (below).

## Choosing a faction

If the lobby or the start script has not chosen your faction (the team has no side), a **faction menu** appears on the screen before the game starts: one card per faction. Click one, press its number key, or type `/vbfaction tympan`; you can change your mind until the game starts, and your commander of that faction is spawned at the start. If you do nothing you get the old default (the factions in turn by team number). A faction chosen in the lobby or the start script (`Side=`) is final and no menu is shown; spectators and replays get none. The host can switch the menu off with the lobby option *Faction menu before the start* (`faction_menu`). Widget `vb_faction_menu.lua`; the choice reaches `game_spawn.lua` as the message `vbfaction:<Side>`.

## Multiplayer & Community

* **SkyLobby**: https://github.com/skynet-gh/skylobby/releases/latest — the lobby client for Spring engine games (it is the successor to SpringLobby). Download the installer for your platform there, then use it to find and join multiplayer games of Voidborn. The manual is at https://github.com/skynet-gh/skylobby/wiki/User-Guide. Host your own server to keep a persistent 24/7 Voidborn world running.
* **Coilbox hub**: https://hub.coilbox.org/games/VB — The game's page on the hub: the game itself, the four factions with their art, the unit encyclopedia and the running servers. **Start here, for single player and for multiplayer alike** — it is the shortest path to a match.
* **Discord**: https://discord.com/channels/1481771055063502925 — Join the Voidborn community to find games, discuss strategies, and coordinate with other players.
* **Website**: https://f33.fr/vb/ — Official Voidborn website with downloads, changelog, and community posts. It has a page per subject: [Play](https://f33.fr/vb/play.html), [Maps](https://f33.fr/vb/maps.html), the [Unit Forge](https://f33.fr/vb/forge.html) (how a custom unit is designed, what it costs and how it grows and splits) and the [Roadmap](https://f33.fr/vb/roadmap.html).

We are looking for volunteer 24/7 hosts to keep a persistent Voidborn server running. If you have a server that can run the Spring engine 24/7, please join the Discord and let us know! Help grow the multiplayer community.
