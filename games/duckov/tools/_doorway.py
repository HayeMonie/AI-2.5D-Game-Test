# -*- coding: utf-8 -*-
"""对每个门洞做"里面有没有实体几何"的排查。

做法：门的存在一定伴随一个通行盒（贴着门扇面，人高 0.15~2.05 m）。
凡是 AABB 跟这个盒子相交的实例都可能是"堵在门口的东西"，
再逐个读它的 OBJ 顶点，看有没有三角形真的落进盒子里
（AABB 相交不算，整栋楼的外壳 AABB 当然罩得住门洞）。
"""
import io, os, re, sys, math
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import _tscn as T
import _around as A

PX, PZ = 260.8, -523.6
RADIUS = 45.0
EX = re.compile(r"(?i)(col_|trigger|fowblock|navmesh|occluder|lod_|decal|invisible|blocker)")
DOOR = re.compile(r"(?i)(^|[^a-z])(door|gate|shutter)")
WIN = re.compile(r"(?i)window|windnow|glass|blinds|curtain")
STRUCT = re.compile(r"(?i)terrain|road|floor|ground|stair|step|bridge|plat|wall|build|house|roof")

VERTS = {}


def verts_of(base):
    if base in VERTS:
        return VERTS[base]
    path = os.path.join(A.MESH_DIR, base)
    vs = []
    fs = []
    if os.path.exists(path):
        with io.open(path, "r", encoding="utf-8", errors="ignore") as f:
            for line in f:
                if line.startswith("v "):
                    p = line.split()
                    try:
                        vs.append((float(p[1]), float(p[2]), float(p[3])))
                    except ValueError:
                        pass
                elif line.startswith("f "):
                    p = line.split()[1:]
                    try:
                        fs.append(tuple(int(t.split("/")[0]) - 1 for t in p))
                    except ValueError:
                        pass
    VERTS[base] = (vs, fs)
    return VERTS[base]


boxes = A.all_boxes()
doors = []
others = []
for box in boxes:
    x0, y0, z0, x1, y1, z1, name, base = box
    nm = base[:-4].split(" @")[0]
    cx, cz = (x0 + x1) / 2, (z0 + z1) / 2
    if EX.search(nm) or WIN.search(nm):
        continue
    rec = (nm, name, base, (x0, y0, z0, x1, y1, z1), (cx, cz))
    if DOOR.search(nm):
        if math.hypot(cx - PX, cz - PZ) <= RADIUS:
            doors.append(rec)
    else:
        others.append(rec)

print("门 %d 个（半径 %.0f m），其它实例 %d 个" % (len(doors), RADIUS, len(others)))


def inside(v, lo, hi):
    return all(lo[i] <= v[i] <= hi[i] for i in range(3))


for nm, name, base, b, centre in doors:
    x0, y0, z0, x1, y1, z1 = b
    # 通行盒：门扇盒在 y 方向抬到人高，水平方向留 0.15 余量
    lo = (min(x0, x1) - 0.15, 0.15, min(z0, z1) - 0.15)
    hi = (max(x0, x1) + 0.15, 2.05, max(z0, z1) + 0.15)
    blockers = []
    for nm2, name2, base2, b2, c2 in others:
        if name2 == name:
            continue
        if (b2[0] > hi[0] or b2[3] < lo[0] or b2[2] > hi[2] or b2[5] < lo[2]
                or b2[1] > hi[1] or b2[4] < lo[1]):
            continue
        vs, fs = verts_of(base2)
        if not vs:
            continue
        # 需要这个实例的真实世界折叠：从 _tscn 拿它的世界变换
        hits = 0
        path = None
        for pth in T.order:
            if T.nodes[pth]["name"] == name2 and T.nodes[pth]["mesh"] and \
                    os.path.basename(T.nodes[pth]["mesh"]) == base2:
                path = pth
                break
        if path is None:
            continue
        xf = T.world_xf(path)
        idx = 0
        for fx, fy, fz in [(fs[i][0], fs[i][1], fs[i][2]) for i in range(len(fs))]:
            idx += 1
            if idx % 3 != 0:      # 每个面按 3 个三角形抽样一次就够
                continue
            w = [T.apply_xf(xf, vs[k]) for k in (fx, fy, fz)]
            ctri = tuple(sum(v[i] for v in w) / 3.0 for i in range(3))
            if inside(ctri, lo, hi):
                hits += 1
                if hits >= 3:
                    break
        if hits:
            kind = "struct" if STRUCT.search(nm2) else "prop"
            blockers.append((hits, nm2, name2, kind, b2))
    if blockers:
        blockers.sort(reverse=True)
        print("\n门 %s  _inode=%s 通行盒 x[%.2f..%.2f] z[%.2f..%.2f]" % (
            name, nm, lo[0], hi[0], lo[2], hi[2]))
        for hits, nm2, name2, kind, b2 in blockers[:8]:
            print("    挡住 %-28s (%s) 三角形命中 %d  盒 x[%.1f..%.1f] y[%.1f..%.1f] z[%.1f..%.1f]" % (
                nm2[:28], kind, hits, b2[0], b2[3], b2[1], b2[4], b2[2], b2[5]))
