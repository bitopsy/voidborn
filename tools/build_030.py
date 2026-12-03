#!/usr/bin/env python3
"""Voidborn 0.30 - T2 constructors, T2 defences and jammers for all five factions.

Run on an extracted 0.29 tree (ROOT).  Idempotent: it overwrites what it generates.
"""
import os, re, shutil, sys
sys.path.insert(0, os.path.dirname(__file__))

ROOT = "/home/claude/vb"


def P(*a):
    return os.path.join(ROOT, *a)


def rd(p):
    return open(P(p), encoding="utf-8").read()


def wr(p, t):
    os.makedirs(os.path.dirname(P(p)), exist_ok=True)
    open(P(p), "w", encoding="utf-8", newline="\n").write(t)


def setf(text, key, value, required=True):
    """replace the first top-level (2-tab) field  `key = ...,`  keeping a trailing comment out"""
    pat = re.compile(r"^(\t{1,2})" + re.escape(key) + r"\s*=\s*[^\n]*?,[ \t]*(--[^\n]*)?$", re.M)
    if not pat.search(text):
        if required:
            raise SystemExit("field %s not found" % key)
        return text
    v = '"%s"' % value if isinstance(value, str) else repr(value)
    return pat.sub(lambda m: "%s%s = %s," % (m.group(1), key, v), text, count=1)


def addf(text, after_key, line):
    """insert `line` (a full field line, no tabs) right after the field `after_key`"""
    pat = re.compile(r"^(\t\t" + re.escape(after_key) + r"\s*=\s*[^\n]*,[^\n]*)$", re.M)
    if not pat.search(text):
        raise SystemExit("anchor %s not found" % after_key)
    return pat.sub(lambda m: m.group(1) + "\n\t\t" + line, text, count=1)



def set_cp(text, key, value):
    """set a customParams entry (3-tab fields): replace it if present, else add it after `tier`"""
    pat = re.compile(r'^(\t\t\t)' + re.escape(key) + r' = "[^"]*",', re.M)
    if pat.search(text):
        return pat.sub(lambda m: '%s%s = "%s",' % (m.group(1), key, value), text, count=1)
    return text.replace('tier = "2",', 'tier = "2",\n\t\t\t%s = "%s",' % (key, value), 1)

def header(text, comment):
    return re.sub(r"^-- Voidborn:[^\n]*", "-- Voidborn: " + comment, text, count=1)


def rename_key(text, old, new):
    text = re.sub(r"^\t" + old + r" = \{", "\t" + new + " = {", text, count=1, flags=re.M)
    return text


# ---------------------------------------------------------------------------------------------
# the roster
# ---------------------------------------------------------------------------------------------
#  con2   = T2 constructor            (kind "con2",   tier 2)  built by the T2 (and T3) lab
#  def3   = T2 defence                (kind "def3",   tier 2)  built by the T2 constructor
#  jammer = radar jammer              (kind "jammer", tier 2)  built by the T2 constructor
FACTIONS = {
    "ch": dict(
        faction="choir", t1con="ch_seer", sup="ch_lachryma", def2="ch_pillar", radar="ch_watcher",
        lab2="ch_womb2", lab3="ch_womb3", sel="vb_select_choir", ok="vb_ok_choir", ssel="vb_select_struct_choir",
        con2=dict(id="ch_lens", name="Lens", scale=1.30,
                  desc="T2 Constructor - a haloed lens that focuses light into structures; the longest reach of any builder. Builds T2 defences and jammers",
                  hp=1500, m=320, e=1280, bt=2880, speed=2.5, sight=640, wt=150, bd=270, rep=150, rec=115, mass=520, heal=(0, 0)),
        def3=dict(id="ch_fovea", name="Fovea", scale=1.30, weapon="ch_fovea_w1", trigger=1000,
                  desc="T2 Defence - sniper tower: one colossal beam every 5.5 s, the longest reach of any defence. Slow to turn on a swarm, deadly to heavies",
                  hp=6500, m=900, e=5400, bt=15800, sight=1150, extra={}),
        jam=dict(id="ch_cataract", name="Cataract", scale=1.15,
                 desc="Jammer - a clouded lens that blinds enemy radar over a very wide area; fragile and power hungry",
                 hp=700, m=150, e=1250, bt=4200, sight=420, radius=800, upkeep=45, heal=0, extra={}),
    ),
    "mw": dict(
        faction="maw", t1con="mw_weaver", sup="mw_midwife", def2="mw_bastion", radar="mw_sensor",
        lab2="mw_hive2", lab3="mw_hive3", sel="vb_select_maw", ok="vb_ok_maw", ssel="vb_select_struct_maw",
        con2=dict(id="mw_loom", name="Loom", scale=1.30,
                  desc="T2 Constructor - a brood-weaver that spins structures from silk; tough and slowly regenerates. Builds T2 defences and jammers",
                  hp=1900, m=310, e=1240, bt=2790, speed=2.3, sight=480, wt=150, bd=230, rep=150, rec=115, mass=540, heal=(3, 6)),
        def3=dict(id="mw_gullet", name="Gullet", scale=1.30, weapon="mw_gullet_w1", trigger=700,
                  desc="T2 Defence - a gaping maw that swallows swarms: eight homing spore barbs every 3.2 s. The answer to raiders, fliers and blobs",
                  hp=9500, m=880, e=5200, bt=15500, sight=820, extra={}),
        jam=dict(id="mw_mucosa", name="Mucosa", scale=1.15,
                 desc="Jammer - a thick membrane that smothers enemy radar; the toughest regenerating jammer, with a small radius",
                 hp=1800, m=130, e=1000, bt=3800, sight=360, radius=560, upkeep=30, heal=4, extra={}),
    ),
    "ty": dict(
        faction="tympan", t1con="ty_tuner", sup="ty_siren", def2="ty_gong", radar="ty_pinnamast",
        lab2="ty_echo2", lab3="ty_echo3", sel="vb_select_tympan", ok="vb_ok_tympan", ssel="vb_select_struct_tympan",
        con2=dict(id="ty_conductor", name="Conductor", scale=1.30,
                  desc="T2 Constructor - a baton-wielding orchestrator; it hears cloaked things nearby. Builds T2 defences and jammers",
                  hp=1450, m=330, e=1320, bt=2970, speed=2.5, sight=540, wt=150, bd=240, rep=150, rec=115, mass=500, heal=(0, 0),
                  extra={"hear": "300"}),
        def3=dict(id="ty_resonator", name="Resonator", scale=1.30, weapon="ty_resonator_w1", trigger=850,
                  desc="T2 Defence - a ringing tower: weak alone, but every other Tympan unit hitting the same target makes it louder (up to +48%). It hears cloaked things within 500",
                  hp=8000, m=900, e=5300, bt=15800, sight=900, extra={"hear": "500"}),
        jam=dict(id="ty_earplug", name="Earplug", scale=1.15,
                 desc="Jammer - a waxy plug that deafens enemy radar; it also hears cloaked things within 450",
                 hp=1000, m=140, e=1100, bt=4000, sight=400, radius=650, upkeep=38, heal=0, extra={"hear": "450"}),
    ),
    "mi": dict(
        faction="miasma", t1con="mi_pollinator", sup="mi_perfumer", def2="mi_stench", radar="mi_scentstalk",
        lab2="mi_nostril2", lab3="mi_nostril3", sel="vb_select_miasma", ok="vb_ok_miasma", ssel="vb_select_struct_miasma",
        con2=dict(id="mi_cultivar", name="Cultivar", scale=1.30,
                  desc="T2 Constructor - a grafting gardener that cross-breeds structures; slowly regenerates. Builds T2 defences and jammers",
                  hp=1600, m=320, e=1280, bt=2880, speed=2.4, sight=520, wt=150, bd=235, rep=150, rec=115, mass=520, heal=(2, 4)),
        def3=dict(id="mi_pitcher", name="Pitcher", scale=1.30, weapon="mi_pitcher_w1", trigger=680,
                  desc="T2 Defence - a carnivorous pitcher that lobs four snaking poison pods per volley; stacking poison melts heavies and scents them through the fog",
                  hp=9500, m=880, e=5200, bt=15500, sight=800, extra={}),
        jam=dict(id="mi_anosmia", name="Anosmia", scale=1.15,
                 desc="Jammer - a blanket of numbing spores that makes enemy radar lose the scent; a balanced radius, hardy",
                 hp=1100, m=140, e=1100, bt=4000, sight=400, radius=680, upkeep=35, heal=2, extra={}),
    ),
    "ha": dict(
        faction="haptic", t1con="ha_palp", sup="ha_kneader", def2="ha_slam", radar="ha_vibrissa",
        lab2="ha_palm2", lab3="ha_palm3", sel="vb_select_haptic", ok="vb_ok_haptic", ssel="vb_select_struct_haptic",
        con2=dict(id="ha_thumb", name="Thumb", scale=1.30,
                  desc="T2 Constructor - the opposable thumb: the fastest builder of all, with the shortest reach. Builds T2 defences and jammers",
                  hp=1800, m=320, e=1280, bt=2880, speed=2.4, sight=360, wt=165, bd=200, rep=165, rec=130, mass=540, heal=(4, 8)),
        def3=dict(id="ha_vise", name="Vise", scale=1.30, weapon="ha_vise_w1", trigger=380,
                  desc="T2 Defence - a clamping arc tower: short reach, but point-blank it hits +75% harder and its lightning branches to three more enemies",
                  hp=11500, m=860, e=5100, bt=15200, sight=540, extra={}),
        jam=dict(id="ha_callus", name="Callus", scale=1.15,
                 desc="Jammer - a thick numb pad that dulls enemy radar; the sturdiest jammer, with the smallest radius",
                 hp=2000, m=120, e=950, bt=3600, sight=300, radius=520, upkeep=28, heal=3, extra={}),
    ),
}

NEW_UNITS = []     # (faction prefix, role, id)


# ---------------------------------------------------------------------------------------------
# weapons of the five T2 defences  (cloned from the faction's heavy-defence weapon so the effects,
# sounds and textures match; the numbers are new)
# ---------------------------------------------------------------------------------------------
def find_weapon(name):
    for f in sorted(os.listdir(P("weapons"))):
        s = rd("weapons/" + f)
        m = re.search(r"\n\t" + name + r"\s*=\s*\{.*?\n\t\},?\n", s, re.S)
        if m:
            return m.group(0).strip()
    raise SystemExit("weapon %s not found" % name)


def wset(block, key, value):
    """replace  key = ...,  at the weapon's top level (2 tabs); add it if missing"""
    v = '"%s"' % value if isinstance(value, str) else repr(value)
    pat = re.compile(r"^(\t\t)" + re.escape(key) + r"\s*=\s*[^\n{]*,\s*$", re.M)
    if pat.search(block):
        return pat.sub(lambda m: "%s%s = %s," % (m.group(1), key, v), block, count=1)
    return re.sub(r"(\n\t\tname = [^\n]*\n)", lambda m: m.group(1) + "\t\t%s = %s,\n" % (key, v), block, count=1)


def wdamage(block, dmg):
    return re.sub(r"(damage = \{\s*default = )[\d.]+", lambda m: m.group(1) + str(dmg), block, count=1)


def wparam(block, key, value):
    pat = re.compile(r"(\t\t\t" + key + r" = )\"[^\"]*\"")
    if pat.search(block):
        return pat.sub(lambda m: m.group(1) + '"%s"' % value, block, count=1)
    return re.sub(r"(customParams = \{\n)", lambda m: m.group(1) + '\t\t\t%s = "%s",\n' % (key, value), block, count=1)


def build_weapons():
    out = ["-- Voidborn weapon definitions of the Tier 2 defences (0.30, generated by build_030.py)", "return {"]

    # CHOIR  Fovea - sniper beam
    w = find_weapon("ch_pillar_w1").replace("ch_pillar_w1", "ch_fovea_w1")
    w = wset(w, "name", "Foveal Gaze")
    w = wset(w, "range", 1250)
    w = wset(w, "reloadTime", 5.5)
    w = wdamage(w, 1100)
    w = wset(w, "areaOfEffect", 28)
    w = wset(w, "weaponVelocity", 2600)
    w = wset(w, "thickness", 9.5)
    w = wset(w, "coreThickness", 1.8)
    w = wset(w, "laserFlareSize", 20)
    w = wset(w, "duration", 0.22)
    w = wset(w, "sprayAngle", 0)
    w = wset(w, "soundStartVolume", 1.0)
    w = wset(w, "impulseFactor", 0.5)
    out.append("\t" + w)

    # MAW  Gullet - homing spore barrage (8 x 62)
    w = find_weapon("mw_bastion_w1").replace("mw_bastion_w1", "mw_gullet_w1")
    w = wset(w, "name", "Spore Barrage")
    w = wset(w, "range", 780)
    w = wset(w, "reloadTime", 3.2)
    w = wdamage(w, 62)
    w = wset(w, "areaOfEffect", 70)
    w = wset(w, "burst", 8)
    w = wset(w, "burstRate", 0.12)
    w = wset(w, "flightTime", 5.5)
    out.append("\t" + w)

    # TYMPAN  Resonator - ringing cannon, resonance carries over from the flag already on the Gong's weapon
    w = find_weapon("ty_gong_w1").replace("ty_gong_w1", "ty_resonator_w1")
    w = wset(w, "name", "Struck Bell")
    w = wset(w, "range", 980)
    w = wset(w, "reloadTime", 2.4)
    w = wdamage(w, 190)
    w = wset(w, "areaOfEffect", 90)
    w = wset(w, "burst", 2)
    w = wset(w, "burstRate", 0.2)
    w = wset(w, "sprayAngle", 20)
    out.append("\t" + w)

    # MIASMA  Pitcher - four snaking poison pods, strong stacking poison
    w = find_weapon("mi_stench_w1").replace("mi_stench_w1", "mi_pitcher_w1")
    w = wset(w, "name", "Pitcher Pods")
    w = wset(w, "range", 760)
    w = wset(w, "reloadTime", 2.6)
    w = wdamage(w, 78)
    w = wset(w, "areaOfEffect", 96)
    w = wset(w, "burst", 4)
    w = wset(w, "burstRate", 0.25)
    w = wset(w, "sprayAngle", 120)
    w = wparam(w, "vb_poison_dps", "15")
    w = wparam(w, "vb_poison_secs", "8")
    w = wparam(w, "vb_wave_amp", "26")
    w = wparam(w, "vb_wave_len", "120")
    out.append("\t" + w)

    # HAPTIC  Vise - short, fast, branching arc with the point-blank touch bonus
    w = find_weapon("ha_prickle_w1").replace("ha_prickle_w1", "ha_vise_w1")
    w = wset(w, "name", "Clamping Arc")
    w = wset(w, "range", 430)
    w = wset(w, "reloadTime", 0.45)
    w = wdamage(w, 46)
    w = wset(w, "areaOfEffect", 44)
    w = wset(w, "thickness", 3.6)
    w = wparam(w, "vb_branch", "3")
    w = wparam(w, "vb_branch_pct", "0.45")
    w = wparam(w, "vb_branch_range", "160")
    out.append("\t" + w)

    body = "\n\n".join(out[2:])
    wr("weapons/vb_weapons_020.lua", out[0] + "\n" + out[1] + "\n" + body + "\n}\n")


# ---------------------------------------------------------------------------------------------
# the units
# ---------------------------------------------------------------------------------------------
def common_assets(prefix, spec, base_unit, base_script_unit, base_pic_unit):
    """models, textures, scripts and build pics are generated by art_030.py (see main())"""
    return

def make_con2(prefix, F):
    c = F["con2"]
    t = rd("units/%s.lua" % F["t1con"])                       # builder fields, cloak block, build list
    t = rename_key(t, F["t1con"], c["id"])
    t = header(t, "%s (%s) - T2 constructor" % (c["name"], F["faction"]))
    t = setf(t, "name", c["name"])
    t = setf(t, "script", c["id"] + ".lua")
    t = setf(t, "description", c["desc"])
    t = setf(t, "objectName", c["id"] + ".s3o")
    t = setf(t, "buildPic", c["id"] + ".png")
    t = setf(t, "maxDamage", c["hp"])
    t = setf(t, "metalCost", c["m"])
    t = setf(t, "energyCost", c["e"])
    t = setf(t, "buildTime", c["bt"])
    t = setf(t, "sightDistance", c["sight"])
    t = setf(t, "explodeAs", "vb_med")
    t = setf(t, "selfDestructAs", "vb_med")
    t = setf(t, "mass", c["mass"])
    t = setf(t, "maxVelocity", c["speed"])
    t = setf(t, "airSightDistance", c["sight"])
    t = setf(t, "workerTime", c["wt"])
    t = setf(t, "buildDistance", c["bd"])
    t = setf(t, "repairSpeed", c["rep"])
    t = setf(t, "reclaimSpeed", float(c["rec"]))
    t = setf(t, "autoHeal", c["heal"][0])
    t = setf(t, "idleAutoHeal", c["heal"][1])
    # copy the flying altitude / handling of the T2 support unit of the same faction (same body, same script pieces)
    sup = rd("units/%s.lua" % F["sup"])
    for k in ("cruiseAlt", "acceleration", "losEmitHeight"):
        v = re.search(r"^\t\t%s = ([^,\n]+)," % k, sup, re.M).group(1)
        t = re.sub(r"^(\t\t%s = )[^,\n]+," % k, lambda m: m.group(1) + v + ",", t, count=1, flags=re.M)
    # kind / tier
    t = t.replace('kind = "con",', 'kind = "con2",\n\t\t\ttier = "2",')
    for k, v in c.get("extra", {}).items():
        t = set_cp(t, k, v)
    # build list: everything the T1 constructor builds + the T2 defence + the jammer
    bo = re.search(r"buildOptions = \{([^}]*)\}", t).group(1)
    names = re.findall(r'"([^"]+)"', bo)
    names += [F["def3"]["id"], F["jam"]["id"]]
    t = re.sub(r"buildOptions = \{[^}]*\}", "buildOptions = { " + ", ".join('"%s"' % n for n in names) + " }", t, count=1)
    wr("units/%s.lua" % c["id"], t)
    common_assets(prefix, c, F["sup"], F["sup"], F["sup"])
    NEW_UNITS.append((prefix, "con2", c["id"]))


def make_def3(prefix, F):
    d = F["def3"]
    t = rd("units/%s.lua" % F["def2"])
    t = rename_key(t, F["def2"], d["id"])
    t = header(t, "%s (%s) - T2 defence" % (d["name"], F["faction"]))
    t = setf(t, "name", d["name"])
    t = setf(t, "script", d["id"] + ".lua")
    t = setf(t, "description", d["desc"] + ". Burrows out of sight and rises when enemies come close")
    t = setf(t, "objectName", d["id"] + ".s3o")
    t = setf(t, "buildPic", d["id"] + ".png")
    t = setf(t, "maxDamage", d["hp"])
    t = setf(t, "metalCost", d["m"])
    t = setf(t, "energyCost", d["e"])
    t = setf(t, "buildTime", d["bt"])
    t = setf(t, "sightDistance", d["sight"])
    t = setf(t, "explodeAs", "vb_big")
    t = setf(t, "selfDestructAs", "vb_big")
    t = setf(t, "footprintX", 5)
    t = setf(t, "footprintZ", 5)
    t = t.replace('kind = "def2",', 'kind = "def3",\n\t\t\ttier = "2",')
    for k, v in d["extra"].items():
        t = set_cp(t, k, v)
    # burrow (LuaRules/Gadgets/vb_burrow.lua): hide underground, rise when a worthwhile enemy is inside `trigger`
    for k, v in (("burrow", "1"), ("burrow_trigger", str(d["trigger"])), ("burrow_hold", "10"), ("burrow_mincost", "60")):
        t = set_cp(t, k, v)
    t = addf(t, "footprintZ", "-- cloak is switched by vb_burrow.lua; the engine charges nothing for it\n\t\t"
                              "canCloak = true,\n\t\tcloakCost = 0,\n\t\tcloakCostMoving = 0,\n\t\tcloakTimeout = 30,\n\t\t"
                              "initCloaked = false,\n\t\tdecloakDistance = 0,\n\t\tminCloakDistance = 0,")
    # the weapon: name, script reference and def
    t = re.sub(r'name = "%s_w1"' % F["def2"], 'name = "%s"' % d["weapon"], t)
    t = re.sub(r'def = "%s_w1"' % F["def2"], 'def = "%s"' % d["weapon"], t)
    t = re.sub(r'(weapons = \{\s*\{[^}]*?script = )"[^"]*"', lambda m: m.group(1) + '"%s.lua"' % d["id"], t, count=1, flags=re.S)
    assert d["weapon"] in t, d["id"]
    wr("units/%s.lua" % d["id"], t)
    common_assets(prefix, d, F["def2"], F["def2"], F["def2"])
    NEW_UNITS.append((prefix, "def3", d["id"]))


def make_jammer(prefix, F):
    j = F["jam"]
    t = rd("units/%s.lua" % F["radar"])
    t = rename_key(t, F["radar"], j["id"])
    t = header(t, "%s (%s) - jammer" % (j["name"], F["faction"]))
    t = setf(t, "name", j["name"])
    t = setf(t, "script", j["id"] + ".lua")
    t = setf(t, "description", j["desc"])
    t = setf(t, "objectName", j["id"] + ".s3o")
    t = setf(t, "buildPic", j["id"] + ".png")
    t = setf(t, "maxDamage", j["hp"])
    t = setf(t, "metalCost", j["m"])
    t = setf(t, "energyCost", j["e"])
    t = setf(t, "buildTime", j["bt"])
    t = setf(t, "sightDistance", j["sight"])
    t = setf(t, "radarDistance", 0)                    # it blinds, it does not see
    t = addf(t, "radarDistance", "radarDistanceJam = %d," % j["radius"])
    t = setf(t, "energyUpkeep", float(j["upkeep"]))
    t = setf(t, "autoHeal", j["heal"], required=False) if re.search(r"^\t\tautoHeal", t, re.M) else \
        addf(t, "idleTime", "autoHeal = %d," % j["heal"])
    t = setf(t, "idleAutoHeal", j["heal"] * 2, required=False)
    t = t.replace('kind = "radar",', 'kind = "jammer",\n\t\t\ttier = "2",')
    for k, v in j["extra"].items():
        t = set_cp(t, k, v)
    # a jammer must not be hidden by the radar-style icon of the plain radar
    wr("units/%s.lua" % j["id"], t)
    common_assets(prefix, j, F["radar"], F["radar"], F["radar"])
    NEW_UNITS.append((prefix, "jammer", j["id"]))


# ---------------------------------------------------------------------------------------------
# wiring: labs, gadgets, UI, version
# ---------------------------------------------------------------------------------------------
def wire_labs(prefix, F):
    con2 = F["con2"]["id"]
    # tier 2 lab: append at the end of the roster;  tier 3 lab: before the tier 3 heavy (its last entry)
    for lab, before_last in ((F["lab2"], False), (F["lab3"], True)):
        t = rd("units/%s.lua" % lab)
        m = re.search(r"buildOptions = \{([^}]*)\}", t)
        names = re.findall(r'"([^"]+)"', m.group(1))
        if con2 in names:
            continue
        if before_last:
            names.insert(len(names) - 1, con2)
        else:
            names.append(con2)
        t = t.replace(m.group(0), "buildOptions = { " + ", ".join('"%s"' % n for n in names) + " }")
        wr("units/%s.lua" % lab, t)


def patch_text(path, old, new, count=1):
    t = rd(path)
    if new in t:
        return
    assert old in t, (path, old)
    wr(path, t.replace(old, new, count))


def patch_gadgets_ui():
    # 1) cloak: the T2 constructor pays for its cloak like the T1 one (a bit more)
    patch_text("LuaRules/Gadgets/vb_cloak.lua",
               "local COST_BY_KIND = { com = 250, con = 100 }",
               "local COST_BY_KIND = { com = 250, con = 100, con2 = 150 }")
    patch_text("LuaRules/Gadgets/vb_cloak.lua",
               "desc = \"Cloak toggle: commanders 250 E/s, constructors 100 E/s\"",
               "desc = \"Cloak toggle: commanders 250 E/s, constructors 100 E/s, tier 2 constructors 150 E/s\"")
    # 2) build panel categories: T2 constructor -> BUILD, T2 defence -> COMBAT, jammer -> UTILITY
    patch_text("LuaUI/Widgets/vb_buildpanel.lua",
               "scout = \"C\", combat = \"C\", def1 = \"C\", def2 = \"C\",\n\tradar = \"U\", support = \"U\", support2 = \"U\",\n\tfac = \"B\", fac2 = \"B\", con = \"B\", com = \"B\" }",
               "scout = \"C\", combat = \"C\", def1 = \"C\", def2 = \"C\", def3 = \"C\",\n\tradar = \"U\", jammer = \"U\", support = \"U\", support2 = \"U\",\n\tfac = \"B\", fac2 = \"B\", fac3 = \"B\", con = \"B\", con2 = \"B\", com = \"B\" }")
    # 3) stats: the T2 constructor is a builder, the T2 defence is a tower
    patch_text("LuaRules/Gadgets/vb_stats.lua",
               'elseif kind == "con" then role = "builder"',
               'elseif kind == "con" or kind == "con2" then role = "builder"')
    patch_text("LuaRules/Gadgets/vb_stats.lua",
               'elseif armed or kind == "def1" or kind == "def2" then role = "def"',
               'elseif armed or kind == "def1" or kind == "def2" or kind == "def3" then role = "def"')
    patch_text("LuaRules/Gadgets/vb_stats.lua",
               'elseif kindOf[unitDefID] == "def2" then',
               'elseif kindOf[unitDefID] == "def2" or kindOf[unitDefID] == "def3" then')


def install_burrow():
    shutil.copyfile(os.path.join(os.path.dirname(os.path.abspath(__file__)), "vb_burrow.lua"), P("LuaRules/Gadgets/vb_burrow.lua"))
    t = rd("modoptions.lua")
    if "vb_burrow" not in t:
        anchor = '\t{ key = "stats_visibility"'
        assert anchor in t
        opt = ('\t{ key = "vb_burrow", name = "Tier 2 defences burrow", desc = "Tier 2 defences (Fovea, Gullet, Resonator, Pitcher, Vise) hide '
               'underground and rise to ambush when a worthwhile enemy comes close, when hit, or when a Tympan ear hears them. Off: they stand up all the time.", '
               'type = "bool", def = true, section = "vb_section" },\n')
        t = t.replace(anchor, opt + anchor, 1)
        wr("modoptions.lua", t)


def bump_version():
    t = rd("modinfo.lua")
    t = re.sub(r'version = "0\.29"', 'version = "0.30"', t)
    wr("modinfo.lua", t)
    wr("vb_build.txt", "03Dec-0030-t2art-burrow")


def main():
    build_weapons()
    for prefix, F in FACTIONS.items():
        make_con2(prefix, F)
        make_def3(prefix, F)
        make_jammer(prefix, F)
        wire_labs(prefix, F)
    patch_gadgets_ui()
    install_burrow()
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    import art_030
    art_030.generate(ROOT)
    bump_version()
    print("generated %d units" % len(NEW_UNITS))
    for x in NEW_UNITS:
        print("  ", x)


if __name__ == "__main__":
    main()
