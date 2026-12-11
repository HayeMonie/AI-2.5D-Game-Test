# -*- coding: utf-8 -*-
"""沿一条水平线打射线，统计命中的墙的个数：0 个 = 实心处女地上的洞（真门洞）。

用法: python _scanline.py <轴:X|Z> <起点坐标> <终点坐标> <另一轴坐标> <高度> [步长]
  例: python _scanline.py Z -518 -534 261.75 1.0 0.25   # 沿 Z 从北往南
"""
import io, os, sys, math, re
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
sys.stdout.reconfigure(encoding="utf-8")
import _tscn as T
import _around as A

AXIS = sys.argv[1].upper()
A0 = float(sys.argv[2])
A1 = float(sys.argv[3])
OTH = float(sys.argv[4])
Y = float(sys.argv[5])
STEP = float(sys.argv[6]) if len(sys.argv) > 6 else 0.25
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


# 粗筛：整 AABB 不覆盖扫描线的实例直接跳过
lo_a, hi_a = min(A0, A1), max(A0, A1)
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
    for p in ((lo[0], lo[1], lo[2]), (hi[0], hi[1], hi[2]),
              (lo[0], hi[1], hi[2]), (hi[0], lo[1], lo[2])):
        q = xf_apply(xf, p)
        xs.append(q[0]); ys.append(q[1]); zs.append(q[2])
    if min(ys) > Y or max(ys) < Y:
        continue
    if AXIS == "Z":
        if min(zs) > hi_a or max(zs) < lo_a:
            continue
        if min(xs) > OTH or max(xs) < OTH:
            continue
    else:
        if min(xs) > hi_a or max(xs) < lo_a:
            continue
        if min(zs) > OTH or max(zs) < OTH:
            continue
    sel.append((n["name"], os.path.basename(n["mesh"]), xf))
print("扫描线 %s=%.2f..%.2f  另一轴 %.2f  y=%.2f  步 %.2f  候选实例 %d" % (
    AXIS, lo_a, hi_a, OTH, Y, STEP, len(sel)))

geoms = []
for name, base, xf in sel:
    vs, fs = load(base)
    tris = [[xf_apply(xf, vs[k]) for k in t] for t in fs]
    keep = []
    for w in tris:
        if min(p[1] for p in w) > Y or max(p[1] for p in w) < Y:
            continue
        keep.append(w)
    if keep:
        geoms.append((name, keep))

n = int((hi_a - lo_a) / STEP) + 1
src_off = 0 if A0 < A1 else hi_a - lo_a
rows = []
for i in range(n):
    a = A0 + (A1 - A0) * i / max(n - 1, 1)
    if AXIS == "Z":
        src = (OTH, Y, a if A0 < A1 else A0)
    else:
        src = (a if A0 < A1 else A0, Y, OTH)
    if AXIS == "Z":
        dst = (OTH, Y, A1)
    else:
        dst = (A1, Y, OTH)
    hits = 0
    who = {}
    for name, tris in geoms:
        c = 0
        for w in tris:
            t = tri_ray(src, dst, w)
            if t is not None and 0.0 < t <= 1.0:
                c += 1
        if c:
            who[name] = c
            hits += c
    rows.append((a, hits, who))
for a, hits, who in rows:
    bar = "#" * min(hits, 40)
    det = " ".join("%s:%d" % (k, v) for k, v in who.items())
    print("  %s=%7.2f hits=%2d %-20s %s" % (AXIS, a, hits, bar, det))
