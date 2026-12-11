# -*- coding: utf-8 -*-
"""单条射线调试：看看同一條射线上到底有多少三角被判成相交。"""
import io, os, sys, math
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import _tscn as T
import _around as A
import _facade_cmp as F

A_ = (260.0, 1.05, -520.91)
B_ = (260.0, 1.05, -526.91)

for path in T.order:
    n = T.nodes[path]
    if n["name"] == "SM_Shop_01_Wall" and n["mesh"]:
        base = os.path.basename(n["mesh"])
        xf = T.world_xf(path)
        print("node=%s mesh=%s origin=(%.2f,%.2f,%.2f)" % (n["name"], base, xf[3], xf[7], xf[11]))
        vs, fs = F.load(base)
        print("verts=%d tris=%d" % (len(vs), len(fs)))
        lo = [1e30] * 3
        hi = [-1e30] * 3
        for v in vs:
            for i in range(3):
                lo[i] = min(lo[i], v[i])
                hi[i] = max(hi[i], v[i])
        print("local aabb lo=%s hi=%s" % (str([round(v, 2) for v in lo]), str([round(v, 2) for v in hi])))
        hits = 0
        ts = []
        for tri in fs:
            w = [T.apply_xf(xf, vs[k]) for k in tri]
            t = F.tri_ray(A_, B_, w)
            if t is not None:
                hits += 1
                ts.append(t)
        ts.sort()
        print("命中三角 %d，前 5 个 t=%s" % (hits, [round(t, 3) for t in ts[:5]]))
        # 打印世界坐标下面北立面附近的三角
        cnt = 0
        for tri in fs[:200000]:
            w = [T.apply_xf(xf, vs[k]) for k in tri]
            cz = sum(p[2] for p in w) / 3.0
            cx = sum(p[0] for p in w) / 3.0
            if -524.6 < cz < -523.2 and 259.5 < cx < 260.5:
                cnt += 1
                if cnt <= 5:
                    print("   facade tri %s" % str([tuple(round(v, 2) for v in p) for p in w]))
        print("立面附近三角 %d" % cnt)
        break
