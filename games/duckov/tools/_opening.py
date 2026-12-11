# -*- coding: utf-8 -*-
"""门洞里有没有"墙"：把每扇门自己的洞口盒收紧到只剩下开口，
再去数落在盒里的三角形面积。有面积 = 视觉上那扇门被墙糊住了。
"""
import io, os, re, sys, math
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import _tscn as T
import _around as A

PX, PZ, RADIUS = 260.8, -523.6, 45.0
DOOR = re.compile(r"(?i)(^|[^a-z])(door|gate|shutter)")
EX = re.compile(r"(?i)(col_|trigger|fowblock|navmesh|occluder|lod_|decal|invisible|blocker)")

GEOM = {}


def geom_of(base):
    if base in GEOM:
        return GEOM[base]
    vs, fs = [], []
    path = os.path.join(A.MESH_DIR, base)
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
    GEOM[base] = (vs, fs)
    return GEOM[base]


def tri_area(w):
    u = (w[1][0] - w[0][0], w[1][1] - w[0][1], w[1][2] - w[0][2])
    v = (w[2][0] - w[0][0], w[2][1] - w[0][1], w[2][2] - w[0][2])
    cx = u[1] * v[2] - u[2] * v[1]
    cy = u[2] * v[0] - u[0] * v[2]
    cz = u[0] * v[1] - u[1] * v[0]
    return 0.5 * math.sqrt(cx * cx + cy * cy + cz * cz)


boxes = A.all_boxes()
doors, others = [], []
for x0, y0, z0, x1, y1, z1, name, base in boxes:
    nm = base[:-4].split(" @")[0]
    if EX.search(nm):
        continue
    cx, cz = (x0 + x1) * 0.5, (z0 + z1) * 0.5
    rec = (nm, name, base, (x0, y0, z0, x1, y1, z1))
    if DOOR.search(nm) and math.hypot(cx - PX, cz - PZ) <= RADIUS:
        doors.append(rec)
    else:
        others.append(rec)

print("门 %d 个，其它 %d 个\n" % (len(doors), len(others)))

for nm, name, base, box in doors:
    x0, y0, z0, x1, y1, z1 = box
    lo = (min(x0, x1) - 0.05, 0.25, min(z0, z1) - 0.05)
    hi = (max(x0, x1) + 0.05, 1.95, max(z0, z1) + 0.05)

    def centroid_in(w):
        c = (sum(v[i] for v in w) / 3.0 for i in range(3))
        return True

    found = []
    for nm2, name2, base2, box2 in others:
        if name2 == name:
            continue
        if (box2[0] > hi[0] or box2[3] < lo[0] or box2[2] > hi[2] or box2[5] < lo[2]
                or box2[1] > hi[1] or box2[4] < lo[1]):
            continue
        vs, fs = geom_of(base2)
        if not vs:
            continue
        path = None
        for pth in T.order:
            n = T.nodes[pth]
            if n["name"] == name2 and n["mesh"] and os.path.basename(n["mesh"]) == base2:
                path = pth
                break
        if path is None:
            continue
        xf = T.world_xf(path)
        area = 0.0
        cnt = 0
        for tri in fs:
            w = [T.apply_xf(xf, vs[k]) for k in tri]
            c = [sum(v[i] for v in w) / 3.0 for i in range(3)]
            if not all(lo[i] <= c[i] <= hi[i] for i in range(3)):
                continue
            area += tri_area(w)
            cnt += 1
        if cnt:
            found.append((area, cnt, nm2, name2))
    found.sort(reverse=True)
    print("门 %-30s 洞口 x[%.2f..%.2f] z[%.2f..%.2f]" % (name, lo[0], hi[0], lo[2], hi[2]))
    if not found:
        print("     洞口干净")
    for area, cnt, nm2, name2 in found[:6]:
        print("     糊住 %-26s (%s) 三角形 %d 面积 %.2f m2" % (nm2[:26], name2, cnt, area))
    print()
