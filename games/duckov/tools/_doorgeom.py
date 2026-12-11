# -*- coding: utf-8 -*-
"""打印门 / 墙网格的几何主轴，判断"哪条轴是门扇的厚度方向"。"""
import io, os, sys, math
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
sys.stdout.reconfigure(encoding="utf-8")
import _tscn as T
import _around as A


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


def xf_of(name):
    for path in T.order:
        n = T.nodes[path]
        if n["name"] == name and n["mesh"]:
            return T.world_xf(path), os.path.basename(n["mesh"])
    return None, None


def jacobi_eig(m):
    """3x3 对称矩阵的雅可比特征分解，返回 (特征值, 特征向量) 从大到小"""
    a = [row[:] for row in m]
    v = [[1.0 if i == j else 0.0 for j in range(3)] for i in range(3)]
    for _ in range(60):
        off = 0.0
        p, q = 0, 1
        for i in range(3):
            for j in range(i + 1, 3):
                if abs(a[i][j]) > off:
                    off = abs(a[i][j])
                    p, q = i, j
        if off < 1e-12:
            break
        theta = 0.5 * math.atan2(2.0 * a[p][q], a[q][q] - a[p][p])
        c, s = math.cos(theta), math.sin(theta)
        for k in range(3):
            akp = a[k][p]
            akq = a[k][q]
            a[k][p] = c * akp - s * akq
            a[k][q] = s * akp + c * akq
        for k in range(3):
            apk = a[p][k]
            aqk = a[q][k]
            a[p][k] = c * apk - s * aqk
            a[q][k] = s * apk + c * aqk
        for k in range(3):
            vkp = v[k][p]
            vkq = v[k][q]
            v[k][p] = c * vkp - s * vkq
            v[k][q] = s * vkp + c * vkq
    eigs = [(a[i][i], [v[k][i] for k in range(3)]) for i in range(3)]
    eigs.sort(key=lambda t: -t[0])
    return eigs


for nm in sys.argv[1:]:
    xf, base = xf_of(nm)
    vs, fs = load(base)
    wv = [(xf[0] * p[0] + xf[1] * p[1] + xf[2] * p[2] + xf[3],
           xf[4] * p[0] + xf[5] * p[1] + xf[6] * p[2] + xf[7],
           xf[8] * p[0] + xf[9] * p[1] + xf[10] * p[2] + xf[11]) for p in vs]
    for tag, P in (("local", vs), ("world", wv)):
        cen = [sum(p[i] for p in P) / len(P) for i in range(3)]
        cov = [[sum((p[i] - cen[i]) * (p[j] - cen[j]) for p in P) / len(P)
                for j in range(3)] for i in range(3)]
        eigs = jacobi_eig(cov)
        lo = [min(p[i] for p in P) for i in range(3)]
        hi = [max(p[i] for p in P) for i in range(3)]
        print("%-34s %-5s AABB %.2f,%.2f,%.2f  主轴 std: " % (
            nm, tag, hi[0] - lo[0], hi[1] - lo[1], hi[2] - lo[2]), end="")
        for val, vec in eigs:
            print("(%.2f m) dir(%.2f,%.2f,%.2f) " % (
                math.sqrt(max(val, 0.0)) * 3.46, vec[0], vec[1], vec[2]), end="")
        print()
    # 面积加权法线：分轴统计
    ax = [0.0, 0.0, 0.0]
    tot = 0.0
    for tri in fs:
        p = [vs[k] for k in tri]
        e1 = [p[1][i] - p[0][i] for i in range(3)]
        e2 = [p[2][i] - p[0][i] for i in range(3)]
        cr = (e1[1] * e2[2] - e1[2] * e2[1], e1[2] * e2[0] - e1[0] * e2[2],
              e1[0] * e2[1] - e1[1] * e2[0])
        L = math.sqrt(cr[0] ** 2 + cr[1] ** 2 + cr[2] ** 2)
        tot += 0.5 * L
        for i in range(3):
            ax[i] += 0.5 * abs(cr[i])
    print("      面积按轴 %5.2f %5.2f %5.2f  (总 %.2f m^2)" % (ax[0], ax[1], ax[2], tot))
