# -*- coding: utf-8 -*-
"""看一扇门自己的面：辈子位置 / 法线 / 面积，判断它到底"贴在哪面墙上"。"""
import io, os, sys, collections
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import _tscn as T
import _around as A

WANT = os.environ.get("DD_NAME", "SM_Restraunt_02_Door_1_2_6")


def sub(a, b):
    return (a[0] - b[0], a[1] - b[1], a[2] - b[2])


def cross(u, v):
    return (u[1] * v[2] - u[2] * v[1], u[2] * v[0] - u[0] * v[2], u[0] * v[1] - u[1] * v[0])


for path in T.order:
    n = T.nodes[path]
    if n["name"] != WANT or not n["mesh"]:
        continue
    base = os.path.basename(n["mesh"])
    xf = T.world_xf(path)
    vs, fs = [], []
    with io.open(os.path.join(A.MESH_DIR, base), "r", encoding="utf-8", errors="ignore") as fi:
        for line in fi:
            if line.startswith("v "):
                p = line.split()
                try:
                    vs.append((float(p[1]), float(p[2]), float(p[3])))
                except ValueError:
                    pass
            elif line.startswith("f "):
                p = line.split()[1:]
                try:
                    idx = [int(t.split("/")[0]) - 1 for t in p]
                except ValueError:
                    continue
                for i in range(1, len(idx) - 1):
                    fs.append((idx[0], idx[i], idx[i + 1]))
    print("%s mesh=%s 三角 %d  节点=%s" % (n["name"], base, len(fs), path))
    buckets = collections.defaultdict(lambda: [0.0, 0])
    for tri in fs:
        w = [T.apply_xf(xf, vs[k]) for k in tri]
        nv = cross(sub(w[1], w[0]), sub(w[2], w[0]))
        area = 0.5 * (nv[0] ** 2 + nv[1] ** 2 + nv[2] ** 2) ** 0.5
        cx = sum(p[0] for p in w) / 3.0
        cy = sum(p[1] for p in w) / 3.0
        cz = sum(p[2] for p in w) / 3.0
        # 法线主导分量
        ax = sorted(range(3), key=lambda i: -abs(nv[i]))[0]
        key = (round(cx, 1), round(cy, 1), round(cz, 1), "XYZ"[ax])
        b = buckets[key]
        b[0] += area
        b[1] += 1
    for key in sorted(buckets, key=lambda k: -buckets[k][0])[:12]:
        a, c = buckets[key]
        print("   中心=(%6.1f,%5.1f,%7.1f) 主轴=%s 面积=%7.2f m2 三角=%d" % (
            key[0], key[1], key[2], key[3], a, c))
    xs = [p[0] for tri in fs for p in (T.apply_xf(xf, vs[k]) for k in tri)]
    ys = [p[1] for tri in fs for p in (T.apply_xf(xf, vs[k]) for k in tri)]
    zs = [p[2] for tri in fs for p in (T.apply_xf(xf, vs[k]) for k in tri)]
    print("   包围盒 x[%.2f..%.2f] y[%.2f..%.2f] z[%.2f..%.2f]" % (
        min(xs), max(xs), min(ys), max(ys), min(zs), max(zs)))
    break
