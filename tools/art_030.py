#!/usr/bin/env python3
"""Voidborn 0.30 art pass: writes, for every new unit,
     objects3d/<id>.s3o        the model (procedural, see art/models.py)
     unittextures/<fac>_t2_*   one palette atlas per faction (colour + glow/spec + team colour)
     unitpics/<id>.png         the build pic (rendered from the model)
     scripts/<id>.lua          the LUS script (T2 defences get the burrow animation)
"""
import os, sys
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "art"))
from models import MODELS, ATLAS, BORDER, BG          # noqa: E402
from vbmesh import write_s3o, render                    # noqa: E402

ROLE = {}
for uid in MODELS:
    ROLE[uid] = {"lens": "con2", "loom": "con2", "conductor": "con2", "cultivar": "con2", "thumb": "con2",
                 "fovea": "def3", "gullet": "def3", "resonator": "def3", "pitcher": "def3", "vise": "def3",
                 "cataract": "jammer", "mucosa": "jammer", "earplug": "jammer", "anosmia": "jammer", "callus": "jammer"
                 }[uid.split("_", 1)[1]]

# how fast each faction's tower turns (deg/s: heading, pitch) and how fast the builders' rings spin / jammer dishes turn
AIM = {"ch": (150, 110), "mw": (260, 180), "ty": (220, 160), "mi": (200, 140), "ha": (520, 360)}
RING_SPIN = {"ch": 25, "mw": 30, "ty": 40, "mi": 20, "ha": 35}
DISH_SPIN = {"ch": 55, "mw": 35, "ty": 90, "mi": 45, "ha": 60}


def script_con2(uid, fac):
    return f"""-- Voidborn LUS script: {uid}
local base = piece 'base'
local rings = piece 'rings'
local nano = piece 'nano'
function script.Create()
\tSpin(rings, y_axis, math.rad({RING_SPIN[fac]}))
end
local INBUILDSTANCE = (COB and COB.INBUILDSTANCE) or 5
function script.StartBuilding(heading, pitch) SetUnitValue(INBUILDSTANCE, 1) end
function script.StopBuilding() SetUnitValue(INBUILDSTANCE, 0) end
function script.QueryNanoPiece() return nano end
function script.StartMoving() end
function script.StopMoving() end
function script.Killed(recentDamage, maxHealth) return 1 end
"""


def script_jammer(uid, fac):
    s = DISH_SPIN[fac]
    return f"""-- Voidborn LUS script: {uid}
local base = piece 'base'
local head = piece 'head'
local dish = piece 'dish'
function script.Create()
\tSpin(dish, y_axis, math.rad({s}))
end
-- the dish only turns while the jammer is switched on (it burns energy then)
function script.Activate() Spin(dish, y_axis, math.rad({s}), math.rad(20)) end
function script.Deactivate() StopSpin(dish, y_axis, math.rad(20)) end
function script.StartMoving() end
function script.StopMoving() end
function script.Killed(recentDamage, maxHealth) return 1 end
"""


def script_def3(uid, fac, depth):
    ys, xs = AIM[fac]
    return f"""-- Voidborn LUS script: {uid}   (Tier 2 defence: burrows, see LuaRules/Gadgets/vb_burrow.lua)
local base = piece 'base'
local body = piece 'body'
local head = piece 'head'
local muzzle = piece 'muzzle'
local lidL = piece 'lidL'
local lidR = piece 'lidR'
local SIG_AIM = 2
local SIG_BURROW = 4
local DEPTH = {depth}                 -- how far the body sinks: the whole turret ends up below the ground
local LID_OPEN = math.rad(80)
local LID_SPEED = math.rad(120)
local up = true                      -- true only when fully risen: AimWeapon1 refuses to aim otherwise

local function Raise()
\tSignal(SIG_BURROW) SetSignalMask(SIG_BURROW)
\tTurn(lidL, z_axis, LID_OPEN, LID_SPEED)
\tTurn(lidR, z_axis, -LID_OPEN, LID_SPEED)
\tWaitForTurn(lidL, z_axis)
\tMove(body, y_axis, 0, DEPTH / 0.9)
\tWaitForMove(body, y_axis)
\tup = true
end

local function Lower()
\tSignal(SIG_BURROW) SetSignalMask(SIG_BURROW)
\tup = false
\tSignal(SIG_AIM)
\tTurn(head, y_axis, 0, math.rad(240))
\tTurn(head, x_axis, 0, math.rad(160))
\tWaitForTurn(head, y_axis) WaitForTurn(head, x_axis)
\tMove(body, y_axis, -DEPTH, DEPTH / 1.2)
\tWaitForMove(body, y_axis)
\tTurn(lidL, z_axis, 0, LID_SPEED)
\tTurn(lidR, z_axis, 0, LID_SPEED)
\tWaitForTurn(lidL, z_axis)
end

-- vb_burrow.lua owns the state (rules param vb_burrow: 1 = go under, 0 = come up)
local function Watch()
\tlocal last = 0
\twhile true do
\t\tlocal want = (Spring.GetUnitRulesParam(unitID, "vb_burrow") or 0) == 1 and 1 or 0
\t\tif want ~= last then
\t\t\tlast = want
\t\t\tif want == 1 then StartThread(Lower) else up = false; StartThread(Raise) end
\t\tend
\t\tSleep(100)
\tend
end

function script.Create()
\tTurn(lidL, z_axis, LID_OPEN)      -- a tower is built standing, with its lids open
\tTurn(lidR, z_axis, -LID_OPEN)
\tStartThread(Watch)
end

function script.AimWeapon1(heading, pitch)
\tif not up then return false end
\tSignal(SIG_AIM) SetSignalMask(SIG_AIM)
\tTurn(head, y_axis, heading, math.rad({ys}))
\tTurn(head, x_axis, -pitch, math.rad({xs}))
\tWaitForTurn(head, y_axis) WaitForTurn(head, x_axis)
\treturn true
end
function script.AimFromWeapon1() return head end
function script.QueryWeapon1() return muzzle end
function script.FireWeapon1() end
function script.StartMoving() end
function script.StopMoving() end
function script.Killed(recentDamage, maxHealth) return 1 end
"""


def generate(root, verbose=True):
    os.makedirs(os.path.join(root, "unittextures"), exist_ok=True)
    done_fac = set()
    report = {}
    for uid, (fac, fn) in MODELS.items():
        at = ATLAS[fac]()
        if fac not in done_fac:
            at.save(os.path.join(root, "unittextures")); done_fac.add(fac)
        piece = fn()
        info = write_s3o(os.path.join(root, "objects3d", uid + ".s3o"), piece, at)
        img = render(piece, at, 128, BORDER[fac], BG[fac], yaw=35, pitch=20)
        img.save(os.path.join(root, "unitpics", uid + ".png"))
        role = ROLE[uid]
        if role == "con2":
            s = script_con2(uid, fac)
        elif role == "jammer":
            s = script_jammer(uid, fac)
        else:
            s = script_def3(uid, fac, int(info["height"]) + 6)
        open(os.path.join(root, "scripts", uid + ".lua"), "w", newline="\n").write(s)
        report[uid] = info
        if verbose:
            print("  art %-13s %-6s tris=%5d height=%6.1f radius=%6.1f" % (uid, role, info["tris"], info["height"], info["radius"]))
    return report


if __name__ == "__main__":
    generate(sys.argv[1] if len(sys.argv) > 1 else "/home/claude/vb")
