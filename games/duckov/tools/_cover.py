# -*- coding: utf-8 -*-
"""找"墙体几何穿过门洞"的实例对：门被人高范围内的结构面片横向穿过。

判据：两者 XZ 盒相交、y 区间在人的高度（0.1~2.1 m）上重叠，
门中心到结构体表面的距离很近（说明门是在墙体上开的），
再按"是否在玩家视野附近"筛一遍。
"""
import io, os, re, sys, math
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import _tscn as T
import _around as A

EX = re.compile(r"(?i)(col_|trigger|fowblock|navmesh|occluder|lod_|decal|invisible|blocker)")
DOOR = re.compile(r"(?i)(^|[^a-z])(door|gate|shutter)")
WIN = re.compile(r"(?i)window|windnow|glass|blinds|curtain")
STRUCT = re.compile(r"(?i)terrain|road|floor|ground|stair|step|bridge|plat|wall|build|house|roof")

Y_LO, Y_HI = 0.15, 2.10

boxes = A.all_boxes()
print("boxes", len(boxes))

doors = []
walls = []
for x0, y0, z0, x1, y1, z1, name, base in boxes:
    nm = base[:-4].split(" @")[0]
    if EX.search(nm):
        continue
    if DOOR.search(nm):
        doors.append((x0, y0, z0, x1, y1, z1, name, nm))
    elif WIN.search(nm):
        continue
    elif STRUCT.search(nm):
        walls.append((x0, y0, z0, x1, y1, z1, name, nm))

print("doors", len(doors), "walls", len(walls))


def gap_xz(dx0, dz0, dx1, dz1, wx0, wz0, wx1, wz1):
    """XZ 盒的水平间距：相交返回 0"""
    gx = 0.0
    if dx1 < wx0:
        gx = wx0 - dx1
    elif wx1 < dx0:
        gx = dx0 - wx1
    gz = 0.0
    if dz1 < wz0:
        gz = wz0 - dz1
    elif wz1 < dz0:
        gz = dz0 - wz1
    return math.hypot(gx, gz)


hits = []
for d in doors:
    dx0, dy0, dz0, dx1, dy1, dz1, dn, dnm = d
    dcx, dcz = (dx0 + dx1) * 0.5, (dz0 + dz1) * 0.5
    for w in walls:
        wx0, wy0, wz0, wx1, wy1, wz1, wn, wnm = w
        if wx1 < dx0 - 1.0 or wx0 > dx1 + 1.0 or wz1 < dz0 - 1.0 or wz0 > dz1 + 1.0:
            continue
        # y 要覆盖人的通行高度
        oy = min(dy1, wy1) - max(dy0, wy0)
        if oy < 0.8:
            continue
        g = gap_xz(dx0, dz0, dx1, dz1, wx0, wz0, wx1, wz1)
        if g > 0.35:
            continue
        hits.append((g, d, w))

print("pairs", len(hits))
hits.sort(key=lambda t: t[0])

PX, PZ = 260.8, -523.6
for g, d, w in hits:
    dx0, dy0, dz0, dx1, dy1, dz1, dn, dnm = d
    wx0, wy0, wz0, wx1, wy1, wz1, wn, wnm = w
    if math.hypot((dx0 + dx1) * 0.5 - PX, (dz0 + dz1) * 0.5 - PZ) > 45.0:
        continue
    print("gap=%.2f  door=%-30s[%6.2f..%6.2f,%6.2f..%6.2f]  wall=%-34s[%7.2f..%7.2f,%8.2f..%8.2f] y[%.2f..%.2f]" % (
        g, dn, dx0, dx1, dz0, dz1, wn, wx0, wx1, wz0, wz1, wy0, wy1))
