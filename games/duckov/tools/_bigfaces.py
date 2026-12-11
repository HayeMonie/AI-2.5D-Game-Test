# -*- coding: utf-8 -*-
"""某个节点的世界三角里，横向跨度最大的那些面（看是不是有"整面墙一个大三角"）。

用法: python _bigfaces.py <节点名> [前 N 个]
"""
import io, os, sys, math
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
sys.stdout.reconfigure(encoding="utf-8")
import _tscn as T
import _around as A

NM = sys.argv[1]
N = int(sys.argv[2]) if len(sys.argv) > 2 else 10
MODE = sys.argv[3] if len(sys.argv) > 3 else "x"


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


for path in T.order:
    n = T.nodes[path]
    if n["name"] != NM or not n["mesh"]:
        continue
    xf = T.world_xf(path)
    vs, fs = load(os.path.basename(n["mesh"]))
    rows = []
    for tri in fs:
        p = [xf_apply(xf, vs[k]) for k in tri]
        span = max(q[0] for q in p) - min(q[0] for q in p)
        a = (p[1][0] - p[0][0], p[1][1] - p[0][1], p[1][2] - p[0][2])
        b = (p[2][0] - p[0][0], p[2][1] - p[0][1], p[2][2] - p[0][2])
        cr = (a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0])
        area = 0.5 * math.sqrt(cr[0] ** 2 + cr[1] ** 2 + cr[2] ** 2)
        rows.append((span, area, p))
    if MODE == "area":
        rows.sort(key=lambda r: -r[1])
    else:
        rows.sort(key=lambda r: -r[0])
    print("%s (%s) tris=%d" % (NM, os.path.basename(n["mesh"]), len(fs)))
    for span, area, p in rows[:N]:
        print("  x跨度 %.2f 面积 %.3f  %s" % (
            span, area, " ".join("(%.2f,%.2f,%.2f)" % q for q in p)))
