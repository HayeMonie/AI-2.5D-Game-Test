# -*- coding: utf-8 -*-
"""玩家附近的"看着像墙、但被烘成 prop 所以没碰撞"的实例。

bake_level.gd 的规则：名字不含 Structural 关键词的，只有最大边 >= 3 m 才保留碰撞。
所以 3 m 以内的墙面/挡板/隔墙会100%没有碰撞体 —— 正好就是"看得见走得穿"。
"""
import io, math, collections

PX, PZ = 260.8, -523.6
R = 40.0

rows = []
with io.open(r"D:\GodotProject\warducks\_nocollision.txt", encoding="utf-8") as f:
    for line in f:
        p = line.rstrip("\n").split("|")
        if len(p) < 4 or p[0] != "prop":
            continue
        c = [float(v) for v in p[2].split(",")]
        s = [float(v) for v in p[3].split(",")]
        rows.append((math.hypot(c[0] - PX, c[2] - PZ), p[1], c, s))

rows.sort()
print("玩家 %.0f m 内没有碰撞的 prop：%d 个" % (R, sum(1 for r in rows if r[0] <= R)))
print()
print("== 看着像墙/挡板/隔断的（高 >= 1.4 m，有一边厚 <= 0.9 m）==")
for d, nm, c, s in rows:
    if d > R:
        break
    h = s[1]
    thin = min(s[0], s[2])
    wide = max(s[0], s[2])
    if h >= 1.4 and thin <= 0.9 and wide >= 1.0:
        print("  d=%5.1f %-34s 位置=%.1f,%.1f,%.1f 尺寸=%.2f,%.2f,%.2f" % (
            d, nm[:34], c[0], c[1], c[2], s[0], s[1], s[2]))
