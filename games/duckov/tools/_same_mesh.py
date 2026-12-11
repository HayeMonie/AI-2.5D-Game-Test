# -*- coding: utf-8 -*-
"""同一个网格文件被哪些实例引用：名字 + 世界 AABB。

用法: python _same_mesh.py <网格文件名片段>
"""
import io, os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
sys.stdout.reconfigure(encoding="utf-8")
import _tscn as T
import _around as A

FRAG = sys.argv[1]


def xf_apply(xf, p):
    return (xf[0] * p[0] + xf[1] * p[1] + xf[2] * p[2] + xf[3],
            xf[4] * p[0] + xf[5] * p[1] + xf[6] * p[2] + xf[7],
            xf[8] * p[0] + xf[9] * p[1] + xf[10] * p[2] + xf[11])


n = 0
for path in T.order:
    node = T.nodes[path]
    if not node["mesh"] or FRAG not in os.path.basename(node["mesh"]):
        continue
    base = os.path.basename(node["mesh"])
    mm = A.mesh_minmax(base)
    if mm is None:
        print("  %-30s (%-28s) 读不到网格" % (node["name"], base))
        continue
    xf = T.world_xf(path)
    lo, hi = mm
    xs, ys, zs = [], [], []
    for cx in (lo[0], hi[0]):
        for cy in (lo[1], hi[1]):
            for cz in (lo[2], hi[2]):
                q = xf_apply(xf, (cx, cy, cz))
                xs.append(q[0]); ys.append(q[1]); zs.append(q[2])
    n += 1
    print("  %-30s xf=%s" % (node["name"], ["%.3f" % v for v in xf]))
    print("        AABB x[%.2f..%.2f] y[%.2f..%.2f] z[%.2f..%.2f]" % (
        min(xs), max(xs), min(ys), max(ys), min(zs), max(zs)))
print("共 %d 个实例引用 %s" % (n, FRAG))
