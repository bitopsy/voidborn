# Building, modding and releasing

## Regenerating / modding

`voidborn_source.zip` has the generators (Python: models, textures, unit/weapon defs, map) and the game folder. `python3 tools/gen_assets.py && python3 tools/gen_defs.py && python3 tools/add_sounds.py` rebuild the models and the unit/weapon/script files **of the two 0.16 factions**; `gen_assets.py tympan miasma` does only their assets and keeps the rest. `gen_defs.py --all` also rewrites Choir and Maw, which carry hand edits since 0.15 (the Q-gun, the Gaze beam, the Acid Spit glob, the cloak flags): review the diff. `tools/preview_factions.py tympan` renders a contact sheet.

## Repository layout

Everything the game contains lives in `game/` — that is the folder `build_sdz.py` zips into `voidborn.sdz`. The old copies of those folders at the repo root are gone; there is one copy of everything.

```
game/                 the game itself (this is what ships)
  LuaRules/           the game logic
    Gadgets/          one file per feature (queue, forge, experience, icons, ...)
    Headers/          shared rules used by more than one gadget
  LuaUI/              the interface
    Widgets/          one file per widget (build panel, forge, health bars, ...)
    Headers/          shared helpers for the widgets
  units/ weapons/     the unit and weapon definitions
  gamedata/ scripts/  unit scripts, sounds, icon types
  icons/ unitpics/    the role icons and the unit pictures
  modinfo.lua modoptions.lua   the game description and the lobby options
  luaui.lua luaai.lua          the interface and AI entry points
  vb_build.txt        the build stamp (written by build_sdz.py, shown by the build panel)
tools/                the generators (models, textures, defs, icons, map) and the smoke tests
map/                  the map source
dist/                 the build output: voidborn.sdz, voidborn_rift.sd7
out/                  generated images that are not part of the game
vb/                   the website (all local, no external requests)
docs/                 the reference notes (these pages)
```

`build_sdz.py` (repo root) is the one command that builds and installs; `install_and_build.py` unpacks a source zip over the repo first.

## Building and installing (`build_sdz.py`)

`python3 build_sdz.py` is the one command that builds the game and proves that the engine will run it (`pip install lupa` first). It stops with exit code 1 at the first failed step:

1. every Lua file in `game/` must compile (Lua 5.1, as in the engine)
2. the smoke tests `tools/test_*.py` must pass
3. `dist/voidborn.sdz` is built, with a build stamp `<date-time>-<content hash>` in `vb_build.txt`
4. the archive is re-opened and compared with `game/` file by file (names, sha256, CRCs, `modinfo.lua` at the root, Lua syntax of the archived copy)
5. it is copied atomically to `~/.spring/games/voidborn.sdz` (`--games-dir` or `SPRING_GAMES_DIR` to change it) and the copy is compared with the build; other archives of the same game in that folder are renamed `*.disabled-<stamp>` so that they cannot shadow it (copies in other data folders are reported)
6. `spring-headless` runs `Watch_Bot_vs_Bot.txt` and its log must contain `[VB] build <stamp>` (logged by `game/LuaRules/Gadgets/vb_buildinfo.lua` from the archive the engine really mounted). Without a headless engine the step is reported as NOT verified (`--engine PATH`, `--strict-engine`, `--no-engine-check`)

In game, the title bar of the build panel ends with the same stamp. Options: `--no-install`, `--no-tests`, `--keep-others`.

### Releasing (`.github/workflows/release.yml`)

Pushing a `vX.Y.Z` tag (or creating a release) builds both archives on the runner
and attaches them to the release: `voidborn-<tag>.sdz` and
`voidborn-map-<tag>.sd7`. It runs the same build as here (`build_sdz.py`,
`tools/build_map.py`, `tools/gen_skybox.py`) and only skips the install and the
engine check, because a runner has neither an engine nor a games folder. The
workflow refuses to build anything that is not shaped like `X.Y.Z`.

The map is generated from `map/mapinfo.lua` and the height map the generator
makes (`tools/build_map.py`, about 20 seconds), together with the skybox the
map asks for (`tools/gen_skybox.py`, a DDS cubemap with a nebula and stars).

