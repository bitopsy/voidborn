# Game systems

How the smaller systems behave. None of this is needed to start playing.

## Experience, growth and splitting

`game/LuaRules/Gadgets/vb_experience.lua`: mobile non-commander units grow as they gain experience, up to **2x** their size at `xp = 0.14`. At 0.14 the unit **splits in two**: both halves are normal sized, keep the same health fraction, orders, stances, group and every `/vbcreate` modification (`png`, `name`, `hp`, `speed`, `shape`, ...; a `lua=` snippet is not re-run), and both start again at experience 0. Commanders and structures never split, and a team that is nearly at its unit cap does not split.

**Both numbers are editable by the host (or by anyone in a single player game):**

| | where | default | meaning |
|---|---|---|---|
| `split_xp` | `/vbsettings` panel, or the `split_xp` mod option | `0.14` | the experience at which a unit splits |
| `max_growth` | `/vbsettings` panel, or the `max_growth` mod option | `1.00` | how much bigger it gets first (`1.00` = double size) |

The `/vbsettings` panel is draggable and resizable like the other panels. It shows the values the game is really using; the sliders edit the pending values and `APPLY` sends them to the gadget, which re-scales the units that already grew. The host can also set the numbers in the lobby before the game starts (mod options).

To test quickly: `/vbcreate scout base=mw_skitter lua=Spring.SetUnitExperience(unitID,0.135)` and let it fight.

## Gray matter and mushrooms

`game/LuaRules/Gadgets/vb_mushrooms.lua` + `game/features/vb_graymatter.lua`: when a finished unit dies, its model **shrinks into a lump of gray matter** (about 1.8 s), and the lump leaves a reclaimable feature behind. Left alone, the gray matter **sprouts 3D mushrooms** in random directions (upward from the ground, in all directions when it floats in the void): eight looks (two domes, two bells, a parasol, a morel, a stinkhorn and a cluster), 3 to 9 per patch depending on the size of the unit, each starting to sprout at its own point of the growth curve. They are generated in code (no model files), with pulsing glow spots on the rims and tips.

**The mushrooms are energy.** Builders that can reclaim (Nurse, Weeper, ...) eat them like any feature and the energy goes to their team. A patch holds `seed + (max - seed) * tanh(t / T)` energy after `t` seconds of being left alone, where `max` is the **max health of the dead unit divided by 15** (a 1500 health unit grows up to 100 energy) and `seed` a fifth of that: it grows quickly at first, flattens out, and **never passes the cap** (size follows the same curve, with a hard ceiling of 220 elmos on top). Reclaiming takes energy and size away, and the curve continues from what is left, so a half-eaten patch regrows. Reclaiming is not instant: a Nurse or Weeper takes about **50 energy per second** (`RECLAIM_E_PER_SEC` in the gadget; faster reclaimers and several at once take proportionally more), a **progress bar with the live E/s** shows over a patch while it is eaten, and hovering a patch shows how much energy it holds (`LuaUI/Widgets/vb_mushroom_hover.lua`, which also issues the reclaim order on right-click if the engine did not pick the patch itself). Units that are reclaimed or were still being built leave nothing; set `customParams.nomushroom` on a unit to exclude it.

| mod option | default | meaning |
|---|---|---|
| `mush_enabled` | on | dead units grow mushrooms |
| `mush_grow_secs` | `150` | `T`: 76% grown after `T` seconds, 96% after `2T` |
| `mush_health_div` | `15` | max energy = the dead unit's max health / this |

The other numbers (`SEED_FRAC`, `MAX_FUNGI` = 250 patches, `RECLAIM_PER_E`, ...) are at the top of the gadget.

### Area reclaim (`/vbareclaim`)

`game/LuaUI/Widgets/vb_area_reclaim.lua` takes over an **area reclaim** (the reclaim command dragged as a circle): it finds every reclaimable feature in the circle (mushrooms, rocks, wrecks) and gives each selected reclaimer a queue of single reclaim orders along a **nearest-neighbour path**: the closest one first, then always the closest to where it just was, up to 120 targets. The original area command is queued last, so anything the lookup could not see (units, targets beyond the limit) is still handled by the engine. Shift keeps the builder's current queue; ctrl/alt/meta modes and single-target reclaims are left to the engine. `/vbareclaim` switches it off and on (remembered).

## Production queue (stock units and forge designs)

* The build panel always lists every mobile unit your factories can build (no selection needed); the title bar shows the panel version (`q3`). Clicking one queues it at the selected factory, or at the first factory that can build it.
* Select a factory (hive / womb) and click a mobile unit tile: the unit goes into that factory's own line. Every factory builds in parallel, each line shows a pie chart and `xN` on the tile. Middle-click = hold, right-click = take one out (shift = 5, ctrl+right = cancel the line and refund). Structures still use the engine's normal placement.
* A factory that is **still being built** cannot make anything yet: the unit stays in the queue and waits for it. The tile shows a cyan clock (state `p`), the hover text says `PENDING: the factory is still being built`, and nothing is paid for the unit until the factory is finished. So you can order a unit from a hive that is still under construction and it starts building the moment the hive is done. The build panel prefers a factory that is finished when it picks one for you.
* Forge designs share one team line and appear at your start position. Hover a design tile and click the red **x** (or ctrl+right-click) to delete it.
* `buildTime` is in build points. The queue builds at `BUILD_POWER = 100` points per second (`game/LuaRules/Headers/vb_cost.h.lua`), the same as a factory with workerTime 100.
* Modoption `vb_forge` (default on) lets every player use the forge in a real match; forge units are paid for in the queue and `lua=` is only honoured with cheats or a single human. The free `/vbcreate` console stays cheat-gated.
* `python3 tools/test_queue.py` and `python3 tools/test_buildpanel.py` run the queue and the panel against a mock engine (`tools/test_healthbars.py` does the same for the health bars) (needs `pip install lupa`).

## Sound

Every sound is generated by `tools/gen_sounds.py` (no samples, no licensing) into `game/sounds/`; `tools/add_sounds.py` wires them into the unit and weapon defs (rerun it if you regenerate defs with `tools/gen_defs.py`). Sound items live in `game/gamedata/sounds.lua`.

* Units: select / acknowledge voices per faction, "can't" buzz, builder zaps, structure activate / deactivate sounds, commander under-attack alarm.
* Weapons: a different shot and impact sound for light / medium / heavy lasers, acid spit, spore missiles, maw flame and the commanders' super weapon; three explosion sizes.
* UI: hover, click, build-select, open / close. Game events (`vb_sounds` widget): start jingle, structure placed, unit ready, structure finished, commander alarm, looping space ambience.
* `/vbsound on|off`, `/vbsound vol 0-100`, `/vbsound ambient on|off`.

## Statistics dashboard (`/vbdash`, Ctrl+Shift+D)

A dark dashboard of graphs and radar charts, live during the game and as the match report at the end (it replaces the engine's end screen).

* **Menu bar** (top centre, always there): STATS, SETTINGS, KEYS, ABOUT buttons and the number of players (humans / bots, how many are alive). `/vbdash menu` hides or shows it.
* **HUD** (top right, draggable, foldable): a live leaderboard (rank, score, army value, metal / energy income), a combat / economy radar (click it to switch), the player count. `OPEN` or Ctrl+Shift+D opens the full dashboard.
* **Leaderboard score**: army value + defence value + economy value + 1.5 x enemy value destroyed + 0.05 x damage dealt + 0.2 x metal produced - 0.25 x value lost.
* **Fog of war**: you see your own side exactly. A hidden enemy is scored only from the units you have actually seen (shown with `~`), and `?` means not scouted yet. Spectators, cheat mode and the end of the game show everything. The `stats_visibility` mod option (`fog` by default, or `all`) sets this. It is an interface rule: every client simulates the whole game.
* **Pages**: OVERVIEW (scoreboard, two radars, share donuts, four graphs), GRAPHS (any statistic as one big graph with event markers), ECONOMY, COMBAT, ARMY, REPORT (victory / defeat banner, awards, final figures), and SETTINGS (menu bar, HUD, interface size, shortcuts to the game's other tools, this match's mod options), KEYS (all hotkeys, read from the live hotkey widget) and ABOUT (the game explained).
* **Clickable**: team cards (hide / show, right click = only this team), table headers (sort), small graphs (open big), the timeline and the big graph (pick a moment), events (jump), unit-type buttons. Keys: Esc, 1-9, left / right, Home, End, mouse wheel (zoom the time axis). `/vbdash [open|close|hud|menu|tab <name>|scale <n>]`.
* **Numbers**: `game/LuaRules/Gadgets/vb_stats.lua` measures every team every 5 seconds (damage without overkill, kills and losses by metal value, metal and energy flow, army / defence / economy value, build power, unit mix, per-unit-type damage and kills). The widget is `LuaUI/Widgets/vb_dashboard.lua`, with its data and drawing code in `LuaUI/Headers/vb_stats_*.h.lua`. A new statistic is one line in the gadget plus one line in the `METRICS` table.
* The old *FFA Timeseries HUD* widget is now off by default (the new HUD covers it; F11 turns it back on).
* Test without the engine: `python3 tools/test_stats.py` (part of the build) and `python3 tools/render_dashboard.py OUTDIR [teams] [minutes] [WxH]` (renders every page to PNG on a mock engine).

## Unit census (`/vbstats`)

`game/LuaUI/Widgets/vb_unitstats.lua` widget: tracks every unit and shows totals (units, mobile / structures, health, metal value, average / max experience, splits so far), distributions (histograms) of health, speed, range, damage/s, experience and size, the unit types present, and the units closest to splitting.

Values are the live ones. Drag the title bar; click the scope tag to cycle MINE / ALLIES / ALL VISIBLE.

## UI

Hovering a build icon shows a hexagonal stats panel (metal, energy, build time, health, speed, sight, range, damage, DPS, reload, economy values) next to the build panel, with a six-axis radar profile (HP, speed, sight, range, DPS, cost; each axis scaled against the strongest Voidborn unit, square-root scale). Saved forge designs get the same panel, computed from the design's own numbers and price.

The engine's stock build panel is hidden; the Lua widget `game/LuaUI/Widgets/vb_buildpanel.lua` is the only build menu. Widget text uses the generated `game/fonts/VoidbornGlyph.ttf` (`python3 tools/gen_font.py` rebuilds it).

## Health bars

`game/LuaUI/Widgets/vb_healthbars.lua` draws a bar above every selected unit (mode *always*: every visible unit): green to red for your units and allies, a red bar for enemies, and a second blue bar for the build progress of an unfinished structure. By default bars show **only on selected units** (and the build progress of selected unfinished structures); `/vbhealth` cycles *selected* / *always* / *damaged* (and selected) / *off*; the choice is remembered. Structure tiles of the build panel show a pie with the build progress of the most advanced one under construction (blue pie = a builder is working on it, `xN` = how many are being built).

### Zoomed-out icons

Every unit shows a **role icon** when the camera is far out. The icons are shared by all factions: one per role (commander, builder, scout, raider, assault, artillery, support, heavy, factory, metal extractor, energy, advanced energy, storage, radar, light defence, heavy defence), white glyphs that the engine tints with the team colour. Forge designs use the icon of their base unit. `tools/gen_icons.py` draws them (`game/icons/vb_<role>.png`) and writes `game/gamedata/icontypes.lua`; `tools/gen_defs.py` sets `iconType = "vb_<role>"` on every unit def, and `tools/test_icons.py` checks the wiring. How far out the camera must be before units turn into icons is the engine's own setting (`/disticon <n>`).

### Sensor ranges (`/vbranges`)

`game/LuaUI/Widgets/vb_ranges.lua` draws the **line of sight (green)** and **radar (blue)** circles on the ground for the selected units, using the live values (forge designs with extra sight, radars that are switched off). While you are placing a structure, its ranges are shown at the mouse. The circles are drawn **half as opaque while any unit is selected**. `/vbranges` cycles *selected* / *all your units* / *off*; the choice is remembered.

