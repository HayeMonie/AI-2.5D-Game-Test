# -*- coding: utf-8 -*-
"""把一面外墙打成 x(横) x y(高) 的命中图：0 或 1 = 这里已经是通的（真洞口）。

用法: python _facade_map2.py <x0> <x1> <dx> <y0> <y1> <dy> <z_from> <z_to>
"""
import io, os, sys, math, re
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
sys.stdout.reconfigure(encoding="utf-8")
import _tscn as T
import _around as A

X0, X1, DX = float(sys.argv[1]), float(sys.argv[2]), float(sys.argv[3])
Y0, Y1, DY = float(sys.argv[4]), float(sys.argv[5]), float(sys.argv[6])
Z0, Z1 = float(sys.argv[7]), float(sys.argv[8])
STR = re.compile(r"(?i)terrain|road|floor|ground|stair|step|bridge|plat|wall|build|house|roof")
EX = re.compile(r"(?i)(col_|trigger|fowblock|navmesh|occluder|lod_|decal|invisible|blocker)")


def load(base):
    vs, fs = [], []
    with io.open(os.path.join(A.MESH_DIR, base), "r", encoding="utf-8", errors="ignore") as fi:
        for line in fi:
            if line.startswith("v "):
                p = line.split()
                vs.append((float(p[1]), float(p[2]), float(p[3])))
            elif line.startswith("f "):
                p = line.split()[1:]
                idx = [int(t.split("/")[0]) - 1 for t in p]
                for i in range(1, len(idx) - 1):
                    fs.append((idx[0], idx[i], idx[i + 1]))
    return vs, fs


def xf_apply(xf, p):
    return (xf[0] * p[0] + xf[1] * p[1] + xf[2] * p[2] + xf[3],
            xf[4] * p[0] + xf[5] * p[1] + xf[6] * p[2] + xf[7],
            xf[8] * p[0] + xf[9] * p[1] + xf[10] * p[2] + xf[11])


def tri_ray(src, dst, w):
    o, d = src, (dst[0] - src[0], dst[1] - src[1], dst[2] - src[2])
    v0, v1, v2 = w
    e1 = (v1[0] - v0[0], v1[1] - v0[1], v1[2] - v0[2])
    e2 = (v2[0] - v0[0], v2[1] - v0[1], v2[2] - v0[2])
    h = (d[1] * e2[2] - d[2] * e2[1], d[2] * e2[0] - d[0] * e2[2], d[0] * e2[1] - d[1] * e2[0])
    a = e1[0] * h[0] + e1[1] * h[1] + e1[2] * h[2]
    if abs(a) < 1e-9:
        return None
    f = 1.0 / a
    s = (o[0] - v0[0], o[1] - v0[1], o[2] - v0[2])
    u = f * (s[0] * h[0] + s[1] * h[1] + s[2] * h[2])
    if u < 0.0 or u > 1.0:
        return None
    q = (s[1] * e1[2] - s[2] * e1[1], s[2] * e1[0] - s[0] * e1[2], s[0] * e1[1] - s[1] * e1[0])
    v = f * (d[0] * q[0] + d[1] * q[1] + d[2] * q[2])
    if v < 0.0 or u + v > 1.0:
        return None
    return f * (e2[0] * q[0] + e2[1] * q[1] + e2[2] * q[2])


sel = []
for path in T.order:
    n = T.nodes[path]
    if not n["mesh"] or EX.search(n["name"]):
        continue
    if STR.search(n["name"]) is None:
        continue
    mm = A.mesh_minmax(os.path.basename(n["mesh"]))
    if mm is None:
        continue
    xf = T.world_xf(path)
    lo, hi = mm
    xs, ys, zs = [], [], []
    for cx in (lo[0], hi[0]):
        for cy in (lo[1], hi[1]):
            for cz in (lo[2], hi[2]):
                q = xf_apply(xf, (cx, cy, cz))
                xs.append(q[0]); ys.append(q[1]); zs.append(q[2])
    if min(xs) > X1 or max(xs) < X0 or min(zs) > max(Z0, Z1) or max(zs) < min(Z0, Z1):
        continue
    if max(ys) < Y0 or min(ys) > Y1:
        continue
    vs, fs = load(os.path.basename(n["mesh"]))
    tris = [[xf_apply(xf, vs[k]) for k in t] for t in fs]
    sel.append((n["name"], tris))
print("候选实例: %s" % ", ".join("%s(%d)" % (nm, len(tr)) for nm, tr in sel))

ny = int((Y1 - Y0) / DY + 0.5) + 1
nx = int((X1 - X0) / DX + 0.5) + 1
print("   x =", " ".join("%.1f" % (X0 + i * DX) for i in range(nx)))
for j in range(ny - 1, -1, -1):
    y = Y0 + j * DY
    row = []
    for i in range(nx):
        x = X0 + i * DX
        src = (x, y, Z0)
        dst = (x, y, Z1)
        hits = 0
        for nm, tris in sel:
            for w in tris:
                t = tri_ray(src, dst, w)
                if t is not None and 0.0 < t <= 1.0:
                    hits += 1
        row.append(hits)
    print("y=%.2f %s" % (y, " ".join("%3d" % h for h in row)))
