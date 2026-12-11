# -*- coding: utf-8 -*-
"""导出所有"结构性"渲染实例（名字像地/墙/楼/屋顶 且不是门/窗/代理），
给 Godot 逐个问："你这个盒子里到底有没有静态体？"
"""
import io, os, re, sys, math
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import _tscn as T
import _around as A

EX = re.compile(r"(?i)(col_|trigger|fowblock|navmesh|occluder|lod_|decal|invisible|blocker)")
DOOR = re.compile(r"(?i)(^|[^a-z])(door|gate|shutter)")
WIN = re.compile(r"(?i)window|windnow|glass|blinds|curtain")
STRUCT = re.compile(r"(?i)terrain|road|floor|ground|stair|step|bridge|plat|wall|build|house|roof")

PX, PZ = 260.8, -523.6

boxes = A.all_boxes()
rows = []
for x0, y0, z0, x1, y1, z1, name, base in boxes:
    nm = base[:-4].split(" @")[0]
    if EX.search(nm) or DOOR.search(nm) or WIN.search(nm) or not STRUCT.search(nm):
        continue
    # 只要"像一面墙/一块楼板"的：水平伸展够大，而且高度覆盖人站的高度
    sx, sy, sz = x1 - x0, y1 - y0, z1 - z0
    if max(sx, sz) < 1.0:
        continue
    if y1 < (0.9 + 0.2) or y0 > 2.2:
        continue
    rows.append((math.hypot((x0 + x1) * 0.5 - PX, (z0 + z1) * 0.5 - PZ),
                 nm, x0, y0, z0, x1, y1, z1, name))

rows.sort()
path = r"D:\GodotProject\warducks\_struct_cands.txt"
with io.open(path, "w", encoding="utf-8") as g:
    for d, nm, x0, y0, z0, x1, y1, z1, name in rows:
        g.write("%s|%s|%.2f,%.2f,%.2f|%.2f,%.2f,%.2f\n" % (name, nm, x0, y0, z0, x1, y1, z1))
print("候选 %d -> %s" % (len(rows), path))
for d, nm, x0, y0, z0, x1, y1, z1, name in rows[:15]:
    print("  d=%6.1f %-26s 节点 %-32s x[%.1f..%.1f] y[%.1f..%.1f] z[%.1f..%.1f]" % (
        d, nm[:26], name[:32], x0, x1, y0, y1, z0, z1))
