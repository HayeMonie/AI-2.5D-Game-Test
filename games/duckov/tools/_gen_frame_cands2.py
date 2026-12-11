# -*- coding: utf-8 -*-
"""玩家一屏能看见的"墙面类"实例候选：不管烘焙时怎么分类，只要几何上像墙就收进来。"""
import io, os, re, sys, math
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import _tscn as T
import _around as A

PX, PZ, R = 260.8, -523.6, 60.0
EX = re.compile(r"(?i)(col_|trigger|fowblock|navmesh|occluder|lod_|decal|invisible|blocker)")
DOOR = re.compile(r"(?i)(^|[^a-z])(door|gate|shutter)")
WIN = re.compile(r"(?i)window|windnow|glass|blinds|curtain")

boxes = A.all_boxes()
out = []
for x0, y0, z0, x1, y1, z1, name, base in boxes:
    nm = base[:-4].split(" @")[0]
    if EX.search(nm):
        continue
    sx, sy, sz = x1 - x0, y1 - y0, z1 - z0
    cx, cy, cz = (x0 + x1) / 2, (y0 + y1) / 2, (z0 + z1) / 2
    if absf := math.hypot(cx - PX, cz - PZ) > R:
        continue
    # 像墙：够高（>=1.2 m）、某一方向够长（>=1.2 m）、另一个方向薄（<=0.9 m），
    # 或者干脆是一整栋房子的外壳（水平 >= 6 m 且高 >= 2 m）
    thin = min(sx, sz)
    wide = max(sx, sz)
    wall_like = sy >= 1.2 and wide >= 1.2 and thin <= 0.9
    shell_like = wide >= 6.0 and sy >= 2.0
    if not (wall_like or shell_like):
        continue
    if y1 < 0.9 or y0 > 2.4:
        continue
    kind = "door" if DOOR.search(nm) else ("win" if WIN.search(nm) else "wall")
    out.append((math.hypot(cx - PX, cz - PZ), name, nm, kind,
                x0, y0, z0, x1, y1, z1))

out.sort()
path = r"D:\GodotProject\warducks\_frame_cands.txt"
with io.open(path, "w", encoding="utf-8") as g:
    for d, name, nm, kind, x0, y0, z0, x1, y1, z1 in out:
        g.write("%s|%s|%s|%.2f,%.2f,%.2f|%.2f,%.2f,%.2f\n" % (
            name, nm, kind, x0, y0, z0, x1, y1, z1))
print("候选 %d -> %s" % (len(out), path))
for d, name, nm, kind, x0, y0, z0, x1, y1, z1 in out[:12]:
    print("  d=%5.1f %-30s %-26s x[%.1f..%.1f] y[%.1f..%.1f] z[%.1f..%.1f]" % (
        d, name[:30], nm[:26], x0, x1, y0, y1, z0, z1))
