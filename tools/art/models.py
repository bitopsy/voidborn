"""Voidborn 0.30 art: models + palettes for the 15 new units.

Piece contracts (used by the Lua scripts):
  con2   : base (body) -> rings (spins) , nano (build emitter)
  def3   : base (collar) -> lidL, lidR (hinged covers)  ;  base -> body (sinks when burrowed)
           body -> head (turret) -> muzzle
  jammer : base -> head -> dish (spins)
"""
import math
from vbmesh import *

# --------------------------------------------------------------------------------------
# palettes
# --------------------------------------------------------------------------------------
def atlas_choir():
    return (Atlas('choir_t2')
            .add('sclera', (236, 231, 220), 0.0, 0, 0.6).add('iris', (52, 96, 214), 0.30)
            .add('pupil', (8, 6, 22)).add('violet', (74, 58, 132)).add('violet2', (46, 36, 92))
            .add('gold', (226, 184, 74), 0.0, 0, 0.9).add('vein', (178, 46, 72))
            .add('halo', (190, 255, 228), 1.0).add('glass', (146, 204, 255), 0.45, 0, 0.9)
            .add('bone', (186, 178, 204)).add('team', (220, 190, 90), 0.2, 1).add('lash', (30, 24, 52)))


def atlas_maw():
    return (Atlas('maw_t2')
            .add('flesh', (124, 36, 42)).add('flesh2', (84, 24, 34)).add('chitin', (48, 27, 36), 0, 0, 0.6)
            .add('tooth', (230, 214, 172), 0, 0, 0.6).add('acid', (206, 238, 44), 0.95)
            .add('ember', (255, 132, 32), 0.8).add('pink', (206, 98, 112)).add('bile', (128, 152, 34), 0.15)
            .add('team', (255, 120, 30), 0.2, 1).add('eye', (244, 184, 42), 0.55).add('pupil', (14, 6, 8))
            .add('vein', (62, 12, 26)))


def atlas_tympan():
    return (Atlas('tympan_t2')
            .add('brass', (182, 138, 68), 0, 0, 0.9).add('bronze', (124, 86, 48), 0, 0, 0.7)
            .add('ivory', (228, 218, 192)).add('leather', (62, 46, 42)).add('dark', (34, 26, 28))
            .add('glow', (255, 172, 62), 1.0).add('wax', (218, 176, 94)).add('copper', (188, 100, 56), 0, 0, 0.8)
            .add('team', (255, 200, 70), 0.2, 1).add('pinna', (156, 108, 88)).add('patina', (84, 144, 124)))


def atlas_miasma():
    return (Atlas('miasma_t2')
            .add('moss', (88, 114, 54)).add('leaf', (52, 88, 50)).add('stem', (106, 114, 66))
            .add('purple', (114, 54, 138)).add('petal', (234, 154, 208), 0.1).add('petal2', (182, 92, 172))
            .add('spore', (246, 234, 122), 1.0).add('magenta', (255, 102, 212), 0.8)
            .add('dark', (36, 28, 42)).add('team', (226, 98, 255), 0.25, 1).add('pollen', (255, 214, 92), 0.9)
            .add('bulb', (152, 72, 152)))


def atlas_haptic():
    return (Atlas('haptic_t2')
            .add('navy', (46, 58, 104)).add('slate', (72, 88, 134)).add('dark', (26, 32, 60))
            .add('coral', (208, 78, 78)).add('tendon', (170, 54, 62)).add('skin', (216, 162, 148))
            .add('nail', (234, 228, 216), 0, 0, 0.6).add('glow', (122, 224, 255), 1.0)
            .add('team', (96, 176, 255), 0.25, 1).add('callus', (152, 122, 112)).add('bone', (202, 192, 204)))


ATLAS = dict(ch=atlas_choir, mw=atlas_maw, ty=atlas_tympan, mi=atlas_miasma, ha=atlas_haptic)
BORDER = dict(ch=(220, 190, 90), mw=(255, 120, 30), ty=(255, 200, 70), mi=(226, 98, 255), ha=(96, 176, 255))
BG = dict(ch=(20, 16, 34), mw=(30, 14, 12), ty=(34, 22, 14), mi=(24, 14, 34), ha=(14, 22, 40))

# --------------------------------------------------------------------------------------
# helpers
# --------------------------------------------------------------------------------------
def bands(r, ys, mat, R=None):
    """thin torus bands around a stalk at heights ys; r may be callable(y)"""
    out = Mesh()
    for y in ys:
        rr = r(y) if callable(r) else r
        out = out + torus(rr, 1.1, mat, 20, 6).mv(0, y, 0)
    return out


def legs(n, r0, r1, length, drop, mat, phase=0, rad_tip=0.8, rad_root=2.2, knee=0.55, up=0.0, y0=0):
    out = Mesh()
    for i in range(n):
        a = math.radians(phase + 360 * i / n); c, s = math.cos(a), math.sin(a)
        pts = [(r0 * c, y0, r0 * s), ((r0 + length * 0.45) * c, y0 + length * knee * 0.6 + up, (r0 + length * 0.45) * s),
               ((r0 + length * 0.85) * c, y0 - drop * 0.55, (r0 + length * 0.85) * s), (r1 * c, y0 - drop, r1 * s)]
        out = out + limb(pts, rad_root, rad_tip, mat, 6)
    return out


def half_lid(side, R, h, mat, rim=None, n=14, teeth=None):
    """half dome covering pit x in [0, side*R]; the mesh is expressed relative to its hinge,
    which sits at the pit's outer edge (side*R, 0, 0).  Rotating about z lifts the centre edge."""
    def g(u, v):
        a = math.pi * (u - 0.5)               # -90..+90 deg around the pit axis
        t = (math.pi / 2) * v                 # 0 = rim, 1 = apex
        rr = R * math.cos(t); y = h * math.sin(t)
        return (side * (rr * math.cos(a) - R), y, rr * math.sin(a))
    out = surface(g, n, 7, mat, closed=False, axisfn=lambda u, v: (-side * R, 0, 0))
    if rim:
        pts = [(side * (R * math.cos(math.pi * (k / 10 - 0.5)) - R), 1.0, R * math.sin(math.pi * (k / 10 - 0.5))) for k in range(11)]
        out = out + limb(pts, 2.2, 2.2, rim, 5, seg=20)
    if teeth:
        for k in range(1, 10):
            a = math.pi * (k / 10 - 0.5)
            out = out + cone(2.4, 11, teeth, 6).mv(side * (R * math.cos(a) - R), 0.5, R * math.sin(a))
    return out


def ground_collar(R, h, mat, mat2=None, inner=0.55):
    prof = [(R * 1.06, 0), (R * 1.0, h * 0.7), (R * 0.9, h), (R * inner, h * 0.7), (R * inner * 0.9, 0)]
    m = lathe(prof, mat, 28, 2)
    return m


# ======================================================================================
# CHOIR
# ======================================================================================
def ch_lens():
    base = Piece('base', mesh=merge(
        sphere(13, 'violet', (1, 0.95, 1.05), 16).mv(0, 24, -3),
        sphere(17, 'glass', (1, 1, 0.34), 18).mv(0, 27, 9),
        torus(11.5, 1.6, 'gold', 24, 8, 'z').mv(0, 27, 12.5),
        sphere(6, 'iris', (1, 1, 0.5), 12).mv(0, 27, 14.5),
        sphere(3, 'pupil', (1, 1, 0.6), 10).mv(0, 27, 17.2),
        sphere(8, 'violet2', (1, 0.8, 1), 12).mv(0, 14, -2),
        legs(6, 6, 16, 14, 17, 'violet', 0, 0.8, 2.4, y0=16),
        ring_of(lambda i: sphere(1.8, 'gold', n=8), 6, 16.5, -1, 0, False),
        limb([(-6, 33, -5), (-12, 38, -5), (-15, 41, -1)], 2.0, 0.9, 'violet2', 5),
        limb([(6, 33, -5), (12, 38, -5), (15, 41, -1)], 2.0, 0.9, 'violet2', 5)))
    rings = Piece('rings', (0, 27, 0), merge(torus(25, 1.3, 'halo', 36, 6), torus(21, 0.9, 'team', 32, 6).rot(0, 0, 8),
                                            ring_of(lambda i: sphere(2.2, 'halo', n=8), 4, 25, 0, 0, False)))
    nano = Piece('nano', (0, 9, 11), merge(sphere(2.6, 'gold', n=8), limb([(0, 0, -2), (0, -2, 3), (0, -2, 6)], 1.6, 0.8, 'gold', 5)))
    base.add(rings, nano)
    return base


def ch_fovea():
    R = 56
    base = Piece('base', mesh=merge(ground_collar(R, 9, 'violet2'), bands(R * 0.98, [5], 'gold'),
                                   ring_of(lambda i: cone(5, 20, 'bone', 6), 8, R * 1.02, 0, 0, False)))
    base.add(Piece('lidL', (-R * 0.92, 6, 0), half_lid(-1, R * 0.92, 5, 'violet', 'gold')),
             Piece('lidR', (R * 0.92, 6, 0), half_lid(1, R * 0.92, 5, 'violet', 'gold')))
    stalk = merge(lathe([(22, 0), (19, 14), (13, 40), (10, 66), (9, 82)], 'violet', 20, 3),
                  bands(lambda y: 22 - 12 * (y / 82) + 1.2, [10, 26, 42, 58, 74], 'gold'),
                  legs(5, 18, 34, 20, 30, 'vein', 20, 1.0, 2.2, y0=26),
                  ring_of(lambda i: cone(4.5, 24, 'bone', 6).rot(-30, 0, 0), 6, 22, 0, 0, False))
    body = Piece('body', mesh=stalk)
    head = Piece('head', (0, 96, 0), merge(
        sphere(22, 'sclera', n=18), sphere(11, 'iris', (1, 1, 0.5), 14).mv(0, 0, 20), sphere(5.5, 'pupil', (1, 1, 0.6), 10).mv(0, 0, 26.5),
        limb([(-12, 14, 14), (-6, 20, 6), (0, 22, -2)], 1.4, 1.0, 'vein', 5), limb([(12, -14, 14), (6, -20, 6), (0, -22, 2)], 1.4, 1.0, 'vein', 5),
        sphere(24, 'violet', (1, 0.55, 1.05), 16, (0, 0.45)).mv(0, 3, 0),
        sphere(24, 'violet', (1, 0.5, 1.05), 16, (0.55, 1)).mv(0, -3, 0).mv(0, 0, -4),
        tube((0, 0, 22), (0, 0, 66), 8.5, 4.6, 'gold', 12),
        torus(8.5, 1.5, 'halo', 18, 6, 'x').mv(0, 0, 42), torus(7, 1.4, 'halo', 18, 6, 'x').mv(0, 0, 56),
        sphere(5, 'glass', (1, 1, 1.4), 10).mv(0, 0, 68)))
    head.add(Piece('muzzle', (0, 0, 74))); body.add(head); base.add(body)
    return base


def ch_cataract():
    base = Piece('base', mesh=merge(
        lathe([(7, 0), (5, 14), (3.4, 40), (3.8, 62)], 'violet', 14, 3),
        bands(lambda y: 7 - 3.6 * y / 64 + 0.8, [10, 28, 46], 'gold'),
        legs(5, 5, 24, 20, 3, 'violet2', 10, 1.0, 2.4, y0=6)))
    head = Piece('head', (0, 76, 0), merge(
        sphere(17, 'bone', n=16), sphere(7, 'iris', (1, 1, 0.5), 10).mv(0, 0, 14), sphere(3, 'pupil', (1, 1, 0.6), 8).mv(0, 0, 18),
        sphere(10, 'sclera', (1, 0.8, 1), 10).mv(-8, 8, 10), sphere(9, 'sclera', (1, 0.8, 1), 10).mv(9, 6, 11),
        sphere(8, 'halo', (1, 0.7, 1), 10).mv(1, -9, 12), sphere(11, 'sclera', (1, 0.8, 1), 10).mv(0, 11, 4),
        sphere(8, 'sclera', (1, 0.8, 1), 10).mv(-12, -5, 6), sphere(7, 'halo', (1, 0.8, 1), 10).mv(13, -4, 7),
        ring_of(lambda i: cone(1.6, 14, 'lash', 5).rot(90, 0, 0), 14, 17, 0, 0, True)))
    dish = Piece('dish', (0, 0, 0), merge(torus(30, 1.3, 'halo', 36, 6), torus(23, 0.9, 'team', 30, 6).rot(10, 0, 6),
                                          ring_of(lambda i: sphere(2.2, 'glass', n=8), 5, 30, 0, 0, False)))
    head.add(dish); base.add(head)
    return base
# ======================================================================================
# MAW
# ======================================================================================
def mw_loom():
    body = merge(sphere(14, 'flesh', (1, 0.9, 1.35), 16).mv(0, 24, -6), sphere(9, 'flesh2', (1, 0.9, 1), 12).mv(0, 24, 12),
                 sphere(4, 'eye', n=8).mv(-4, 28, 19), sphere(4, 'eye', n=8).mv(4, 28, 19),
                 sphere(1.8, 'pupil', n=6).mv(-4, 28, 22.5), sphere(1.8, 'pupil', n=6).mv(4, 28, 22.5),
                 legs(8, 8, 28, 22, 20, 'chitin', 15, 0.7, 2.6, y0=22, up=6),
                 ring_of(lambda i: sphere(2.2, 'ember', n=6), 8, 24, 3, 15, False),
                 ring_of(lambda i: cone(2.4, 9, 'tooth', 5).rot(70, 0, 0), 6, 12, 33, 0, True),
                 limb([(0, 18, -18), (0, 12, -26), (0, 5, -28)], 3.6, 1.2, 'bile', 6))
    base = Piece('base', mesh=body)
    rings = Piece('rings', (0, 24, -6), merge(torus(22, 0.9, 'acid', 32, 6), ring_of(lambda i: cone(1.6, 8, 'tooth', 5), 10, 22, 0, 0, True)))
    nano = Piece('nano', (0, 16, 20), merge(sphere(3, 'pink', n=8), limb([(-3, 0, 0), (-5, -1, 6)], 1.4, 0.5, 'tooth', 5),
                                           limb([(3, 0, 0), (5, -1, 6)], 1.4, 0.5, 'tooth', 5)))
    base.add(rings, nano); return base


def mw_gullet():
    R = 56
    base = Piece('base', mesh=merge(ground_collar(R, 8, 'flesh2'), ring_of(lambda i: cone(5.5, 24, 'tooth', 6), 10, R * 1.0, 0, 0, False)))
    base.add(Piece('lidL', (-R * 0.92, 6, 0), half_lid(-1, R * 0.92, 5, 'flesh', None, teeth='tooth')),
             Piece('lidR', (R * 0.92, 6, 0), half_lid(1, R * 0.92, 5, 'flesh', None, teeth='tooth')))
    body = Piece('body', mesh=merge(
        lathe([(20, 0), (15, 16), (11, 40), (10, 60), (14, 74)], 'flesh', 20, 3),
        legs(5, 16, 38, 22, 34, 'vein', 20, 1.0, 2.4, y0=30),
        bands(lambda y: 12, [26, 44], 'bile')))
    barbs = Mesh()
    for i in range(8):
        a = math.radians(45 * i); c, s = math.cos(a), math.sin(a)
        barbs = barbs + limb([(10 * c, 8, 10 * s), (20 * c, 22, 20 * s), (27 * c, 40, 27 * s)], 5.2, 2.4, 'chitin', 7) \
                      + sphere(4.2, 'acid', (1, 1.5, 1), 8).mv(27 * c, 44, 27 * s)
    head = Piece('head', (0, 88, 0), merge(
        sphere(22, 'flesh', (1, 0.9, 1.1), 16), barbs,
        sphere(7, 'eye', n=10).mv(0, 4, 20), sphere(3.2, 'pupil', n=6).mv(0, 4, 26),
        tube((0, 0, 14), (0, 0, 40), 9, 6, 'chitin', 8),
        ring_of(lambda i: cone(2.4, 9, 'tooth', 5).rot(90, 0, 0).rot(0, 0, 0), 8, 8, 0, 0, True).mv(0, 0, 40),
        torus(7.5, 1.3, 'acid', 16, 6, 'x').mv(0, 0, 41)))
    head.add(Piece('muzzle', (0, 0, 44))); body.add(head); base.add(body)
    return base


def mw_mucosa():
    base = Piece('base', mesh=merge(
        legs(6, 4, 26, 24, 2, 'flesh2', 10, 1.2, 4.0, y0=8),
        lathe([(9, 0), (6.5, 14), (4.5, 36), (6, 54)], 'flesh', 14, 3),
        sphere(8, 'bile', (1, 0.5, 1), 10).mv(0, 14, 0), sphere(6.5, 'bile', (1, 0.5, 1), 10).mv(0, 30, 0),
        bands(lambda y: 6, [22, 40], 'vein')))
    head = Piece('head', (0, 70, 0), merge(
        sphere(15, 'pink', (1, 1.05, 1), 16), sphere(9, 'acid', n=12).mv(0, 2, 8),
        sphere(4, 'eye', n=8).mv(0, 4, 15), sphere(1.8, 'pupil', n=6).mv(0, 4, 18.4),
        limb([(-9, 12, 2), (-14, 2, 6), (-12, -8, 6)], 1.6, 0.6, 'vein', 5), limb([(9, 12, 2), (14, 2, 6), (12, -8, 6)], 1.6, 0.6, 'vein', 5),
        sphere(12, 'bile', (1.5, 0.45, 1.5), 12).mv(0, -12, 0)))
    dish = Piece('dish', merge(torus(24, 3.2, 'bile', 28, 8).sc(1, 0.4, 1), ring_of(lambda i: cone(1.8, 10, 'tooth', 5), 14, 24, 0, 0, True),
                              torus(17, 1.0, 'acid', 24, 6)))
    head.add(dish); base.add(head)
    return base

# ======================================================================================
# TYMPAN
# ======================================================================================
def ty_conductor():
    coil = [(math.cos(t) * (15 - t * 1.25), 28 + math.sin(t) * (15 - t * 1.25), -10 - t * 0.2) for t in [i * 0.6 for i in range(14)]]
    body = merge(limb(coil, 5.0, 2.2, 'pinna', 8, seg=44),
                 lathe([(1.5, 0), (4, 6), (9, 14), (16, 24), (19, 28)], 'brass', 22, 3).rot(90, 0, 0).mv(0, 24, -2),
                 torus(19, 1.6, 'glow', 26, 6, 'x').mv(0, 24, 26),
                 sphere(6, 'bronze', (1, 0.9, 1), 10).mv(0, 24, -12),
                 limb([(-6, 16, -6), (-12, 8, -8), (-14, 2, -4)], 2, 0.7, 'ivory', 5), limb([(6, 16, -6), (12, 8, -8), (14, 2, -4)], 2, 0.7, 'ivory', 5),
                 limb([(0, 16, -10), (0, 8, -16), (0, 3, -18)], 2, 0.7, 'ivory', 5),
                 sphere(2.4, 'ivory', n=6).mv(-14, 1.5, -4), sphere(2.4, 'ivory', n=6).mv(14, 1.5, -4), sphere(2.4, 'ivory', n=6).mv(0, 2, -18))
    base = Piece('base', mesh=body)
    rings = Piece('rings', (0, 24, -2), merge(torus(27, 1.1, 'brass', 36, 6), torus(22, 0.8, 'glow', 30, 6),
                                             ring_of(lambda i: tube((0, 0, 0), (0, 7, 0), 0.9, 0.9, 'brass', 5), 2, 27, 0, 0, False)))
    nano = Piece('nano', (0, 12, 22), merge(limb([(0, 3, -8), (0, 0, 0), (0, 0, 6)], 1.4, 0.9, 'ivory', 5), sphere(2.0, 'glow', n=8).mv(0, 0, 7)))
    base.add(rings, nano); return base


def ty_resonator():
    R = 56
    base = Piece('base', mesh=merge(ground_collar(R, 9, 'bronze'), bands(R * 0.97, [5], 'brass'),
                                   ring_of(lambda i: box(7, 18, 4, 'brass').mv(0, 9, 0), 8, R * 1.0, 0, 0, True)))
    base.add(Piece('lidL', (-R * 0.92, 6, 0), half_lid(-1, R * 0.92, 5, 'bronze', 'brass')),
             Piece('lidR', (R * 0.92, 6, 0), half_lid(1, R * 0.92, 5, 'bronze', 'brass')))
    body = Piece('body', mesh=merge(
        lathe([(23, 0), (17, 12), (12, 36), (11, 56), (15, 66), (19, 70)], 'bronze', 20, 3),
        bands(lambda y: 20 - 9 * y / 70 + 1.2, [12, 28, 44, 58], 'brass'),
        ring_of(lambda i: box(5, 26, 8, 'ivory').mv(0, 16, 0), 4, 19, 0, 45, True)))
    head = Piece('head', (0, 84, 0), merge(
        sphere(15, 'bronze', (1, 0.9, 1), 14),
        lathe([(5, 0), (10, 12), (22, 28), (34, 40)], 'brass', 26, 3).rot(90, 0, 0).mv(0, 0, 8),
        lathe([(4, 0), (9, 12), (21, 28), (32, 38)], 'copper', 26, 3).rot(90, 0, 0).mv(0, 0, 10).sc(0.88, 0.88, 1.0),
        torus(34, 2.2, 'glow', 30, 6, 'x').mv(0, 0, 48), torus(24, 1.4, 'ivory', 24, 6, 'x').mv(0, 0, 36),
        sphere(6, 'glow', n=8).mv(0, 0, 30),
        box(4.5, 52, 4.5, 'brass').mv(-9, 34, -6), box(4.5, 52, 4.5, 'brass').mv(9, 34, -6),
        torus(9, 1.5, 'brass', 16, 6, 'z').mv(0, 8, -6)))
    head.add(Piece('muzzle', (0, 0, 52))); body.add(head); base.add(body)
    return base


def ty_earplug():
    base = Piece('base', mesh=merge(
        lathe([(8, 0), (6, 10), (4, 30), (4, 50)], 'bronze', 14, 3),
        legs(5, 5, 24, 22, 2, 'brass', 20, 1.0, 2.6, y0=6),
        bands(lambda y: 7 - 3 * y / 50 + 0.8, [8, 20, 34], 'brass')))
    flange = lambda r, h, m: lathe([(0.8, 0), (r * 0.9, h * 0.15), (r, h * 0.5), (r * 0.45, h * 0.9), (0.8, h)], m, 20, 3)
    head = Piece('head', (0, 50, 0), merge(
        flange(15, 14, 'wax'), flange(12.5, 14, 'wax').mv(0, 11, 0), flange(9.5, 13, 'wax').mv(0, 21, 0),
        sphere(6.5, 'wax', n=10).mv(0, 36, 0), sphere(2.4, 'glow', n=8).mv(0, 41, 0),
        ring_of(lambda i: sphere(1.7, 'glow', n=6), 8, 15.5, 5, 0, False)))
    dish = Piece('dish', (0, 12, 0), merge(torus(26, 1.2, 'brass', 36, 6), torus(22, 0.8, 'glow', 30, 6),
                                           ring_of(lambda i: tube((0, 0, 0), (0, 9, 0), 1.0, 1.0, 'brass', 5), 6, 26, 0, 0, False)))
    head.add(dish); base.add(head)
    return base

# ======================================================================================
# MIASMA
# ======================================================================================
def mi_cultivar():
    base = Piece('base', mesh=merge(
        sphere(12, 'bulb', (1, 0.95, 1), 16).mv(0, 24, -2), sphere(7, 'moss', (1, 0.7, 1), 12).mv(0, 14, -1),
        sphere(5, 'spore', n=10).mv(0, 29, 9), sphere(2.4, 'dark', n=8).mv(0, 29, 13),
        legs(6, 5, 14, 12, 19, 'stem', 0, 0.7, 2.2, y0=17), ring_of(lambda i: sphere(2, 'pollen', n=6), 6, 14.5, -1, 0, False),
        limb([(-5, 32, -6), (-12, 40, -10), (-15, 48, -6)], 2, 0.8, 'leaf', 5), limb([(5, 32, -6), (12, 40, -10), (15, 48, -6)], 2, 0.8, 'leaf', 5)))
    petals = lambda r, h, m: ring_of(lambda i: sphere(1, m, (4.2, 1.1, 10), 10).rot(-35, 0, 0).mv(0, 0, 0), 8, r, 0, 0, True)
    rings = Piece('rings', (0, 30, -2), merge(petals(8, 1, 'petal'), petals(8, 1, 'petal2').rot(0, 22, 0).mv(0, 3, 0),
                                              torus(20, 0.8, 'magenta', 30, 6)))
    nano = Piece('nano', (0, 10, 13), merge(limb([(0, 4, -6), (0, 0, 0), (0, -2, 6)], 2, 0.8, 'stem', 5), sphere(2, 'pollen', n=8).mv(0, -2, 7)))
    base.add(rings, nano); return base


def mi_pitcher():
    R = 56
    base = Piece('base', mesh=merge(ground_collar(R, 9, 'moss'), legs(8, R * 0.7, R * 1.2, 20, 2, 'leaf', 10, 1.2, 3.0, y0=8)))
    base.add(Piece('lidL', (-R * 0.92, 6, 0), half_lid(-1, R * 0.92, 4, 'leaf', 'purple')),
             Piece('lidR', (R * 0.92, 6, 0), half_lid(1, R * 0.92, 4, 'leaf', 'purple')))
    body = Piece('body', mesh=merge(
        lathe([(20, 0), (14, 12), (10, 40), (9, 60), (12, 72)], 'stem', 18, 3),
        legs(4, 12, 34, 16, 26, 'purple', 45, 1.0, 2.4, y0=30),
        ring_of(lambda i: sphere(2.4, 'pollen', n=6), 5, 11, 46, 0, False)))
    urn = merge(lathe([(0.5, 0), (14, 8), (22, 28), (18, 52), (14, 62)], 'moss', 24, 3),
                bands(lambda y: 21 if y > 20 else 15, [20, 34], 'purple'),
                ring_of(lambda i: sphere(2.6, 'petal', (1, 1, 1), 6), 9, 21.5, 26, 0, False),
                torus(14.5, 3.0, 'purple', 24, 8).mv(0, 62, 0),
                disc(13, 'magenta', 22, 60.5),
                sphere(20, 'leaf', (1.3, 0.28, 1.0), 12).mv(0, 66, -20).rot(40, 0, 0))
    head = Piece('head', (0, 88, 0), urn.mv(0, -12, 0).rot(38, 0, 0).sc(1.1))
    head.add(Piece('muzzle', (0, 49, 42))); body.add(head); base.add(body)
    return base


def mi_anosmia():
    base = Piece('base', mesh=merge(
        lathe([(8, 0), (5.5, 12), (4, 36), (4.5, 62)], 'stem', 14, 3),
        legs(5, 5, 24, 20, 2, 'leaf', 18, 1.0, 2.6, y0=6), bands(lambda y: 6, [18, 36, 52], 'purple'),
        ring_of(lambda i: sphere(1, 'petal', (3.5, 0.9, 9), 8).rot(-20, 0, 0), 4, 5, 8, 0, True)))
    head = Piece('head', (0, 72, 0), merge(
        sphere(15, 'bulb', (1, 0.95, 1), 16),
        ring_of(lambda i: sphere(2.2, 'dark', (1, 1, 0.5), 6), 9, 13.5, 3, 0, True),
        ring_of(lambda i: sphere(1.9, 'dark', (1, 1, 0.5), 6), 7, 10.5, 9, 20, True),
        sphere(5, 'spore', n=8).mv(0, 14, 0), sphere(11, 'petal2', (1, 0.5, 1), 12).mv(0, -10, 0)))
    dish = Piece('dish', (0, 4, 0), merge(torus(24, 1.2, 'petal', 34, 6), ring_of(lambda i: sphere(2.8, 'spore', n=8), 8, 24, 0, 0, False),
                                          ring_of(lambda i: sphere(1, 'petal', (2, 0.6, 6), 6), 12, 19, -1, 0, True)))
    head.add(dish); base.add(head)
    return base

# ======================================================================================
# HAPTIC
# ======================================================================================
def ha_thumb():
    body = merge(sphere(15, 'navy', (1.2, 0.7, 1), 16).mv(0, 22, -3),
                 sphere(9, 'slate', (1.1, 0.5, 0.8), 12).mv(0, 30, -3),
                 bands(10, [], 'coral'),
                 limb([(0, 22, 8), (0, 28, 18), (0, 36, 24), (0, 44, 26)], 6.5, 4.6, 'skin', 10),
                 sphere(4.8, 'nail', (1.0, 0.45, 1.15), 10).mv(0, 46, 27), sphere(5.6, 'skin', n=10).mv(0, 33, 20),
                 torus(10, 1.4, 'coral', 20, 6).mv(0, 22, -3),
                 limb([(-12, 20, -2), (-20, 14, 6), (-24, 5, 12), (-23, 0, 17)], 4.4, 2.2, 'skin', 8),
                 limb([(12, 20, -2), (20, 14, 6), (24, 5, 12), (23, 0, 17)], 4.4, 2.2, 'skin', 8),
                 limb([(-9, 18, -10), (-14, 10, -16), (-15, 3, -22)], 4, 2, 'skin', 8), limb([(9, 18, -10), (14, 10, -16), (15, 3, -22)], 4, 2, 'skin', 8),
                 sphere(2.4, 'nail', (1, 0.5, 1), 6).mv(-23, 0, 18.5), sphere(2.4, 'nail', (1, 0.5, 1), 6).mv(23, 0, 18.5),
                 sphere(2.4, 'nail', (1, 0.5, 1), 6).mv(-15, 2, -23), sphere(2.4, 'nail', (1, 0.5, 1), 6).mv(15, 2, -23))
    base = Piece('base', mesh=body)
    rings = Piece('rings', (0, 22, -3), merge(torus(22, 1.2, 'glow', 34, 6), ring_of(lambda i: sphere(3, 'bone', n=8), 6, 22, 0, 0, False),
                                             torus(17, 0.8, 'team', 28, 6)))
    nano = Piece('nano', (0, 44, 31), merge(sphere(2.2, 'glow', n=8)))
    base.add(rings, nano); return base


def ha_vise():
    R = 56
    base = Piece('base', mesh=merge(ground_collar(R, 9, 'dark'), ring_of(lambda i: sphere(5.5, 'callus', (1, 0.8, 1), 8), 10, R * 1.0, 3, 0, False)))
    base.add(Piece('lidL', (-R * 0.92, 6, 0), half_lid(-1, R * 0.92, 5, 'navy', 'coral')),
             Piece('lidR', (R * 0.92, 6, 0), half_lid(1, R * 0.92, 5, 'navy', 'coral')))
    body = Piece('body', mesh=merge(
        lathe([(24, 0), (18, 14), (14, 40), (14, 62), (20, 74)], 'navy', 20, 3),
        bands(lambda y: 22 - 8 * y / 74 + 1.4, [10, 26, 42, 58], 'coral'),
        legs(5, 20, 38, 22, 34, 'tendon', 10, 1.0, 2.4, y0=30)))
    def finger(s):
        pts = [(s * 12, 4, 6), (s * 30, 12, 18), (s * 32, 20, 40), (s * 14, 24, 62)]
        return merge(limb(pts, 11, 5.5, 'navy', 10), limb(pts[:3], 11.3, 8.2, 'coral', 8),
                     sphere(5.6, 'nail', (1, 0.7, 1.5), 8).mv(s * 12, 26, 64), sphere(3.6, 'glow', n=8).mv(s * 8, 25, 66))
    head = Piece('head', (0, 90, 0), merge(
        sphere(22, 'slate', (1.2, 0.8, 1.1), 16), torus(20, 1.8, 'coral', 24, 6),
        finger(1), finger(-1), limb([(0, 6, 14), (0, 14, 32), (0, 20, 48)], 5, 2.6, 'skin', 8),
        sphere(3.2, 'glow', n=8).mv(0, 22, 52)))
    head.add(Piece('muzzle', (0, 22, 54))); body.add(head); base.add(body)
    return base


def ha_callus():
    base = Piece('base', mesh=merge(
        lathe([(12, 0), (8, 12), (6, 30), (7, 54)], 'callus', 16, 3),
        legs(6, 6, 24, 20, 3, 'skin', 10, 1.4, 3.6, y0=8),
        bands(lambda y: 10 - 3 * y / 54, [10, 24, 38], 'coral'),
        ring_of(lambda i: sphere(3, 'skin', n=6), 8, 10, 4, 0, False)))
    head = Piece('head', (0, 66, 0), merge(
        sphere(22, 'callus', (1, 0.55, 1), 16), torus(16, 1.8, 'tendon', 24, 6).mv(0, 10, 0),
        torus(11, 1.6, 'tendon', 20, 6).mv(0, 12, 0), torus(6, 1.4, 'tendon', 16, 6).mv(0, 13, 0),
        sphere(2, 'glow', n=6).mv(0, 14, 0), ring_of(lambda i: sphere(3.2, 'skin', (1, 0.6, 1), 6), 10, 22, -3, 0, False)))
    dish = Piece('dish', (0, 6, 0), merge(torus(28, 1.3, 'glow', 36, 6), torus(24, 1.0, 'team', 32, 6),
                                          ring_of(lambda i: sphere(2.6, 'bone', n=8), 8, 28, 0, 0, False)))
    head.add(dish); base.add(head)
    return base


MODELS = {
    'ch_lens': ('ch', ch_lens), 'ch_fovea': ('ch', ch_fovea), 'ch_cataract': ('ch', ch_cataract),
    'mw_loom': ('mw', mw_loom), 'mw_gullet': ('mw', mw_gullet), 'mw_mucosa': ('mw', mw_mucosa),
    'ty_conductor': ('ty', ty_conductor), 'ty_resonator': ('ty', ty_resonator), 'ty_earplug': ('ty', ty_earplug),
    'mi_cultivar': ('mi', mi_cultivar), 'mi_pitcher': ('mi', mi_pitcher), 'mi_anosmia': ('mi', mi_anosmia),
    'ha_thumb': ('ha', ha_thumb), 'ha_vise': ('ha', ha_vise), 'ha_callus': ('ha', ha_callus),
}
