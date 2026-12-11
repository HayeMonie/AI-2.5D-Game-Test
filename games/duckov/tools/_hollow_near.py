# -*- coding: utf-8 -*-
import io, math

PX, PZ = 260.8, -523.6
rows = []
with io.open(r"D:\GodotProject\warducks\_struct_hollow.txt", encoding="utf-8") as f:
    for line in f:
        p = line.rstrip("\n").split("|")
        if len(p) < 5:
            continue
        lo = [float(v) for v in p[2].split(",")]
        hi = [float(v) for v in p[3].split(",")]
        cx, cy, cz = (lo[0] + hi[0]) / 2, (lo[1] + hi[1]) / 2, (lo[2] + hi[2]) / 2
        rows.append((math.hypot(cx - PX, cz - PZ), p[0], p[1], cx, cy, cz,
                     hi[0] - lo[0], hi[1] - lo[1], hi[2] - lo[2], float(p[4])))
rows.sort()
print("疑似无碰撞体 %d 个，按离玩家排序：" % len(rows))
for d, node, mesh, cx, cy, cz, sx, sy, sz, r in rows[:30]:
    print("  d=%6.1f 节点=%-30s 网格=%-28s 位置=%.1f,%.1f,%.1f 尺寸=%.1f,%.1f,%.1f 命中比=%.2f" % (
        d, node[:30], mesh[:28], cx, cy, cz, sx, sy, sz, r))
