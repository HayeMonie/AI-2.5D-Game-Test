# -*- coding: utf-8 -*-
"""门附近到底有没有墙、墙朝哪边：按面积加权统计附近竖直面的法线轴。

用法: python _wallnear.py <x> <z> [半径] [中心高度]
"""
import io, os, sys, math, re
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
sys.stdout.reconfigure(encoding="utf-8")
import _tscn as T
import _around as A

PX = float(sys.argv[1])
PZ = float(sys.argv[2])
R = float(sys.argv[3]) if len(sys.argv) > 3 else 2.5
PY = float(sys.argv[4]) if len(sys.argv) > 4 else 1.0
STR = re.compile(r"(?i)terrain|road|floor|ground|stair|step|bridge|plat|wall|build|house|roof")
EX = re.compile(r"(?i)(col_|trigger|fowblock|navmesh|occluder|lod_|decal|invisible|blocker)")
WIN = re.compile(r"(?i)window|windnow|glass|blinds|curtain")
DOOR = re.compile(r"(?i)(^|[^a-z])(door|gate|shutter)")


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


# 先用整体 AABB 粗筛，再逐面判距离
cands = []
for path in T.order:
    n = T.nodes[path]
    if not n["mesh"]:
        continue
    if EX.search(n["name"]):
        continue
    if DOOR.search(n["name"]) or WIN.search(n["name"]):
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
                p = xf_apply(xf, (cx, cy, cz))
                xs.append(p[0]); ys.append(p[1]); zs.append(p[2])
    if min(xs) > PX + R or max(xs) < PX - R or min(zs) > PZ + R or max(zs) < PZ - R:
        continue
    cands.append((n["name"], os.path.basename(n["mesh"]), xf))
print("候选结构 (%d): %s" % (len(cands), ", ".join(c[0] for c in cands)))

acc = {"X": 0.0, "Z": 0.0}
near = []
for name, base, xf in cands:
    vs, fs = load(base)
    for tri in fs:
        a = xf_apply(xf, vs[tri[0]])
        b = xf_apply(xf, vs[tri[1]])
        c = xf_apply(xf, vs[tri[2]])
        if min(a[1], b[1], c[1]) > PY + 2.2 or max(a[1], b[1], c[1]) < PY - 1.0:
            continue
        mx, mz = (a[0] + b[0] + c[0]) / 3.0, (a[2] + b[2] + c[2]) / 3.0
        d = math.hypot(mx - PX, mz - PZ)
        if d > R:
            continue
        e1 = (b[0] - a[0], b[1] - a[1], b[2] - a[2])
        e2 = (c[0] - a[0], c[1] - a[1], c[2] - a[2])
        cr = (e1[1] * e2[2] - e1[2] * e2[1], e1[2] * e2[0] - e1[0] * e2[2],
              e1[0] * e2[1] - e1[1] * e2[0])
        ar = 0.5 * math.sqrt(cr[0] ** 2 + cr[1] ** 2 + cr[2] ** 2)
        L = ar * 2.0 or 1.0
        ny = abs(cr[1] / L)
        if ny > 0.6:      # 只要竖面
            continue
        nx, nz = abs(cr[0] / L), abs(cr[2] / L)
        key = "X" if nx > nz else "Z"
        acc[key] += ar
        near.append((d, key, ar, name, (mx, (a[1] + b[1] + c[1]) / 3.0, mz)))
near.sort()
print("半径 %.2f m 内竖面：总面积 X轴 %.2f m^2 / Z轴 %.2f m^2 -> 主导 %s" % (
    R, acc["X"], acc["Z"], "X" if acc["X"] > acc["Z"] else "Z"))
for d, key, ar, name, p in near[:12]:
    print("   d=%.2f %s轴 %.3f m^2  %s  at (%.2f, %.2f, %.2f)" % (
        d, key, ar, name, p[0], p[1], p[2]))
