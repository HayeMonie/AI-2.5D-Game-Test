# -*- coding: utf-8 -*-
"""列出指定世界坐标附近的场景节点（世界 AABB）。

注意：这一关的 OBJ 顶点本身就是"烘焙到世界坐标"的（多数 transform 为单位矩阵，
平移几乎为零），所以必须按网格自身的局部 AABB 折算，不能用节点原点距离粗筛。
"""
import io, os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import _tscn as T

MESH_DIR = os.path.join(T.ROOT, "meshes")
CACHE = {}


def mesh_minmax(base):
    path = os.path.join(MESH_DIR, base)
    if not os.path.exists(path):
        return None
    lo = [1e30] * 3
    hi = [-1e30] * 3
    with io.open(path, "r", encoding="utf-8", errors="ignore") as f:
        for line in f:
            if line[0] != "v" or line[1] != " ":
                continue
            p = line.split()
            try:
                v = (float(p[1]), float(p[2]), float(p[3]))
            except (IndexError, ValueError):
                continue
            for i in range(3):
                if v[i] < lo[i]:
                    lo[i] = v[i]
                if v[i] > hi[i]:
                    hi[i] = v[i]
    if lo[0] > hi[0]:
        return None
    return tuple(lo), tuple(hi)


def all_boxes():
    boxes = []
    for path in T.order:
        n = T.nodes[path]
        if not n["mesh"]:
            continue
        base = os.path.basename(n["mesh"])
        mm = CACHE.get(base)
        if mm is None:
            mm = mesh_minmax(base)
            CACHE[base] = mm
        if mm is None:
            continue
        xf = T.world_xf(path)
        lo, hi = mm
        xs, ys, zs = [], [], []
        for cx in (lo[0], hi[0]):
            for cy in (lo[1], hi[1]):
                for cz in (lo[2], hi[2]):
                    p = T.apply_xf(xf, (cx, cy, cz))
                    xs.append(p[0]); ys.append(p[1]); zs.append(p[2])
        boxes.append((min(xs), min(ys), min(zs), max(xs), max(ys), max(zs),
                      n["name"], base))
    return boxes


if __name__ == "__main__":
    px, pz = float(sys.argv[1]), float(sys.argv[2])
    r = float(sys.argv[3]) if len(sys.argv) > 3 else 8.0
    boxes = all_boxes()
    print("boxes:", len(boxes))
    hits = []
    for x0, y0, z0, x1, y1, z1, name, base in boxes:
        cx, cz = (x0 + x1) * 0.5, (z0 + z1) * 0.5
        d = ((cx - px) ** 2 + (cz - pz) ** 2) ** 0.5
        if d > r:
            continue
        hits.append((d, name, (x0, y0, z0, x1, y1, z1), base))
    hits.sort(key=lambda t: t[0])
    for d, name, b, base in hits:
        x0, y0, z0, x1, y1, z1 = b
        print("d=%5.2f %-32s x[%7.2f..%7.2f] y[%6.2f..%6.2f] z[%8.2f..%8.2f] size=%5.2f,%5.2f,%5.2f  %s" % (
            d, name, x0, x1, y0, y1, z0, z1, x1 - x0, y1 - y0, z1 - z0, base))
