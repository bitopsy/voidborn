# The unit forge and custom units

The player-facing explanation is on the website: <https://f33.fr/vb/forge.html>. This page is the reference.

## Dev console & custom units

Open the console with the key left of `1` (``` ` ``` on QWERTY, `²` on AZERTY) or `/vbconsole`. Works in single-player games (the shipped start scripts) or with `/cheat` on.

Spring cannot register new unit *types* while a game runs, so `/vbcreate` clones any existing unit and overrides what you like on the spawned units. Recipes are remembered as templates (saved between games).

```
/vbcreate dread base=ch_hoplite name="Dread Lord" hp=6000 dmg=2.5 range=1.4 reload=0.6 count=3
/vbcreate mw_leviathan speed=2 hp=50000          (bare unit name = base)
/vbspawn dread 5            spawn more from a template, at the mouse cursor
/vbtemplates   /vbforget dread   /vbbases (list base unit names)
/vbexec vb.create{ id="x", base="mw_nurse", hp=99, lua="Spring.Echo(unitID)" }
```

Options: `name hp metal energy buildtime sight alt count team x z png pngsize shape fire move repeat`, and multipliers `speed range dmg reload`. `lua=` (last option) runs on every spawned unit with `unitID` set. `png=` floats an image above each spawned unit (a bare name means `unitpics/<name>.png`; `png=icons/x.png` is used as given, `pngsize=` is in elmos). Put the file in `game/unitpics/` or loose in `<data dir>/unitpics/` (no rebuild needed). `shape=` gives the unit a **new 3D body** (see the unit forge below). `fire=`, `move=` and `repeat=` set the starting stance. Units appear at the mouse cursor unless `x=`/`z=` are given. Results are echoed in the chat log. On a lab, **REPEAT** loops that lab's production line: a finished queue entry goes to the back of the line with the count it was queued with (the team line of forge designs, which has no lab, never loops).

The console autocompletes: type `/vbcre` and press `TAB` for `/vbcreate`, `base=ch_` and `TAB` for a unit name, and the whole line is syntax highlighted. The **unit forge** (`/vbforge`) is the graphical version of all of this.

### The price of a custom unit

A unit that is stronger than its base unit is not free. Every custom unit gets a price and a build time, worked out automatically from the changes you made:

| change | what it costs |
|---|---|
| `hp` | the extra hit points cost what the hit points they replace cost |
| `speed` `range` `dmg` | a share of the metal cost of the base unit per multiplier point (0.6 / 0.8 / 1.2) |
| `reload` | twice the share per point, and only for a *faster* reload |
| `sight` | the extra sight radius costs what the base sight radius costs |
| `alt` | energy, per elmo of extra altitude |
| `shape` | a share of the metal cost per primitive of the custom body |
| `lua` | a share of the metal cost for a custom script |
| `count` | every unit of the group is built and paid for on its own |

The premium also adds **build points**: the unit takes `(1 + 0.6 x premium / base metal)` times as long to build (capped at 9x). The rules are in `game/LuaRules/Headers/vb_cost.h.lua` and are used by both the gadget (which puts the price on the unit) and the forge panel (which shows it while you design), so the two always agree. The chat log repeats the price of every unit that is created.

The build panel has a **`[+]` tile at the end of the build row** (right after the commander): click it and the unit forge opens, ready to design a new unit.

## The forge panel (`/vbforge`)

`game/LuaUI/Widgets/vb_forge.lua` widget: the unit creation panel. Drag the title bar to move it, drag the corner handle to resize it, `/vbforge` opens and closes it.

Four tabs:

* **BASE** - pick the unit to build on (every buildable unit, with its stats).
* **NUMBERS** - sliders for health, metal, energy, build time, sight, speed, range, damage, reload, altitude, count and team, plus toggle buttons for the starting stance (fire state, move state, repeat). (On a lab, REPEAT loops its production line.)
* **IMAGE** - pick one of the PNGs in `unitpics/` (or `icons/`); it is shown above the unit and can be mapped onto the 3D shape.
* **SHAPE** - build a **new 3D body** out of primitives (box, sphere, cylinder, cone). Per primitive: size, position, rotation, colour, which PNG is mapped onto it and the part of that PNG (the UV rectangle). A live 3D preview shows the result.

`CREATE` sends the design to the gadget, `SAVE` stores it as a template and `LOAD` reads a template back. The footer shows what the unit will cost (the same price the gadget charges). The forge and the console share one template store, so a unit built in the panel can be stamped out again with `/vbspawn <id>` and a recipe typed with `/vbcreate` shows up in the panel.

`game/LuaUI/Widgets/vb_shape3d.lua` widget: draws the custom body of every unit that has one (the shape travels in the unit's `vb_shape` rules parameter), with the PNG mapped onto it.

`game/LuaUI/Headers/vb_forge.h.lua` holds the shared parts: the template store, the shape codec, the mesh builders and the PNG list. The shape of a unit is a string, e.g.

```
box@40,30,50@0,15,0@0,0,0@0.8,0.7,0.6,1@0@0,0,1,1
```

(`kind@size@position@rotation@colour@texture@uv`, several primitives separated by `;`), so `/vbcreate x base=ch_hoplite shape="box@40,30,50@0,15,0@0,0,0@1,1,1,1@0@0,0,1,1"` works from the chat too.

## The forge and Tier 2

**The unit forge needs a finished T2 factory.** Until then the `[+]` tile and the saved designs are greyed out; hovering `[+]` says to upgrade to a Tier 2 factory first (and shows the upgrade progress). Losing the last T2 factory locks the forge again. It is enforced in the game rules, not only in the UI (production queue and `/vbcreate`). Cheats (`/cheat`) and the lobby option *Unit forge needs a Tier 2 factory* (`vb_forge_needs_t2`) lift the lock. T2 units use their own `customParams.kind` (`raider2`, `assault2`, `art2`, `support2`, `heavy2`, `fac2`), so the bot, which only upgrades nothing, keeps using tier 1.
