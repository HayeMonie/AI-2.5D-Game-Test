# -*- coding: utf-8 -*-
"""单条射线：把命中的每个三角完整打出来。

用法: python _one_ray.py <节点名> <x> <y> <z0> <z1>
"""
import io, os, sys, math
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
sys.stdout.reconfigure(encoding="utf-8")
import _tscn as T
import _around as A

NM = sys.argv[1]
X = float(sys.argv[2])
Y = float(sys.argv[3])
Z0 = float(sys.argv[4])
Z1 = float(sys.argv[5])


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


for path in T.order:
    n = T.nodes[path]
    if n["name"] != NM or not n["mesh"]:
        continue
    xf = T.world_xf(path)
    vs, fs = load(os.path.basename(n["mesh"]))
    src = (X, Y, Z0)
    dst = (X, Y, Z1)
    hits = []
    for tri in fs:
        w = [xf_apply(xf, vs[k]) for k in tri]
        t = tri_ray(src, dst, w)
        if t is None or not (0.0 < t <= 1.0):
            continue
        p = (src[0] + (dst[0] - src[0]) * t,
             src[1] + (dst[1] - src[1]) * t,
             src[2] + (dst[2] - src[2]) * t)
        hits.append((p[2], p[1], w))
    hits.sort()
    print("%s (%s) tris=%d  命中 %d 个" % (NM, os.path.basename(n["mesh"]), len(fs), len(hits)))
    for z, y, w in hits:
        print("   z=%.3f y=%.3f  tri=%s" % (z, y, ["(%.2f,%.2f,%.2f)" % q for q in w]))
