# -*- coding: utf-8 -*-
"""查清商店北立面：墙网格上的洞口在哪、门实例的真实朝向。"""
import io, os, sys, math
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
sys.stdout.reconfigure(encoding="utf-8")
import _tscn as T
import _around as A


def load(base):
    vs, fs = [], []
    with io.open(os.path.join(A.MESH_DIR, base),
                 "r", encoding="utf-8", errors="ignore") as fi:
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


def world(node_name):
    for path in T.order:
        n = T.nodes[path]
        if n["name"] == node_name and n["mesh"]:
            return T.world_xf(path), os.path.basename(n["mesh"])
    return None, None


for nm in ("SM_Restraunt_02_Door_1_2_6", "SM_Restraunt_02_Door_1_2_26"):
    xf, base = world(nm)
    vs, fs = load(base)
    lo = [1e30] * 3
    hi = [-1e30] * 3
    cov = [[0.0] * 3 for _ in range(3)]
    cen = [0.0, 0.0, 0.0]
    for v in vs:
        for i in range(3):
            cen[i] += v[i]
    n = float(len(vs))
    cen = [c / n for c in cen]
    for v in vs:
        d = (v[0] - cen[0], v[1] - cen[1], v[2] - cen[2])
        for i in range(3):
            for j in range(3):
                cov[i][j] += d[i] * d[j]
    lv = []
    for tri in fs:
        a, b, c = (vs[k] for k in tri)
        e1 = (b[0] - a[0], b[1] - a[1], b[2] - a[2])
        e2 = (c[0] - a[0], c[1] - a[1], c[2] - a[2])
        cr = (e1[1] * e2[2] - e1[2] * e2[1], e1[2] * e2[0] - e1[0] * e2[2],
              e1[0] * e2[1] - e1[1] * e2[0])
        lv.append((cr, 0.5 * math.sqrt(cr[0] ** 2 + cr[1] ** 2 + cr[2] ** 2)))
    tot = sum(w for _, w in lv)
    ax = [0.0, 0.0, 0.0]
    for cr, w in lv:
        L = math.sqrt(cr[0] ** 2 + cr[1] ** 2 + cr[2] ** 2) or 1.0
        for i in range(3):
            ax[i] += abs(cr[i] / L) * w
    print("== %s  (%s)" % (nm, base))
    print("   xform=%s" % (xf,))
    print("   area-weighted |normal| = %.3f,%.3f,%.3f (总面 %.1f)" % (
        ax[0] / tot, ax[1] / tot, ax[2] / tot, tot))
    print("   cov diag = %.3f %.3f %.3f" % (cov[0][0], cov[1][1], cov[2][2]))

xf, base = world("SM_Shop_01_Wall")
vs, fs = load(base)
print("== SM_Shop_01_Wall (%s) tris=%d xf=%s" % (base, len(fs), xf))
# 北立面：z 最大那一面（外向准法线 +Z），统计 y<2.0 的面在 x 上的覆盖
zmax = max(v[2] for v in vs)
zmin = min(v[2] for v in vs)
print("   local z range %.2f..%.2f" % (zmin, zmax))
for tag, zt in (("north(+Z)", zmax), ("south(-Z)", zmin)):
    inter = []
    for tri in fs:
        pts = [vs[k] for k in tri]
        zs = [p[2] for p in pts]
        ys = [p[1] for p in pts]
        if abs(max(zs) - zt) > 0.35 and abs(min(zs) - zt) > 0.35:
            continue
        if min(ys) > 2.2:
            continue
        # 只留法线接近 Z 轴的面
        a, b, c = pts
        e1 = (b[0] - a[0], b[1] - a[1], b[2] - a[2])
        e2 = (c[0] - a[0], c[1] - a[1], c[2] - a[2])
        cr = (e1[1] * e2[2] - e1[2] * e2[1], e1[2] * e2[0] - e1[0] * e2[2],
              e1[0] * e2[1] - e1[1] * e2[0])
        L = math.sqrt(cr[0] ** 2 + cr[1] ** 2 + cr[2] ** 2) or 1.0
        if abs(cr[2] / L) < 0.8:
            continue
        inter.append((min(p[0] for p in pts), max(p[0] for p in pts),
                      min(ys), max(ys), min(zs), max(zs)))
    print("  %s: %d 竖向面" % (tag, len(inter)))
    if not inter:
        continue
    iv = sorted((round(a, 2), round(b, 2)) for a, b, *_ in inter)
    merged = []
    for a, b in iv:
        if merged and a <= merged[-1][1] + 0.02:
            merged[-1][1] = max(merged[-1][1], b)
        else:
            merged.append([a, b])
    print("     x 覆盖区间: %s" % merged)
    print("     y 范围 %.2f..%.2f z 范围 %.2f..%.2f" % (
        min(i[2] for i in inter), max(i[3] for i in inter),
        min(i[4] for i in inter), max(i[5] for i in inter)))
