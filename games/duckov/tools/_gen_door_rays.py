# -*- coding: utf-8 -*-
"""按门洞体检报告给每扇门生成"沿法线穿越门洞"的射线，全局排查`/可见却走过`。"""
import io, math

SRC = r"D:\GodotProject\warducks\_bake_doors.txt"
OUT = r"D:\GodotProject\warducks\_rays.txt"

rows = []
for line in io.open(SRC, encoding="utf-8"):
    p = line.rstrip("\n").split("|")
    if p[0] != "KEEP":
        continue
    name = p[1]
    pos = [float(v) for v in p[2].split(",")]
    size = [float(v) for v in p[3].split(",")]
    ya, yb = float(p[4]), float(p[5])
    if math.isnan(ya) and math.isnan(yb):
        floor = pos[1] - 0.1
    elif math.isnan(ya):
        floor = yb
    elif math.isnan(yb):
        floor = ya
    else:
        floor = min(ya, yb)
    axis_x = p[6] == "X"
    cx, cz = pos[0] + size[0] * 0.5, pos[2] + size[2] * 0.5
    top = pos[1] + size[1]
    for frac in (0.35, 0.75):
        h = floor + (min(top, floor + 2.3) - floor) * frac
        h = min(max(h, floor + 0.25), top - 0.15)
        reach = (size[0] if axis_x else size[2]) * 0.5 + 0.6
        if axis_x:
            a = (cx - reach, h, cz)
            b = (cx + reach, h, cz)
        else:
            a = (cx, h, cz - reach)
            b = (cx, h, cz + reach)
        rows.append("%s#%s|%.2f,%.2f,%.2f|%.2f,%.2f,%.2f\n" % (
            name, "X" if axis_x else "Z", a[0], a[1], a[2], b[0], b[1], b[2]))

with io.open(OUT, "w", encoding="utf-8") as g:
    g.writelines(rows)
print("门 %d 扇，射线 %d 条 -> %s" % (len(rows) // 2, len(rows), OUT))
