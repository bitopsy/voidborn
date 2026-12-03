"""vbmesh - tiny procedural modelling kit for Voidborn units.

Builds low-poly organic meshes out of parametric surfaces, groups them in named pieces (so the
Lua scripts can animate them), writes Spring .s3o files, atlas textures and software-rendered
build pics.  Conventions: y is up, +z is the front of the unit, counter-clockwise = front face.
"""
import math, struct
import numpy as np
from PIL import Image, ImageDraw, ImageFilter

# ----------------------------------------------------------------------------------------
# mesh
# ----------------------------------------------------------------------------------------
class Mesh:
    def __init__(self, P=None, N=None, M=None, F=None):
        self.P = np.zeros((0, 3)) if P is None else P
        self.N = np.zeros((0, 3)) if N is None else N
        self.M = [] if M is None else M            # material name per vertex
        self.F = np.zeros((0, 3), dtype=np.int64) if F is None else F

    def copy(self):
        return Mesh(self.P.copy(), self.N.copy(), list(self.M), self.F.copy())

    def __add__(self, o):
        return Mesh(np.vstack([self.P, o.P]), np.vstack([self.N, o.N]), self.M + o.M,
                    np.vstack([self.F, o.F + len(self.P)]))

    # --- transforms (return new meshes) ---
    def mv(self, x=0, y=0, z=0):
        m = self.copy(); m.P += np.array([x, y, z]); return m

    def sc(self, x=1, y=None, z=None):
        y = x if y is None else y; z = x if z is None else z
        m = self.copy(); m.P *= np.array([x, y, z])
        n = m.N / np.array([x, y, z]); l = np.linalg.norm(n, axis=1, keepdims=True); l[l == 0] = 1
        m.N = n / l; return m

    def rot(self, rx=0, ry=0, rz=0):
        """degrees; applied x, then y, then z"""
        a, b, c = map(math.radians, (rx, ry, rz))
        Rx = np.array([[1, 0, 0], [0, math.cos(a), -math.sin(a)], [0, math.sin(a), math.cos(a)]])
        Ry = np.array([[math.cos(b), 0, math.sin(b)], [0, 1, 0], [-math.sin(b), 0, math.cos(b)]])
        Rz = np.array([[math.cos(c), -math.sin(c), 0], [math.sin(c), math.cos(c), 0], [0, 0, 1]])
        R = Rz @ Ry @ Rx
        m = self.copy(); m.P = m.P @ R.T; m.N = m.N @ R.T; return m

    def mat(self, name):
        m = self.copy(); m.M = [name] * len(m.P); return m


def _orient(P, N, F, A=None):
    """make normals point away from the surface's own axis (A: axis point per vertex; default the centroid)"""
    c = P.mean(0) if A is None else A
    if np.mean(np.einsum('ij,ij->i', N, P - c)) < 0:
        N = -N
    # winding: geometric normal must agree with vertex normals
    a, b, d = P[F[:, 0]], P[F[:, 1]], P[F[:, 2]]
    g = np.cross(b - a, d - a)
    vn = N[F[:, 0]] + N[F[:, 1]] + N[F[:, 2]]
    flip = np.einsum('ij,ij->i', g, vn) < 0
    F = F.copy(); F[flip] = F[flip][:, [0, 2, 1]]
    return N, F


def surface(fn, nu, nv, mat, closed=True, axisfn=None):
    """param surface fn(u,v)->xyz, u in [0,1) (around), v in [0,1]; numeric normals"""
    us = np.linspace(0, 1, nu + 1)[:-1] if closed else np.linspace(0, 1, nu + 1)
    vs = np.linspace(0, 1, nv + 1)
    nuu = len(us)
    P = np.array([[fn(u, v) for u in us] for v in vs], dtype=float)
    e = 1e-3
    Nn = np.zeros_like(P)
    for j, v in enumerate(vs):
        for i, u in enumerate(us):
            du = np.array(fn(u + e, v)) - np.array(fn(u - e, v))
            v0, v1 = max(v - e, 0), min(v + e, 1)
            dv = np.array(fn(u, v1)) - np.array(fn(u, v0))
            n = np.cross(du, dv); l = np.linalg.norm(n)
            Nn[j, i] = n / l if l > 1e-9 else 0
    # poles: borrow the neighbour ring's average direction
    for j in range(len(vs)):
        bad = np.linalg.norm(Nn[j], axis=1) < 1e-6
        if bad.any():
            jj = j + 1 if j == 0 else j - 1
            Nn[j, bad] = Nn[jj].mean(0) if np.linalg.norm(Nn[jj].mean(0)) > 1e-6 else (0, 1 if j == 0 else -1, 0)
    F = []
    wrap = closed
    for j in range(nv):
        for i in range(nuu):
            i2 = (i + 1) % nuu if wrap else i + 1
            if not wrap and i + 1 >= nuu: continue
            a, b = j * nuu + i, j * nuu + i2
            c, d = (j + 1) * nuu + i, (j + 1) * nuu + i2
            F += [[a, b, c], [b, d, c]]
    P = P.reshape(-1, 3); Nn = Nn.reshape(-1, 3); F = np.array(F, dtype=np.int64)
    # drop degenerate triangles (poles)
    ar = np.linalg.norm(np.cross(P[F[:, 1]] - P[F[:, 0]], P[F[:, 2]] - P[F[:, 0]]), axis=1)
    F = F[ar > 1e-9]
    A = None
    if axisfn is not None:
        A = np.array([[axisfn(u, v) for u in us] for v in vs], dtype=float).reshape(-1, 3)
    Nn, F = _orient(P, Nn, F, A)
    return Mesh(P, Nn, [mat] * len(P), F)


def sphere(r=1.0, mat='m', s=(1, 1, 1), n=14, lat=(0, 1)):
    """ellipsoid; lat=(v0,v1) lets you make a dome (0..0.5)"""
    def f(u, v):
        t = math.pi * (lat[0] + (lat[1] - lat[0]) * v)
        a = 2 * math.pi * u
        return (r * s[0] * math.sin(t) * math.cos(a), r * s[1] * math.cos(t), r * s[2] * math.sin(t) * math.sin(a))
    return surface(f, n, max(6, n // 2 + 1), mat, axisfn=lambda u, v: (0, 0, 0))


def lathe(profile, mat='m', n=16, smooth_steps=4):
    """revolve [(radius, y), ...] around the y axis (catmull-rom smoothed)"""
    pts = np.array(profile, dtype=float)
    def interp(v):
        k = v * (len(pts) - 1); i = min(int(k), len(pts) - 2); t = k - i
        p0 = pts[max(i - 1, 0)]; p1 = pts[i]; p2 = pts[i + 1]; p3 = pts[min(i + 2, len(pts) - 1)]
        return 0.5 * ((2 * p1) + (-p0 + p2) * t + (2 * p0 - 5 * p1 + 4 * p2 - p3) * t * t + (-p0 + 3 * p1 - 3 * p2 + p3) * t ** 3)
    def f(u, v):
        r, y = interp(v); a = 2 * math.pi * u
        return (max(r, 0) * math.cos(a), y, max(r, 0) * math.sin(a))
    return surface(f, n, (len(pts) - 1) * smooth_steps, mat, axisfn=lambda u, v: (0, f(u, v)[1], 0))


def limb(points, r0, r1, mat='m', n=7, seg=None, bulge=0.0):
    """tapered tube following a smooth path through `points` (list of xyz)"""
    pts = np.array(points, dtype=float)
    def path(t):
        k = t * (len(pts) - 1); i = min(int(k), len(pts) - 2); u = k - i
        p0 = pts[max(i - 1, 0)]; p1 = pts[i]; p2 = pts[i + 1]; p3 = pts[min(i + 2, len(pts) - 1)]
        return 0.5 * ((2 * p1) + (-p0 + p2) * u + (2 * p0 - 5 * p1 + 4 * p2 - p3) * u * u + (-p0 + 3 * p1 - 3 * p2 + p3) * u ** 3)
    def frame(t):
        e = 1e-3
        T = path(min(t + e, 1)) - path(max(t - e, 0)); T /= np.linalg.norm(T)
        ref = np.array([0, 1, 0]) if abs(T[1]) < 0.9 else np.array([1, 0, 0])
        B = np.cross(T, ref); B /= np.linalg.norm(B); Nn = np.cross(B, T)
        return B, Nn
    def f(u, v):
        c = path(v); B, Nn = frame(v)
        r = r0 + (r1 - r0) * v + bulge * math.sin(math.pi * v)
        a = 2 * math.pi * u
        return tuple(c + r * (math.cos(a) * B + math.sin(a) * Nn))
    m = surface(f, n, seg or max(3, (len(pts) - 1) * 4), mat, axisfn=lambda u, v: tuple(path(v)))
    return m


def tube(p0, p1, r0, r1, mat='m', n=8):
    return limb([p0, p1], r0, r1, mat, n, seg=2)


def torus(R=1.0, r=0.1, mat='m', n1=28, n2=8, axis='y'):
    def f(u, v):
        a = 2 * math.pi * u; b = 2 * math.pi * v
        return ((R + r * math.cos(b)) * math.cos(a), r * math.sin(b), (R + r * math.cos(b)) * math.sin(a))
    m = surface(f, n1, n2, mat, axisfn=lambda u, v: (R * math.cos(2 * math.pi * u), 0, R * math.sin(2 * math.pi * u)))
    # ring surface closes in v too: duplicate seam is fine for flat-ish shading
    if axis == 'x': m = m.rot(0, 0, 90)
    if axis == 'z': m = m.rot(90, 0, 0)
    return m


def disc(r=1.0, mat='m', n=20, y=0.0, hole=0.0):
    def f(u, v):
        a = 2 * math.pi * u; rr = hole + (r - hole) * v
        return (rr * math.cos(a), y, rr * math.sin(a))
    m = surface(f, n, 1, mat)
    # two-sided
    b = Mesh(m.P.copy(), -m.N, list(m.M), m.F[:, [0, 2, 1]].copy())
    return m + b


def box(sx=1, sy=1, sz=1, mat='m'):
    h = np.array([sx, sy, sz]) / 2
    P = []; N = []; F = []
    faces = [((1, 0, 0), (0, 1, 0), (0, 0, 1)), ((-1, 0, 0), (0, 1, 0), (0, 0, -1)),
             ((0, 1, 0), (0, 0, 1), (1, 0, 0)), ((0, -1, 0), (0, 0, -1), (1, 0, 0)),
             ((0, 0, 1), (0, 1, 0), (-1, 0, 0)), ((0, 0, -1), (0, 1, 0), (1, 0, 0))]
    for nrm, up, rt in faces:
        nrm, up, rt = map(np.array, (nrm, up, rt))
        c = nrm * h
        base = len(P)
        for sa, sb in ((-1, -1), (1, -1), (1, 1), (-1, 1)):
            P.append(c + up * h * sb + rt * h * sa); N.append(nrm)
        F += [[base, base + 1, base + 2], [base, base + 2, base + 3]]
    P = np.array(P); N = np.array(N, dtype=float); F = np.array(F)
    a, b, d = P[F[:, 0]], P[F[:, 1]], P[F[:, 2]]
    g = np.cross(b - a, d - a); flip = np.einsum('ij,ij->i', g, N[F[:, 0]]) < 0
    F[flip] = F[flip][:, [0, 2, 1]]
    return Mesh(P, N, [mat] * len(P), F)


def cone(r=1.0, h=1.0, mat='m', n=10):
    return lathe([(r, 0), (r * 0.5, h * 0.5), (0.001, h)], mat, n, 3)


def cyl(r=1.0, h=1.0, mat='m', n=12, r2=None):
    r2 = r if r2 is None else r2
    return lathe([(0.001, 0), (r, 0.001 * h), (r2, h - 0.001 * h), (0.001, h)], mat, n, 1)


def merge(*ms):
    out = Mesh()
    for m in ms: out = out + m
    return out


def ring_of(mesh_fn, count, radius, y=0.0, phase=0.0, face_out=True):
    """place `count` copies of mesh_fn(i) around the y axis"""
    out = Mesh()
    for i in range(count):
        a = phase + 360.0 * i / count
        m = mesh_fn(i)
        if face_out: m = m.rot(0, -a + 90, 0)
        ar = math.radians(a)
        out = out + m.mv(radius * math.cos(ar), y, radius * math.sin(ar))
    return out

# ----------------------------------------------------------------------------------------
# pieces & s3o
# ----------------------------------------------------------------------------------------
class Piece:
    def __init__(self, name, off=(0, 0, 0), mesh=None, children=None):
        if isinstance(off, Mesh): off, mesh = (0, 0, 0), off
        self.name = name; self.off = tuple(off)
        self.mesh = mesh if mesh is not None else Mesh()
        self.children = children or []

    def add(self, *ps):
        self.children += list(ps); return self

    def all(self):
        yield self
        for c in self.children:
            yield from c.all()


class Atlas:
    """8x8 cells of 32px.  A material is a flat colour + glow + team flag."""
    CELL = 32; GRID = 8

    def __init__(self, tex_name):
        self.tex_name = tex_name
        self.mats = {}     # name -> (rgb, glow(0..1), team(0/1), spec)

    def add(self, name, rgb, glow=0.0, team=0, spec=0.35):
        assert len(self.mats) < self.GRID ** 2
        self.mats[name] = (tuple(rgb), glow, team, spec)
        return self

    def index(self, name):
        return list(self.mats).index(name)

    def uv(self, name):
        i = self.index(name)
        return ((i % self.GRID + 0.5) / self.GRID, (i // self.GRID + 0.5) / self.GRID)

    def save(self, folder):
        W = self.CELL * self.GRID
        t1 = Image.new('RGBA', (W, W), (40, 40, 48, 0)); t2 = Image.new('RGBA', (W, W), (0, 90, 0, 255))
        rng = np.random.RandomState(7)
        for n, (rgb, glow, team, spec) in self.mats.items():
            i = self.index(n); x0 = (i % self.GRID) * self.CELL; y0 = (i // self.GRID) * self.CELL
            c = np.zeros((self.CELL, self.CELL, 4), dtype=np.uint8)
            noise = rng.randint(-5, 6, (self.CELL, self.CELL, 1))
            c[..., :3] = np.clip(np.array(rgb) + noise, 0, 255); c[..., 3] = 255 if team else 0
            t1.paste(Image.fromarray(c, 'RGBA'), (x0, y0))
            d = np.zeros((self.CELL, self.CELL, 4), dtype=np.uint8)
            d[..., 0] = int(255 * glow); d[..., 1] = int(255 * spec); d[..., 2] = 0; d[..., 3] = 255
            t2.paste(Image.fromarray(d, 'RGBA'), (x0, y0))
        t1.save(f'{folder}/{self.tex_name}_tex1.png'); t2.save(f'{folder}/{self.tex_name}_tex2.png')


def write_s3o(path, root, atlas):
    buf = bytearray(52)
    def add(b):
        off = len(buf); buf.extend(b); return off
    # absolute bounds for the header
    allv = []
    def collect(p, o):
        a = (o[0] + p.off[0], o[1] + p.off[1], o[2] + p.off[2])
        if len(p.mesh.P): allv.append(p.mesh.P + np.array(a))
        for c in p.children: collect(c, a)
    collect(root, (0, 0, 0))
    V = np.vstack(allv); lo, hi = V.min(0), V.max(0); mid = (lo + hi) / 2
    radius = float(np.max(np.linalg.norm(V - mid, axis=1))); height = float(hi[1])

    def emit(p):
        kids = [emit(c) for c in p.children]
        name_off = add(p.name.encode() + b'\0')
        m = p.mesh
        n = len(m.P)
        v_off = len(buf)
        if n:
            uv = np.array([atlas.uv(x) for x in m.M], dtype='<f4')
            arr = np.hstack([m.P, m.N, uv]).astype('<f4')
            buf.extend(arr.tobytes())
        t_off = len(buf)
        if n:
            buf.extend(m.F.astype('<u4').reshape(-1).tobytes())
        ch_off = len(buf)
        for k in kids: buf.extend(struct.pack('<I', k))
        off = len(buf)
        buf.extend(struct.pack('<10I3f', name_off, len(kids), ch_off, n, v_off if n else 0, 0, 0,
                               len(m.F) * 3 if n else 0, t_off if n else 0, 0, *p.off))
        return off
    root_off = emit(root)
    t1 = add((atlas.tex_name + '_tex1.png').encode() + b'\0')
    t2 = add((atlas.tex_name + '_tex2.png').encode() + b'\0')
    buf[0:12] = b'Spring unit\0'
    struct.pack_into('<I5f4I', buf, 12, 0, radius, height, *mid, root_off, 0, t1, t2)
    open(path, 'wb').write(buf)
    return dict(radius=radius, height=height, mid=tuple(mid), pieces=[p.name for p in root.all()],
                tris=int(sum(len(p.mesh.F) for p in root.all())))

# ----------------------------------------------------------------------------------------
# software renderer (build pics / previews)
# ----------------------------------------------------------------------------------------
def render(root, atlas, size=128, border=(220, 190, 90), bg=(20, 16, 34), yaw=35, pitch=22, ss=3,
           fit=None, state=None, border_px=2, skip=()):
    """z-buffered, flat+smooth shaded orthographic render of a piece tree; state: {pieceName:(dx,dy,dz)}"""
    state = state or {}
    tris = []; extent = []
    def collect(p, o):
        a = np.array(o) + np.array(p.off) + np.array(state.get(p.name, (0, 0, 0)))
        if len(p.mesh.P):
            extent.append(p.mesh.P + a)                  # framing always uses the whole model
            if p.name not in skip:
                tris.append((p.mesh.P + a, p.mesh.N, p.mesh.M, p.mesh.F))
        for c in p.children: collect(c, a)
    collect(root, (0, 0, 0))
    Y = math.radians(yaw + 180); X = math.radians(pitch)   # +z is the unit's front: look at it from the front
    Ry = np.array([[math.cos(Y), 0, math.sin(Y)], [0, 1, 0], [-math.sin(Y), 0, math.cos(Y)]])
    Rx = np.array([[1, 0, 0], [0, math.cos(X), -math.sin(X)], [0, math.sin(X), math.cos(X)]])
    R = Rx @ Ry
    allP = np.vstack(extent) @ R.T
    lo, hi = allP.min(0), allP.max(0)
    S = size * ss
    sc = (S * 0.84) / max(hi[0] - lo[0], hi[1] - lo[1]) if fit is None else fit * ss
    cx = (lo[0] + hi[0]) / 2; cy = (lo[1] + hi[1]) / 2
    img = np.zeros((S, S, 3)); img[:] = np.array(bg)
    zb = np.full((S, S), 1e9)
    L = np.array([-0.45, 0.8, 0.45]); L /= np.linalg.norm(L)
    L2 = np.array([0.6, 0.2, -0.5]); L2 /= np.linalg.norm(L2)
    ys, xs = np.mgrid[0:S, 0:S]
    for P, N, M, F in tris:
        Pv = P @ R.T; Nv = N @ R.T
        sx = (Pv[:, 0] - cx) * sc + S / 2; sy = S / 2 - (Pv[:, 1] - cy) * sc - S * 0.02; sz = Pv[:, 2]
        cols = np.array([atlas.mats[m][0] for m in M], dtype=float); glow = np.array([atlas.mats[m][1] for m in M])
        Lv = R @ L; L2v = R @ L2
        lam = np.clip(Nv @ Lv, 0, 1) * 0.75 + np.clip(Nv @ L2v, 0, 1) * 0.22 + 0.28
        shade = lam[:, None] * cols * (1 - glow[:, None] * 0.6) + glow[:, None] * (cols * 0.9 + 40)
        for f in F:
            a, b, c = f
            x0, x1, x2 = sx[a], sx[b], sx[c]; y0, y1, y2 = sy[a], sy[b], sy[c]
            area = (x1 - x0) * (y2 - y0) - (x2 - x0) * (y1 - y0)
            if abs(area) < 1e-9: continue
            # back-face cull (screen y flipped => sign test)
            if area > 0: continue
            minx = max(int(min(x0, x1, x2)), 0); maxx = min(int(max(x0, x1, x2)) + 1, S - 1)
            miny = max(int(min(y0, y1, y2)), 0); maxy = min(int(max(y0, y1, y2)) + 1, S - 1)
            if minx > maxx or miny > maxy: continue
            gx = xs[miny:maxy + 1, minx:maxx + 1] + 0.5; gy = ys[miny:maxy + 1, minx:maxx + 1] + 0.5
            w0 = ((x1 - gx) * (y2 - gy) - (x2 - gx) * (y1 - gy)) / area
            w1 = ((x2 - gx) * (y0 - gy) - (x0 - gx) * (y2 - gy)) / area
            w2 = 1 - w0 - w1
            inside = (w0 >= -1e-6) & (w1 >= -1e-6) & (w2 >= -1e-6)
            if not inside.any(): continue
            z = w0 * sz[a] + w1 * sz[b] + w2 * sz[c]
            sub = zb[miny:maxy + 1, minx:maxx + 1]
            ok = inside & (z < sub)
            if not ok.any(): continue
            col = w0[..., None] * shade[a] + w1[..., None] * shade[b] + w2[..., None] * shade[c]
            sub[ok] = z[ok]
            img[miny:maxy + 1, minx:maxx + 1][ok] = col[ok]
    im = Image.fromarray(np.clip(img, 0, 255).astype(np.uint8), 'RGB').resize((size, size), Image.LANCZOS)
    d = ImageDraw.Draw(im)
    for i in range(border_px):
        d.rectangle([i, i, size - 1 - i, size - 1 - i], outline=tuple(border))
    return im
