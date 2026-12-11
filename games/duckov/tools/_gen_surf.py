# -*- coding: utf-8 -*-
"""把候选实例的"墙面"采样点导出来：	stris 质心落在 0.3~2.1 m、法线接近水平。

Godot 侧在这些点上放小球问有没有碰撞体——球心正好在可见的表面上，
有实体就一定能交上，答不上来的就是"看得见摸不着"。
"""
import io, os, sys, math, random
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import _tscn as T
import _around as A

PX, PZ, R = 260.8, -523.6, 30.0
YLO, YHI = 0.30, 2.10
MAX_PTS = 60
OUT = r"D:\GodotProject\warducks\_wsurf.txt"


def load(path):
    vs, fs = [], []
    with io.open(path, "r", encoding="utf-8", errors="ignore") as fi:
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
    return vs, fs


def xf_of(name):
    for pth in T.order:
        n = T.nodes[pth]
        if n["name"] == name and n["mesh"]:
            return T.world_xf(pth), os.path.basename(n["mesh"])
    return None, None


def main():
    boxes = A.all_boxes()
    cands = []
    for x0, y0, z0, x1, y1, z1, name, base in boxes:
        sx, sy, sz = x1 - x0, y1 - y0, z1 - z0
        cx, cz = (x0 + x1) / 2, (z0 + z1) / 2
        if ((cx - PX) ** 2 + (cz - PZ) ** 2) ** 0.5 > R:
            continue
        thin = min(sx, sz)
        wide = max(sx, sz)
        if not (sy >= 0.9 and wide >= 1.0 and (thin <= 1.2 or wide >= 4.0)):
            continue
        cands.append(name)

    lines = []
    npts = 0
    for name in cands:
        xf, base = xf_of(name)
        if base is None:
            continue
        vs, fs = load(os.path.join(A.MESH_DIR, base))
        if not fs:
            continue
        pts = []
        step = max(1, len(fs) // 400)
        for i in range(0, len(fs), step):
            tri = fs[i]
            w = [T.apply_xf(xf, vs[k]) for k in tri]
            cy = sum(v[1] for v in w) / 3.0
            if not (YLO <= cy <= YHI):
                continue
            u = [w[1][k] - w[0][k] for k in range(3)]
            v = [w[2][k] - w[0][k] for k in range(3)]
            nx = u[1] * v[2] - u[2] * v[1]
            ny = u[2] * v[0] - u[0] * v[2]
            nz = u[0] * v[1] - u[1] * v[0]
            ln = (nx * nx + ny * ny + nz * nz) ** 0.5
            if ln < 1e-6:
                continue
            if abs(ny) / ln > 0.6:      # 太水平的（地板/天花板）不算墙面
                continue
            pts.append((sum(p[0] for p in w) / 3.0, cy, sum(p[2] for p in w) / 3.0))
            if len(pts) >= 400:
                break
        if not pts:
            continue
        random.Random(hash(name) & 0xffff).shuffle(pts)
        pts = pts[:MAX_PTS]
        npts += len(pts)
        lines.append("%s|%s|%s\n" % (name, base, ";".join(
            "%.3f,%.3f,%.3f" % (p[0], p[1], p[2]) for p in pts)))

    with io.open(OUT, "w", encoding="utf-8") as g:
        g.writelines(lines)
    print("实例 %d 个，采样点 %d -> %s" % (len(lines), npts, OUT))


main()
