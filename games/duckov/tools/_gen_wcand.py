# -*- coding: utf-8 -*-
"""导出玩家附近的实例清单（含 door 标记），交给 Godot 侧逐个查"这里有没有碰撞体"。"""
import io, os, re, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import _tscn as T
import _around as A

PX, PZ, R = 260.8, -523.6, 30.0
DOOR = re.compile(r"(?i)(^|[^a-z])(door|gate|shutter)")
WIN = re.compile(r"(?i)window|windnow|glass|blinds|curtain")
EX = re.compile(r"(?i)(col_|trigger|fowblock|navmesh|occluder|lod_|decal|invisible|blocker)")


def kind(nm):
    if EX.search(nm):
        return "proxy"
    if DOOR.search(nm):
        return "door"
    if WIN.search(nm):
        return "win"
    return "obj"


def main():
    boxes = A.all_boxes()
    out = []
    for x0, y0, z0, x1, y1, z1, name, base in boxes:
        sx, sy, sz = x1 - x0, y1 - y0, z1 - z0
        cx, cz = (x0 + x1) / 2, (z0 + z1) / 2
        d = ((cx - PX) ** 2 + (cz - PZ) ** 2) ** 0.5
        if d > R:
            continue
        thin = min(sx, sz)
        wide = max(sx, sz)
        # 只看能挡人的：够高、够长、还薄（墙），或者成片的板/壳
        if not (sy >= 0.9 and wide >= 1.0 and (thin <= 1.2 or wide >= 4.0)):
            continue
        nm = base[:-4].split(" @")[0]
        out.append((d, name, nm, kind(nm), x0, y0, z0, x1, y1, z1))
    out.sort()
    path = r"D:\GodotProject\warducks\_wcand.txt"
    with io.open(path, "w", encoding="utf-8") as g:
        for d, name, nm, kd, x0, y0, z0, x1, y1, z1 in out:
            g.write("%s|%s|%s|%.2f,%.2f,%.2f|%.2f,%.2f,%.2f\n" % (
                name, nm, kd, x0, y0, z0, x1, y1, z1))
    print("候选 %d -> %s" % (len(out), path))
    for d, name, nm, kd, x0, y0, z0, x1, y1, z1 in out[:10]:
        print("  d=%5.1f %-30s %-8s size=%.2f,%.2f,%.2f" % (d, name[:30], kd,
              x1 - x0, y1 - y0, z1 - z0))


main()
