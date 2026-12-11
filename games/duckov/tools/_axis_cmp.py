# -*- coding: utf-8 -*-
"""旧规则（世界 AABB 短轴）vs 新规则（面积加权面法线）判"门朝哪"的差异。"""
import io, os, sys, re, math
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import _tscn as T
import _around as A

DOOR = re.compile(r"(?i)(^|[^a-z])(door|gate|shutter)")
EX = re.compile(r"(?i)(col_|trigger|fowblock|navmesh|occluder|lod_|decal|invisible|blocker)")


def sub(a, b):
    return (a[0] - b[0], a[1] - b[1], a[2] - b[2])


def cross(u, v):
    return (u[1] * v[2] - u[2] * v[1], u[2] * v[0] - u[0] * v[2], u[0] * v[1] - u[1] * v[0])


rows = []
loaded = {}
for path in T.order:
    n = T.nodes[path]
    if not n["mesh"]:
        continue
    nm = os.path.basename(n["mesh"])[:-4].split(" @")[0]
    if EX.search(nm) or not DOOR.search(nm):
        continue
    xf = T.world_xf(path)
    base = os.path.basename(n["mesh"])
    if base not in loaded:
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
        loaded[base] = (vs, fs)
    vs, fs = loaded[base]
    if not fs:
        continue
    # 旧规则：世界 AABB 短轴
    xs, zs = [], []
    lo = [1e30] * 3
    hi = [-1e30] * 3
    wx = wz = 0.0
    for tri in fs:
        w = [T.apply_xf(xf, vs[k]) for k in tri]
        for v in w:
            for i in range(3):
                lo[i] = min(lo[i], v[i]); hi[i] = max(hi[i], v[i])
        nv = cross(sub(w[1], w[0]), sub(w[2], w[0]))
        wx += abs(nv[0]); wz += abs(nv[2])
    old = (hi[0] - lo[0]) <= (hi[2] - lo[2])
    new = wx > wz
    rows.append((n["name"], old, new, hi[0] - lo[0], hi[2] - lo[2], wx, wz))

flip = [r for r in rows if r[1] != r[2]]
print("门19实例 %d 个，新旧判定不一致 %d 个" % (len(rows), len(flip)))
for nm, old, new, sx, sz, wx, wz in flip[:20]:
    print("  %-32s AABB %.2f x %.2f -> 旧=%s 新=%s (面积 x%.1f z%.1f)" % (
        nm[:32], sx, sz, "X" if old else "Z", "X" if new else "Z", wx, wz))
