# -*- coding: utf-8 -*-
"""把一个墙面网格的四条外立面摊平成 1D 区间，找出实体墙上的洞口。

用法: python _facade_holes.py <节点名> [立面上限高度]
"""
import io, os, sys, math
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
sys.stdout.reconfigure(encoding="utf-8")
import _tscn as T
import _around as A

NAME = sys.argv[1] if len(sys.argv) > 1 else "SM_Shop_01_Wall"
YMAX = float(sys.argv[2]) if len(sys.argv) > 2 else 2.2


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


def find(name):
    for path in T.order:
        n = T.nodes[path]
        if n["name"] == name and n["mesh"]:
            return n, T.world_xf(path), os.path.basename(n["mesh"])
    return None, None, None


def apply_xf(xf, p):
    return (
        xf[0] * p[0] + xf[1] * p[1] + xf[2] * p[2] + xf[3],
        xf[4] * p[0] + xf[5] * p[1] + xf[6] * p[2] + xf[7],
        xf[8] * p[0] + xf[9] * p[1] + xf[10] * p[2] + xf[11])


node, xf, base = find(NAME)
vs, fs = load(base)
x0 = min(v[0] for v in vs)
x1 = max(v[0] for v in vs)
z0 = min(v[2] for v in vs)
z1 = max(v[2] for v in vs)
print("%s (%s) 局部 x %.2f..%.2f  z %.2f..%.2f  ymax %.2f" % (
    NAME, base, x0, x1, z0, z1, max(v[1] for v in vs)))


def unit_nrm(tri):
    a, b, c = (vs[k] for k in tri)
    e1 = (b[0] - a[0], b[1] - a[1], b[2] - a[2])
    e2 = (c[0] - a[0], c[1] - a[1], c[2] - a[2])
    cr = (e1[1] * e2[2] - e1[2] * e2[1], e1[2] * e2[0] - e1[0] * e2[2],
          e1[0] * e2[1] - e1[1] * e2[0])
    L = math.sqrt(cr[0] ** 2 + cr[1] ** 2 + cr[2] ** 2) or 1.0
    return cr[0] / L, cr[1] / L, cr[2] / L


for ai, run_i, aname, rname in ((0, 2, "X", "Z"), (2, 0, "Z", "X")):
    lo_bound = min(v[ai] for v in vs)
    hi_bound = max(v[ai] for v in vs)
    for tag, target in (("lo", lo_bound), ("hi", hi_bound)):
        ivs = []
        for tri in fs:
            nx, ny, nz = unit_nrm(tri)
            na = nx if ai == 0 else nz
            if abs(na) < 0.85:
                continue
            pts = [vs[k] for k in tri]
            pa = [p[ai] for p in pts]
            if min(abs(x - target) for x in pa) > 0.35:
                continue
            if min(p[1] for p in pts) > YMAX:
                continue
            ivs.append((min(p[run_i] for p in pts), max(p[run_i] for p in pts),
                        min(p[1] for p in pts), max(p[1] for p in pts)))
        if not ivs:
            print("  %s=%s: 无满足条件的面" % (aname, tag))
            continue
        ivs.sort()
        merged = []
        for a, b, ya, yb in ivs:
            if merged and a <= merged[-1][1] + 0.02:
                merged[-1][1] = max(merged[-1][1], b)
                merged[-1][2] = min(merged[-1][2], ya)
                merged[-1][3] = max(merged[-1][3], yb)
            else:
                merged.append([a, b, ya, yb])
        print("  %s=%s (局部%s=%.2f): 覆盖 %.2f..%.2f，%d 段" % (
            aname, tag, aname.lower(), target,
            merged[0][0], merged[-1][1], len(merged)))
        prev = None
        for m in merged:
            gap = "" if prev is None else "   <-- 缺口 %.2f..%.2f (%.2f m)" % (prev, m[0], m[0] - prev)
            print("      [%.2f..%.2f] y %.2f..%.2f%s" % (m[0], m[1], m[2], m[3], gap))
            prev = m[1]
        # 世界坐标提示
        if len(merged) > 1:
            for k in range(1, len(merged)):
                pa0 = merged[k - 1][1]
                pa1 = merged[k][0]
                if aname == "X":
                    p0 = (target, 0.0, pa0)
                    p1 = (target, 0.0, pa1)
                else:
                    p0 = (pa0, 0.0, target)
                    p1 = (pa1, 0.0, target)
                w0 = apply_xf(xf, p0)
                w1 = apply_xf(xf, p1)
                print("      缺口世界坐标 (%.2f,%.2f) -> (%.2f,%.2f)  宽 %.2f m" % (
                    w0[0], w0[2], w1[0], w1[2],
                    ((w1[0] - w0[0]) ** 2 + (w1[2] - w0[2]) ** 2) ** 0.5))
