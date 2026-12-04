#!/usr/bin/env python3
"""
build_tree.py - compile Voidborn unit definitions into an embeddable depth / build tree.

It reads the game's unit Lua files (units/*.lua), works out for every faction

    commander -> structures -> Lab T1 -> T1 units
                                  `-(upgrade)-> Lab T2 -> T2 units, adv. builder -> burrow defence / jammer
                                                  `-(upgrade)-> Lab T3 -> T3 heavy

and writes ONE self-contained HTML file (data, CSS and JS inlined, no network needed) that you can
drop into a website with an <iframe>, or paste as a fragment into an existing page.

Usage
-----
    python build_tree.py u.zip                          # -> voidborn_tree.html
    python build_tree.py path/to/game --release 0.31    # directory that contains units/ (and unitpics/)
    python build_tree.py u.zip --fragment -o tree.frag.html    # paste-able <div>+<style>+<script>
    python build_tree.py u.zip --json tree.json --text         # also dump JSON + print an ASCII tree
    python build_tree.py u.zip --pics link --pics-url /img/voidborn/units   # reference pictures by URL

Only the Python standard library is required. Pillow is optional: with it, inlined pictures are
shrunk to small WebP thumbnails (~400 KB for all 137); without it the original PNGs are inlined.

How the tree is derived (all from the unit files, nothing hard-coded per unit)
-----------------------------------------------------------------------------
* A unit's parents are the builders that list it in `buildOptions`.  Upgraded labs / advanced
  builders repeat their predecessor's list, so only the *new* entries become edges - that is what
  makes "what does Lab T2 / T3 unlock" visible.
* `customParams.upgrade_to` creates a dashed "lab upgrade" edge (cost in upgrade_metal/_energy/_seconds).
* Depth = shortest number of build/upgrade steps from the commander.
* Units that no builder can build (e.g. programmable templates) are listed separately.
* Sanity checks are reported as warnings (missing references, tier mismatches, cumulative-cost
  mismatches on upgraded labs, missing pictures).  Use --strict to fail on any warning.
"""
from __future__ import annotations

import argparse
import base64
import io
import json
import os
import re
import sys
import zipfile
from collections import defaultdict, deque

# --------------------------------------------------------------------------------------
# Presentation metadata (override any of it with --meta file.json)
# --------------------------------------------------------------------------------------
FACTION_META = {
    #  id        display name       sense (flavour)  accent colour
    "choir":  {"name": "Choir of the Eye", "sense": "Sight",   "accent": "#c9b8ff"},
    "maw":    {"name": "Maw Swarm",        "sense": "Taste",   "accent": "#ff6b7a"},
    "haptic": {"name": "Haptic",           "sense": "Touch",   "accent": "#f0a35e"},
    "miasma": {"name": "Miasma",           "sense": "Smell",   "accent": "#9bcf53"},
    "tympan": {"name": "Tympan",           "sense": "Hearing", "accent": "#4cc3d9"},
}

KIND_LABEL = {
    "com": "Commander", "con": "Builder", "con2": "Advanced builder",
    "fac": "Lab T1", "fac2": "Lab T2", "fac3": "Lab T3",
    "mex": "Metal extractor", "solar": "Energy", "heart": "Adv. energy", "store": "Storage",
    "radar": "Radar", "jammer": "Radar jammer",
    "def1": "Light defence", "def2": "Heavy defence", "def3": "Burrow defence",
    "scout": "Scout", "raider": "Raider", "raider2": "Raider II",
    "assault": "Assault", "assault2": "Assault II", "art": "Artillery", "art2": "Artillery II",
    "support": "Support", "support2": "Support II",
    "heavy": "Heavy", "heavy2": "Heavy II", "heavy3": "Heavy III",
    "combat": "Programmable",
}
STRUCT_KINDS = {"mex", "solar", "heart", "store", "radar", "jammer", "def1", "def2", "def3"}
LAB_KINDS = ("fac", "fac2", "fac3")
# column ordering inside one parent's children (labs first so the upgrade "spine" stays on top)
KIND_RANK = {k: i for i, k in enumerate(
    ["fac", "fac2", "fac3", "con", "con2", "scout", "raider", "raider2", "assault", "assault2",
     "art", "art2", "support", "support2", "heavy", "heavy2", "heavy3",
     "mex", "solar", "heart", "store", "radar", "jammer", "def1", "def2", "def3", "combat", "com"])}


# --------------------------------------------------------------------------------------
# Minimal Lua table parser  (handles `return { id = { k = v, nested = {...}, list = {"a","b"} } }`)
# --------------------------------------------------------------------------------------
class LuaError(ValueError):
    pass


_TOKEN = re.compile(r"""
    (?P<ws>\s+)
  | (?P<cmt>--\[(?P<eq>=*)\[.*?\](?P=eq)\]|--[^\n]*)
  | (?P<str>"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*')
  | (?P<num>-?(?:0[xX][0-9a-fA-F]+|\d+\.?\d*(?:[eE][-+]?\d+)?|\.\d+))
  | (?P<id>[A-Za-z_][A-Za-z_0-9]*)
  | (?P<p>[{}\[\]=,;])
""", re.X | re.S)


def _lex(src: str):
    pos, out = 0, []
    while pos < len(src):
        m = _TOKEN.match(src, pos)
        if not m:
            raise LuaError(f"unexpected character {src[pos]!r} at offset {pos}")
        pos = m.end()
        kind = m.lastgroup
        if kind in ("ws", "cmt", "eq"):
            continue
        out.append((kind, m.group(kind)))
    return out


def _unquote(s: str) -> str:
    esc = {"n": "\n", "t": "\t", "r": "\r"}
    return re.sub(r"\\(.)", lambda m: esc.get(m.group(1), m.group(1)), s[1:-1])


class _Parser:
    def __init__(self, toks):
        self.t, self.i = toks, 0

    def peek(self, off=0):
        j = self.i + off
        return self.t[j] if j < len(self.t) else (None, None)

    def next(self):
        tok = self.peek()
        self.i += 1
        return tok

    def expect(self, ch):
        if self.next() != ("p", ch):
            raise LuaError(f"expected {ch!r}")

    def value(self):
        k, v = self.next()
        if k == "p" and v == "{":
            return self.table()
        if k == "str":
            return _unquote(v)
        if k == "num":
            return float(v) if re.search(r"[.eE]", v) and not v.lower().startswith("0x") else int(v, 0)
        if k == "id":
            return {"true": True, "false": False, "nil": None}.get(v, v)
        raise LuaError(f"unexpected token {v!r}")

    def table(self):
        arr, obj = [], {}
        while True:
            k, v = self.peek()
            if k is None:
                raise LuaError("unterminated table")
            if (k, v) == ("p", "}"):
                self.next()
                break
            if k == "p" and v in ",;":
                self.next()
                continue
            if k == "id" and self.peek(1) == ("p", "="):
                self.i += 2
                obj[v] = self.value()
            elif (k, v) == ("p", "["):
                self.next()
                key = self.value()
                self.expect("]")
                self.expect("=")
                obj[key] = self.value()
            else:
                arr.append(self.value())
        if obj and arr:
            obj.update({i + 1: x for i, x in enumerate(arr)})
            return obj
        return arr if arr else obj  # empty table -> {}


def parse_lua_return(src: str) -> dict:
    toks = _lex(src)
    for i, (k, v) in enumerate(toks):
        if (k, v) == ("id", "return"):
            p = _Parser(toks)
            p.i = i + 1
            p.expect("{")
            return p.table()
    raise LuaError("no `return { ... }` found")


def as_list(x):
    return x if isinstance(x, list) else []


def num(x, default=0):
    try:
        return int(float(x))
    except (TypeError, ValueError):
        return default


# --------------------------------------------------------------------------------------
# Source access: a directory or a .zip, with or without a wrapping folder
# --------------------------------------------------------------------------------------
class Source:
    def __init__(self, path: str):
        self.zip = None
        if os.path.isfile(path) and zipfile.is_zipfile(path):
            self.zip = zipfile.ZipFile(path)
            names = [n for n in self.zip.namelist() if not n.endswith("/") and "__MACOSX" not in n]
            lua = [n for n in names if n.endswith(".lua") and ("/" + n).find("/units/") >= 0]
            if not lua:
                raise SystemExit(f"{path}: no units/*.lua inside the archive")
            self.prefix = lua[0][: ("/" + lua[0]).find("/units/")]
            if self.prefix:
                self.prefix += "/"
            self.names = set(names)
        elif os.path.isdir(path):
            if os.path.isdir(os.path.join(path, "units")):
                self.root = path
            elif os.path.basename(os.path.normpath(path)) == "units":
                self.root = os.path.dirname(os.path.normpath(path))
            elif any(f.endswith(".lua") for f in os.listdir(path)):
                self.root = os.path.dirname(os.path.abspath(path))
                self.units_dir = os.path.abspath(path)
            else:
                raise SystemExit(f"{path}: cannot find a units/ folder")
        else:
            raise SystemExit(f"{path}: not a directory or zip file")

    def unit_files(self):
        if self.zip:
            pre = self.prefix + "units/"
            return sorted(n for n in self.names if n.startswith(pre) and n.endswith(".lua"))
        d = getattr(self, "units_dir", os.path.join(self.root, "units"))
        return sorted(os.path.join(d, f) for f in os.listdir(d) if f.endswith(".lua"))

    def read(self, rel_or_abs: str):
        """Read a path returned by unit_files(), or a path relative to the game root."""
        try:
            if self.zip:
                name = rel_or_abs if rel_or_abs in self.names else self.prefix + rel_or_abs
                return self.zip.read(name)
            p = rel_or_abs if os.path.isabs(rel_or_abs) else os.path.join(self.root, rel_or_abs)
            with open(p, "rb") as fh:
                return fh.read()
        except (KeyError, FileNotFoundError):
            return None


def load_defs(src: Source, warnings: list) -> dict:
    defs = {}
    for f in src.unit_files():
        text = src.read(f).decode("utf-8", "replace")
        try:
            table = parse_lua_return(text)
        except LuaError as e:
            warnings.append(f"{os.path.basename(f)}: cannot parse ({e})")
            continue
        for uid, t in table.items():
            if isinstance(t, dict):
                defs[uid] = t
    return defs


# --------------------------------------------------------------------------------------
# Pictures
# --------------------------------------------------------------------------------------
def make_pic(src: Source, t: dict, mode: str, size: int, url: str, warnings: list, uid: str):
    if mode == "none":
        return None
    pic = t.get("buildPic") or f"{uid}.png"
    if mode == "link":
        return f"{url.rstrip('/')}/{pic}"
    data = src.read(f"unitpics/{pic}")
    if data is None and t.get("iconType"):
        data = src.read(f"icons/{t['iconType']}.png")
    if data is None:
        warnings.append(f"{uid}: no picture found ({pic})")
        return None
    try:
        from PIL import Image  # optional
        im = Image.open(io.BytesIO(data)).convert("RGBA")
        im.thumbnail((size, size), Image.LANCZOS)
        buf = io.BytesIO()
        im.save(buf, "WEBP", quality=80, method=6)
        return "data:image/webp;base64," + base64.b64encode(buf.getvalue()).decode()
    except Exception:
        return "data:image/png;base64," + base64.b64encode(data).decode()


# --------------------------------------------------------------------------------------
# Model
# --------------------------------------------------------------------------------------
def build_faction(fid: str, tbl: dict, src: Source, args, meta: dict, warnings: list) -> dict:
    W = lambda msg: warnings.append(f"[{fid}] {msg}")  # noqa: E731
    units = {}
    for uid, t in tbl.items():
        cp = t.get("customParams") or {}
        kind = str(cp.get("kind", ""))
        desc = str(t.get("description", ""))
        role, _, text = desc.partition(" - ")
        if not text:
            role, text = "", desc
        flags = []
        if t.get("canFly"):
            flags.append(f"Flies at altitude {num(t.get('cruiseAlt'))}")
        if str(cp.get("programmable")) == "true":
            flags.append("Programmable (custom-unit template)")
        if str(cp.get("burrow")) == "1":
            flags.append("Burrows")
        if cp.get("vb_kami_dmg"):
            flags.append(f"Kamikaze {cp['vb_kami_dmg']} dmg / {cp.get('vb_kami_aoe', '?')} aoe")
        if cp.get("hear"):
            flags.append(f"Hearing {cp['hear']}")
        units[uid] = dict(
            id=uid, name=str(t.get("name", uid)), kind=kind,
            kindLabel=KIND_LABEL.get(kind, kind or "?"),
            cat=("commander" if kind == "com" else "lab" if kind in LAB_KINDS
                 else "structure" if kind in STRUCT_KINDS else "builder" if kind in ("con", "con2")
                 else "unit"),
            tier=num(cp.get("tier"), 1),
            m=num(t.get("metalCost")), e=num(t.get("energyCost")),
            hp=num(t.get("maxDamage")), bt=num(t.get("buildTime")),
            role=role.strip(), desc=text.strip(), flags=flags,
            pic=make_pic(src, t, args.pics, args.pic_size, args.pics_url, warnings, uid),
            _bo=[x for x in as_list(t.get("buildOptions")) if isinstance(x, str)],
            _cp=cp,
        )

    roots = [u for u in units.values() if u["kind"] == "com"]
    if len(roots) != 1:
        raise SystemExit(f"[{fid}] expected exactly 1 commander (kind=com), found {len(roots)}")
    root = roots[0]

    # lab upgrade chain ----------------------------------------------------------------
    upg_from = {}
    for u in units.values():
        to = u["_cp"].get("upgrade_to")
        if to:
            if to in units:
                upg_from[to] = u["id"]
            else:
                W(f"{u['id']}: upgrade_to '{to}' does not exist")
    first_of_kind = {}
    for u in units.values():
        first_of_kind.setdefault(u["kind"], u)

    def inherited(u):
        """Build options a builder merely repeats from its predecessor (not new unlocks)."""
        if u["id"] in upg_from:
            return set(units[upg_from[u["id"]]]["_bo"])
        if u["kind"] == "con2" and "con" in first_of_kind:
            return set(first_of_kind["con"]["_bo"])
        if u["kind"] == "con":
            return set(root["_bo"])
        return set()

    # edges ------------------------------------------------------------------------------
    edges, seen = [], set()

    def add(a, b, typ):
        if (a, b) not in seen and a != b:
            seen.add((a, b))
            edges.append([a, b, typ])

    built_by = defaultdict(list)
    for u in units.values():
        for x in u["_bo"]:
            if x not in units:
                W(f"{u['id']}: buildOptions references unknown unit '{x}'")
                continue
            built_by[x].append(u["id"])
    for u in sorted(units.values(), key=lambda z: (KIND_RANK.get(z["kind"], 99), z["id"])):
        inh = inherited(u)
        for x in u["_bo"]:
            if x in units and x not in inh:
                add(u["id"], x, "build")
        to = u["_cp"].get("upgrade_to")
        if to in units:
            add(u["id"], to, "upgrade")

    # depth (BFS from the commander) ------------------------------------------------------
    adj = defaultdict(list)
    for a, b, _ in edges:
        adj[a].append(b)
    depth, parent, dq = {root["id"]: 0}, {}, deque([root["id"]])
    while dq:
        a = dq.popleft()
        for b in adj[a]:
            if b not in depth:
                depth[b], parent[b] = depth[a] + 1, a
                dq.append(b)

    # column order: by parent's row, then by kind rank --------------------------------------
    idx = {root["id"]: 0}
    for d in range(1, max(depth.values()) + 1):
        col = sorted((x for x, dd in depth.items() if dd == d),
                     key=lambda x: (idx[parent[x]], KIND_RANK.get(units[x]["kind"], 99), units[x]["name"]))
        for i, x in enumerate(col):
            idx[x] = i

    # labs: what each tier unlocks + cumulative-cost sanity check ----------------------------
    labs, lab_total = [], {}
    for lab in sorted((u for u in units.values() if u["kind"] in LAB_KINDS), key=lambda z: z["tier"]):
        prev = units.get(upg_from.get(lab["id"], ""))
        new = [x for x in lab["_bo"] if x in units and (not prev or x not in prev["_bo"])]
        entry = dict(id=lab["id"], tier=lab["tier"], name=lab["name"], m=lab["m"], e=lab["e"],
                     unlocks=new, upg=None)
        if prev:
            pc = prev["_cp"]
            entry["upg"] = dict(m=num(pc.get("upgrade_metal")), e=num(pc.get("upgrade_energy")),
                                s=num(pc.get("upgrade_seconds")), frm=prev["id"])
            # real spend to reach this tier = base lab + every upgrade on the way
            entry["m"], entry["e"] = lab_total[prev["id"]][0] + entry["upg"]["m"], lab_total[prev["id"]][1] + entry["upg"]["e"]
            if entry["m"] != lab["m"] or entry["e"] != lab["e"]:
                W(f"{lab['id']}: listed cost {lab['m']}M/{lab['e']}E differs from {prev['id']} + upgrades "
                  f"({entry['m']}M/{entry['e']}E); the tree uses the latter as the real spend")
        lab_total[lab["id"]] = (entry["m"], entry["e"])
        for x in new:
            if units[x]["cat"] in ("unit", "builder") and units[x]["tier"] != lab["tier"]:
                W(f"{x}: tier {units[x]['tier']} but first offered by {lab['id']} (tier {lab['tier']})")
        labs.append(entry)
    lab_by_id = {l["id"]: l for l in labs}

    # assemble -----------------------------------------------------------------------------------
    out_units = []
    for uid, u in units.items():
        path, n = [], uid
        while n in parent:
            path.append(n)
            n = parent[n]
        path = [root["id"]] + path[::-1] if uid in depth else []
        pm = pe = 0
        for n in path[1:]:
            prev_id = upg_from.get(n)
            if prev_id and prev_id in path:
                # an upgraded lab is reached by paying the upgrade, not by building it again
                pc = units[prev_id]["_cp"]
                pm, pe = pm + num(pc.get("upgrade_metal")), pe + num(pc.get("upgrade_energy"))
            else:
                pm, pe = pm + units[n]["m"], pe + units[n]["e"]
        d = {k: v for k, v in u.items() if not k.startswith("_")}
        d.update(
            depth=depth.get(uid), order=idx.get(uid),
            builtBy=built_by.get(uid, []), path=path, pathM=pm, pathE=pe,
            upg=lab_by_id[uid]["upg"] if uid in lab_by_id else None,
        )
        if uid not in depth:
            W(f"{uid} ({u['name']}) is not reachable from the commander - listed as 'not in any build list'")
        out_units.append(d)

    m = {**{"name": fid.title(), "sense": "", "accent": "#c9b8ff"}, **meta.get(fid, {})}
    return dict(id=fid, name=m["name"], sense=m["sense"], accent=m["accent"], root=root["id"],
                units=sorted(out_units, key=lambda z: (z["depth"] is None, z["depth"] or 0, z["order"] or 0)),
                edges=edges, labs=labs, maxDepth=max(depth.values()))


def compile_model(args) -> dict:
    warnings: list = []
    src = Source(args.path)
    meta = dict(FACTION_META)
    if args.meta:
        with open(args.meta, encoding="utf-8") as fh:
            for k, v in json.load(fh).items():
                meta[k] = {**meta.get(k, {}), **v}
    defs = load_defs(src, warnings)
    by_fac = defaultdict(dict)
    for uid, t in defs.items():
        f = (t.get("customParams") or {}).get("faction")
        if f:
            by_fac[str(f)][uid] = t
        else:
            warnings.append(f"{uid}: no customParams.faction - skipped")
    order = {k: i for i, k in enumerate(FACTION_META)}
    factions = [build_faction(f, by_fac[f], src, args, meta, warnings)
                for f in sorted(by_fac, key=lambda k: (order.get(k, 99), k))]
    return dict(title=args.title, release=args.release or "", kindLabels=KIND_LABEL,
                factions=factions, warnings=warnings)


# --------------------------------------------------------------------------------------
# Text output
# --------------------------------------------------------------------------------------
def print_text(model):
    for F in model["factions"]:
        U = {u["id"]: u for u in F["units"]}
        kids = defaultdict(list)
        for u in F["units"]:
            if u["depth"]:
                kids[u["path"][-2]].append(u["id"])
        print(f"\n== {F['name']} ({F['id']}) ==")

        def walk(uid, ind):
            u = U[uid]
            up = f"  [upgrade +{u['upg']['m']}M +{u['upg']['e']}E, {u['upg']['s']}s]" if u["upg"] else ""
            print(f"{'  ' * ind}D{u['depth']} T{u['tier']} {u['name']} ({u['kindLabel']}) "
                  f"{u['m']}M/{u['e']}E{up}")
            for k in kids[uid]:
                walk(k, ind + 1)
        walk(F["root"], 0)
        for u in F["units"]:
            if u["depth"] is None:
                print(f"  (not in any build list) {u['name']} ({u['kindLabel']})")


# --------------------------------------------------------------------------------------
# HTML template (scoped under .vbt so it can be pasted into any page)
# --------------------------------------------------------------------------------------
CSS = r"""
.vbt{--bg:#0e0b16;--pn:#171325;--pn2:#1f1a30;--ln:#352d4d;--ed:#4a4066;--tx:#eeeaf8;--mu:#a29bbb;
 --t1:#7a7396;--t2:#f2b84b;--t3:#ff5fa2;--acc:#c9b8ff;
 font:14px/1.4 system-ui,-apple-system,"Segoe UI",Roboto,sans-serif;color:var(--tx);background:var(--bg);
 border:1px solid var(--ln);border-radius:14px;padding:16px;max-width:100%;box-sizing:border-box}
@media (prefers-color-scheme:light){.vbt:not([data-theme="dark"]){--bg:#f7f5fc;--pn:#ffffff;--pn2:#f1edf9;
 --ln:#d8d1e8;--ed:#b9b0d0;--tx:#1d1830;--mu:#665f82;--t1:#9b94b4;--t2:#c07f00;--t3:#d4337f}}
.vbt[data-theme="light"]{--bg:#f7f5fc;--pn:#ffffff;--pn2:#f1edf9;--ln:#d8d1e8;--ed:#b9b0d0;--tx:#1d1830;
 --mu:#665f82;--t1:#9b94b4;--t2:#c07f00;--t3:#d4337f}
.vbt *{box-sizing:border-box}
.vbt button{font:inherit;color:inherit;cursor:pointer}
.vbt-head{display:flex;flex-wrap:wrap;align-items:baseline;gap:4px 12px;margin-bottom:10px}
.vbt-title{margin:0;font-size:18px;letter-spacing:.02em}
.vbt-rel{font-size:12px;color:var(--mu)}
.vbt-tabs{display:flex;flex-wrap:wrap;gap:6px;margin-bottom:12px}
.vbt-tab{background:var(--pn);border:1px solid var(--ln);border-bottom:3px solid var(--ln);border-radius:8px;
 padding:6px 12px;text-align:left;line-height:1.2}
.vbt-tab small{display:block;color:var(--mu);font-size:11px}
.vbt-tab[aria-selected="true"]{border-bottom-color:var(--acc);background:var(--pn2)}
.vbt-labs{display:grid;grid-template-columns:repeat(auto-fit,minmax(230px,1fr));gap:10px;margin-bottom:12px}
.vbt-lab{background:var(--pn);border:1px solid var(--ln);border-top:3px solid var(--t1);border-radius:10px;padding:10px}
.vbt-lab.t2{border-top-color:var(--t2)}.vbt-lab.t3{border-top-color:var(--t3)}
.vbt-lab h4{margin:0 0 2px;font-size:13px;display:flex;justify-content:space-between;gap:8px;align-items:baseline}
.vbt-lab h4 button{background:none;border:1px solid var(--ln);border-radius:6px;font-size:11px;padding:1px 7px;color:var(--mu)}
.vbt-lab .cost{font-size:12px;color:var(--mu);margin-bottom:6px}
.vbt-chips{display:flex;flex-wrap:wrap;gap:4px}
.vbt-chip{background:var(--pn2);border:1px solid var(--ln);border-radius:999px;padding:1px 8px;font-size:12px}
button.vbt-chip:hover{border-color:var(--acc)}
.vbt-ctl{display:flex;flex-wrap:wrap;align-items:center;gap:8px 14px;margin-bottom:10px;font-size:13px;color:var(--mu)}
.vbt-seg{display:inline-flex;border:1px solid var(--ln);border-radius:8px;overflow:hidden}
.vbt-seg button{background:var(--pn);border:0;border-right:1px solid var(--ln);padding:3px 10px;font-size:12px}
.vbt-seg button:last-child{border-right:0}
.vbt-seg button[aria-pressed="true"]{background:var(--acc);color:#14101f;font-weight:600}
.vbt-ctl label{display:inline-flex;gap:6px;align-items:center;cursor:pointer}
.vbt-scroll{overflow-x:auto;border:1px solid var(--ln);border-radius:10px;background:var(--pn)}
.vbt-canvas{position:relative}
.vbt-svg{position:absolute;inset:0;pointer-events:none}
.vbt-edge{fill:none;stroke:var(--ed);stroke-width:1.5;transition:opacity .15s}
.vbt-edge.up{stroke:var(--acc);stroke-width:2;stroke-dasharray:6 4}
.vbt-edge.on{stroke:var(--acc);stroke-width:2.4}
.vbt-edge.dim{opacity:.1}
.vbt-colh{position:absolute;top:9px;font-size:11px;color:var(--mu);text-transform:uppercase;letter-spacing:.09em}
.vbt-node{position:absolute;display:flex;align-items:center;gap:8px;padding:0 8px 0 7px;text-align:left;
 background:var(--pn2);border:1px solid var(--ln);border-left:4px solid var(--t1);border-radius:9px;
 transition:opacity .15s,transform .1s}
.vbt-node:hover{border-color:var(--acc);transform:translateY(-1px)}
.vbt-node:focus-visible{outline:2px solid var(--acc);outline-offset:2px}
.vbt-node.t2{border-left-color:var(--t2)}.vbt-node.t3{border-left-color:var(--t3)}
.vbt-node.lab{border-color:var(--acc);border-left-width:4px}
.vbt-node.commander{background:var(--acc);color:#14101f}
.vbt-node.commander .vbt-sub{color:#3c3358}
.vbt-node.sel{outline:2px solid var(--acc);outline-offset:1px}
.vbt-node.dim{opacity:.22}
.vbt-pic{flex:none;width:42px;height:42px;border-radius:50%;background:#0006;object-fit:cover}
.vbt-node.structure .vbt-pic{border-radius:6px}
.vbt-ph{display:flex;align-items:center;justify-content:center;font-weight:700;background:var(--ln)}
.vbt-txt{min-width:0;display:flex;flex-direction:column}
.vbt-nm{font-weight:600;font-size:13px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.vbt-sub{font-size:11px;color:var(--mu);white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.vbt-tg{position:absolute;top:3px;right:6px;font-size:9px;font-weight:700;color:var(--t1)}
.vbt-node.t2 .vbt-tg{color:var(--t2)}.vbt-node.t3 .vbt-tg{color:var(--t3)}
.vbt-legend{display:flex;flex-wrap:wrap;gap:6px 16px;margin:10px 0;font-size:12px;color:var(--mu)}
.vbt-legend i{display:inline-block;width:12px;height:12px;border-radius:3px;margin-right:5px;vertical-align:-2px}
.vbt-orph{font-size:12px;color:var(--mu);margin:8px 0}
.vbt-detail{background:var(--pn);border:1px solid var(--ln);border-radius:10px;padding:12px;min-height:56px}
.vbt-hint{margin:0;color:var(--mu)}
.vbt-d{display:grid;grid-template-columns:72px 1fr;gap:4px 14px}
.vbt-d .vbt-pic{width:72px;height:72px}
.vbt-d h3{margin:0;font-size:16px}
.vbt-d p{margin:2px 0 8px;color:var(--mu)}
.vbt-stats{display:flex;flex-wrap:wrap;gap:6px 18px;margin:6px 0}
.vbt-stats b{display:block;font-size:11px;color:var(--mu);font-weight:500;text-transform:uppercase;letter-spacing:.06em}
.vbt-row{margin:6px 0;font-size:12px;color:var(--mu)}
.vbt-row .vbt-chips{margin-top:3px}
.vbt-warn{margin-top:10px;font-size:11px;color:var(--mu)}
@media (max-width:560px){.vbt{padding:10px}.vbt-d{grid-template-columns:1fr}}
"""

JS = r"""
(function(){
'use strict';
var dataEl=document.getElementById('vbt-data'), host=document.getElementById('vbt');
if(!dataEl||!host) return;
var D=JSON.parse(dataEl.textContent);
var NW=196, NH=64, GX=50, GY=8, PADX=14, PADT=34, PADB=16;
var st={fac:null, hl:0, structs:true, sel:null};
D.factions.forEach(function(F){
  F.map={}; F.par={}; F.kid={};
  F.units.forEach(function(u){F.map[u.id]=u});
  F.edges.forEach(function(e){(F.kid[e[0]]=F.kid[e[0]]||[]).push([e[1],e[2]]);(F.par[e[1]]=F.par[e[1]]||[]).push(e[0]);});
});
var want=host.getAttribute('data-faction');
st.fac=(D.factions.filter(function(f){return f.id===want})[0]||D.factions[0]).id;
if(host.getAttribute('data-theme')) host.setAttribute('data-theme',host.getAttribute('data-theme'));

function esc(s){return String(s).replace(/[&<>"']/g,function(c){return {'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]})}
function full(n){return n.toLocaleString('en-US')}
function F(){return D.factions.filter(function(f){return f.id===st.fac})[0]}
function q(s,el){return (el||host).querySelector(s)}
function anc(f,id,acc){acc=acc||{};(f.par[id]||[]).forEach(function(p){if(!acc[p]){acc[p]=1;anc(f,p,acc)}});return acc}
function dsc(f,id,acc){acc=acc||{};(f.kid[id]||[]).forEach(function(k){if(!acc[k[0]]){acc[k[0]]=1;dsc(f,k[0],acc)}});return acc}
function pic(u,cls){return u.pic?'<img class="vbt-pic '+(cls||'')+'" alt="" src="'+u.pic+'">':'<span class="vbt-pic vbt-ph">'+esc(u.name.charAt(0))+'</span>'}
function chip(f,id){var u=f.map[id];return '<button class="vbt-chip" data-go="'+id+'">'+esc(u.name)+'</button>'}

host.innerHTML=
 '<div class="vbt-head"><h2 class="vbt-title">'+esc(D.title)+'</h2>'+(D.release?'<span class="vbt-rel">release '+esc(D.release)+'</span>':'')+'</div>'+
 '<div class="vbt-tabs" role="tablist"></div><div class="vbt-labs"></div>'+
 '<div class="vbt-ctl"><span>Highlight</span><span class="vbt-seg" id="vbt-hl"></span>'+
 '<label><input type="checkbox" id="vbt-st" checked> Base structures</label></div>'+
 '<div class="vbt-scroll"><div class="vbt-canvas"><svg class="vbt-svg"></svg></div></div>'+
 '<div class="vbt-legend"><span><i style="background:var(--t1)"></i>Tier 1</span><span><i style="background:var(--t2)"></i>Tier 2 (Lab T2)</span>'+
 '<span><i style="background:var(--t3)"></i>Tier 3 (Lab T3)</span><span>Dashed line = lab upgrade</span><span>Round = unit · square = structure</span>'+
 '<span>Costs: metal / energy</span></div><div class="vbt-orph"></div><div class="vbt-detail"></div>';

var tabs=q('.vbt-tabs');
tabs.innerHTML=D.factions.map(function(f){return '<button class="vbt-tab" role="tab" data-f="'+f.id+'" style="--acc:'+f.accent+'">'+esc(f.name)+(f.sense?'<small>'+esc(f.sense)+'</small>':'')+'</button>'}).join('');
q('#vbt-hl').innerHTML=[[0,'All'],[1,'Tier 1'],[2,'Tier 2'],[3,'Tier 3']].map(function(x){return '<button data-hl="'+x[0]+'">'+x[1]+'</button>'}).join('');

host.addEventListener('click',function(ev){
  var t=ev.target.closest('[data-f],[data-hl],[data-go],[data-id],[data-hlt]'); if(!t||!host.contains(t)) return;
  if(t.dataset.f){st.fac=t.dataset.f;st.sel=null;st.hl=0;draw();return}
  if(t.dataset.hl!==undefined){st.hl=+t.dataset.hl;st.sel=null;draw();return}
  if(t.dataset.hlt){st.hl=st.hl===+t.dataset.hlt?0:+t.dataset.hlt;st.sel=null;draw();return}
  var id=t.dataset.go||t.dataset.id, u=F().map[id];
  if(t.dataset.go&&u.cat==='structure') q('#vbt-st').checked=st.structs=true;
  st.sel=st.sel===id&&t.dataset.id?null:id; st.hl=0; draw();
  if(t.dataset.go){var el=host.querySelector('.vbt-node[data-id="'+id+'"]'); if(el&&el.scrollIntoView) el.scrollIntoView({inline:'center',block:'nearest'});}
});
q('#vbt-st').addEventListener('change',function(e){st.structs=e.target.checked;draw()});
document.addEventListener('keydown',function(e){if(e.key==='Escape'&&st.sel&&host.contains(document.activeElement||host)){st.sel=null;draw()}});

function layout(f){
  var vis=f.units.filter(function(u){return u.depth!==null&&(st.structs||u.cat!=='structure')});
  var cols={}; vis.forEach(function(u){(cols[u.depth]=cols[u.depth]||[]).push(u)});
  var ds=Object.keys(cols).map(Number).sort(function(a,b){return a-b}), pos={}, step=NH+GY, maxY=0;
  ds.forEach(function(d,ci){
    var list=cols[d].sort(function(a,b){return a.order-b.order}), x=PADX+ci*(NW+GX);
    var w=list.map(function(u){var ps=(f.par[u.id]||[]).filter(function(p){return pos[p]});
      return ps.length?ps.reduce(function(s,p){return s+pos[p].y},0)/ps.length:null});
    var ys=[],prev=-1e9;
    list.forEach(function(u,i){var v=w[i]; if(v===null) v=i?ys[i-1]+step:0; var y=Math.max(v,prev+step); ys.push(y); prev=y});
    var ws=[],yy=[]; w.forEach(function(v,i){if(v!==null){ws.push(v);yy.push(ys[i])}});
    var sh=ws.length?(ws.reduce(function(a,b){return a+b},0)-yy.reduce(function(a,b){return a+b},0))/ws.length:0;
    list.forEach(function(u,i){pos[u.id]={x:x,y:ys[i]+sh}});
  });
  var minY=Infinity; Object.keys(pos).forEach(function(k){minY=Math.min(minY,pos[k].y)});
  Object.keys(pos).forEach(function(k){pos[k].y+=PADT-minY;maxY=Math.max(maxY,pos[k].y)});
  return {pos:pos,ds:ds,vis:vis,w:PADX*2+ds.length*NW+Math.max(0,ds.length-1)*GX,h:maxY+NH+PADB};
}

function draw(){
  var f=F(), L=layout(f), canvas=q('.vbt-canvas'), svg=q('.vbt-svg');
  host.style.setProperty('--acc',f.accent);
  Array.prototype.forEach.call(tabs.children,function(b){b.setAttribute('aria-selected',b.dataset.f===st.fac)});
  Array.prototype.forEach.call(q('#vbt-hl').children,function(b){b.setAttribute('aria-pressed',+b.dataset.hl===st.hl)});
  // lab strip
  q('.vbt-labs').innerHTML=f.labs.map(function(l){
    var c=l.upg?'Upgrade +'+full(l.upg.m)+' M · +'+full(l.upg.e)+' E · '+l.upg.s+' s':'Build '+full(l.m)+' M · '+full(l.e)+' E';
    var tot=l.upg?'<br>Total '+full(l.m)+' M · '+full(l.e)+' E':'';
    return '<div class="vbt-lab t'+l.tier+'"><h4><span>Lab T'+l.tier+' · '+esc(l.name)+'</span><button data-hlt="'+l.tier+'">'+(st.hl===l.tier?'clear':'highlight')+'</button></h4>'+
      '<div class="cost">'+c+tot+'</div><div class="vbt-chips">'+(l.unlocks.length?l.unlocks.map(function(id){return chip(f,id)}).join(''):'<span class="vbt-chip">starting lab</span>')+'</div></div>';
  }).join('');
  // canvas
  canvas.style.width=L.w+'px'; canvas.style.height=L.h+'px';
  svg.setAttribute('width',L.w); svg.setAttribute('height',L.h); svg.setAttribute('viewBox','0 0 '+L.w+' '+L.h);
  var html='';
  L.ds.forEach(function(d,ci){html+='<div class="vbt-colh" style="left:'+(PADX+ci*(NW+GX))+'px">Depth '+d+'</div>'});
  L.vis.forEach(function(u){
    var p=L.pos[u.id], cost=u.upg?'↑ +'+full(u.upg.m)+' M +'+full(u.upg.e)+' E':full(u.m)+' M · '+full(u.e)+' E';
    html+='<button class="vbt-node t'+u.tier+' '+u.cat+'" data-id="'+u.id+'" style="left:'+p.x+'px;top:'+p.y+'px;width:'+NW+'px;height:'+NH+'px" '+
      'title="'+esc(u.name+' — '+u.kindLabel+' · '+u.m+' M / '+u.e+' E · '+u.hp+' HP')+'">'+pic(u)+
      '<span class="vbt-txt"><span class="vbt-nm">'+esc(u.name)+'</span><span class="vbt-sub">'+esc(u.kindLabel)+'</span><span class="vbt-sub">'+esc(cost)+'</span></span>'+
      (u.cat==='commander'?'':'<span class="vbt-tg">T'+u.tier+'</span>')+'</button>';
  });
  Array.prototype.slice.call(canvas.children).forEach(function(c){if(c!==svg)canvas.removeChild(c)});
  canvas.insertAdjacentHTML('beforeend',html);
  var paths='';
  f.edges.forEach(function(e){
    var a=L.pos[e[0]],b=L.pos[e[1]]; if(!a||!b) return;
    var x1=a.x+NW,y1=a.y+NH/2,x2=b.x,y2=b.y+NH/2,dx=Math.max(24,(x2-x1)/2);
    paths+='<path class="vbt-edge '+(e[2]==='upgrade'?'up':'')+'" data-a="'+e[0]+'" data-b="'+e[1]+'" d="M'+x1+','+y1+' C'+(x1+dx)+','+y1+' '+(x2-dx)+','+y2+' '+x2+','+y2+'"/>';
  });
  svg.innerHTML=paths;
  var orph=f.units.filter(function(u){return u.depth===null});
  q('.vbt-orph').innerHTML=orph.length?'Not in any build list (e.g. programmable templates): '+orph.map(function(u){return '<span class="vbt-chip">'+esc(u.name)+' · '+esc(u.kindLabel)+'</span>'}).join(' '):'';
  paint(); detail();
}

function paint(){
  var f=F(), on=null;
  if(st.sel&&f.map[st.sel]){on=anc(f,st.sel);Object.assign(on,dsc(f,st.sel));on[st.sel]=1}
  else if(st.hl){on={};f.units.forEach(function(u){if(u.depth!==null&&u.tier===st.hl){on[u.id]=1;Object.assign(on,anc(f,u.id))}})}
  Array.prototype.forEach.call(host.querySelectorAll('.vbt-node'),function(el){
    var id=el.dataset.id; el.classList.toggle('dim',!!on&&!on[id]); el.classList.toggle('sel',id===st.sel); el.setAttribute('aria-pressed',id===st.sel);
  });
  Array.prototype.forEach.call(host.querySelectorAll('.vbt-edge'),function(p){
    var lit=on&&on[p.dataset.a]&&on[p.dataset.b]; p.classList.toggle('dim',!!on&&!lit); p.classList.toggle('on',!!lit&&!!st.sel);
  });
}

function detail(){
  var f=F(), el=q('.vbt-detail');
  if(!st.sel||!f.map[st.sel]){el.innerHTML='<p class="vbt-hint">Select any unit or structure to see what unlocks it, what it costs to reach, and everything it leads to.</p>';return}
  var u=f.map[st.sel], kids=(f.kid[u.id]||[]).map(function(k){return k[0]});
  var up=u.upg?'<div><b>Upgrade cost</b>+'+full(u.upg.m)+' M · +'+full(u.upg.e)+' E · '+u.upg.s+' s</div>':'';
  el.innerHTML='<div class="vbt-d">'+pic(u)+'<div><h3>'+esc(u.name)+' <span class="vbt-chip">'+esc(u.kindLabel)+'</span> <span class="vbt-chip">Tier '+u.tier+'</span></h3>'+
   '<p>'+esc(u.desc||'')+'</p>'+
   '<div class="vbt-stats"><div><b>Metal</b>'+full(u.m)+'</div><div><b>Energy</b>'+full(u.e)+'</div><div><b>Health</b>'+full(u.hp)+'</div><div><b>Build time</b>'+full(u.bt)+'</div>'+
   (u.depth!==null?'<div><b>Depth</b>'+u.depth+'</div><div><b>Path cost</b>'+full(u.pathM)+' M · '+full(u.pathE)+' E</div>':'')+up+'</div>'+
   (u.flags.length?'<div class="vbt-row">'+u.flags.map(function(x){return '<span class="vbt-chip">'+esc(x)+'</span>'}).join(' ')+'</div>':'')+
   (u.path.length>1?'<div class="vbt-row">Unlock path<div class="vbt-chips">'+u.path.map(function(id){return chip(f,id)}).join(' → ')+'</div></div>':'')+
   (u.builtBy.length?'<div class="vbt-row">Built by<div class="vbt-chips">'+u.builtBy.map(function(id){return chip(f,id)}).join('')+'</div></div>':'')+
   (kids.length?'<div class="vbt-row">Leads to<div class="vbt-chips">'+kids.map(function(id){return chip(f,id)}).join('')+'</div></div>':'')+
   '<div class="vbt-row" style="margin-bottom:0">Path cost = labs / builders on the shortest unlock path (upgrades counted once) + this unit.</div></div></div>';
}
draw();
})();
"""

FRAGMENT = """<div class="vbt" id="vbt"__ATTRS__></div>
<style>__CSS__</style>
<script type="application/json" id="vbt-data">__DATA__</script>
<script>__JS__</script>
"""

PAGE = """<!doctype html>
<html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>__TITLE__</title>
<style>html,body{margin:0;background:#0e0b16}body{padding:10px}
@media (prefers-color-scheme:light){html,body{background:#f7f5fc}}</style>
</head><body>
__FRAGMENT__
</body></html>
"""


def render_html(model: dict, fragment: bool, faction: str = "", theme: str = "") -> str:
    data = json.dumps(model, ensure_ascii=False, separators=(",", ":"))
    data = data.replace("</", "<\\/").replace("\u2028", "\\u2028").replace("\u2029", "\\u2029")
    attrs = (f' data-faction="{faction}"' if faction else "") + (f' data-theme="{theme}"' if theme else "")
    frag = (FRAGMENT.replace("__ATTRS__", attrs).replace("__CSS__", CSS)
            .replace("__DATA__", data).replace("__JS__", JS))
    return frag if fragment else PAGE.replace("__TITLE__", model["title"]).replace("__FRAGMENT__", frag)


# --------------------------------------------------------------------------------------
def main(argv=None):
    ap = argparse.ArgumentParser(description="Compile Voidborn unit defs into an embeddable depth tree.")
    ap.add_argument("path", help="game folder (containing units/) or a .zip of it")
    ap.add_argument("-o", "--out", default="voidborn_tree.html", help="output HTML (default: %(default)s)")
    ap.add_argument("--json", help="also write the compiled tree as JSON")
    ap.add_argument("--fragment", action="store_true", help="emit a paste-able fragment instead of a full page")
    ap.add_argument("--pics", choices=["inline", "link", "none"], default="inline",
                    help="inline = embed thumbnails (default), link = reference <pics-url>/<file>, none")
    ap.add_argument("--pic-size", type=int, default=80, help="thumbnail size in px for inline pics")
    ap.add_argument("--pics-url", default="unitpics", help="base URL for --pics link")
    ap.add_argument("--release", default="", help="release label shown in the header, e.g. 0.31")
    ap.add_argument("--title", default="Voidborn build tree")
    ap.add_argument("--meta", help="JSON file overriding faction name/sense/accent")
    ap.add_argument("--faction", default="", help="faction tab shown first (id, e.g. maw)")
    ap.add_argument("--theme", choices=["", "dark", "light"], default="", help="force a theme (default: follow OS)")
    ap.add_argument("--text", action="store_true", help="print an ASCII tree to stdout")
    ap.add_argument("--strict", action="store_true", help="exit with status 1 if there are warnings")
    args = ap.parse_args(argv)

    model = compile_model(args)
    if args.text:
        print_text(model)
    with open(args.out, "w", encoding="utf-8") as fh:
        fh.write(render_html(model, args.fragment, args.faction, args.theme))
    if args.json:
        slim = json.loads(json.dumps(model))
        for F in slim["factions"]:
            for u in F["units"]:
                u.pop("pic", None)
        with open(args.json, "w", encoding="utf-8") as fh:
            json.dump(slim, fh, ensure_ascii=False, indent=1)
    n_units = sum(len(F["units"]) for F in model["factions"])
    print(f"{len(model['factions'])} factions, {n_units} units -> {args.out} "
          f"({os.path.getsize(args.out) / 1024:.0f} KB)", file=sys.stderr)
    for w in model["warnings"]:
        print("warning:", w, file=sys.stderr)
    return 1 if (args.strict and model["warnings"]) else 0


if __name__ == "__main__":
    sys.exit(main())
