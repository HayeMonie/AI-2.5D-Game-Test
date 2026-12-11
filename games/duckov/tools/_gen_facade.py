# -*- coding: utf-8 -*-
"""沿建筑四面墙布一圈水平射线：哪一格会被nelle报素的tras losblocke / 哪一段是洞。"""
import io

OUT = r"D:\GodotProject\warducks\_rays.txt"
Y = 1.05

# SM_Shop_01_Wall 的世界包围盒
X0, X1 = 256.50, 268.64
Z0, Z1 = -534.22, -523.91
PAD = 3.0
STEP = 0.25

lines = []


def add(tag, a, b):
    lines.append("%s|%.2f,%.2f,%.2f|%.2f,%.2f,%.2f\n" % (tag, a[0], a[1], a[2], b[0], b[1], b[2]))


x = X0
while x <= X1:
    add("N@%.2f" % x, (x, Y, Z1 + PAD), (x, Y, Z1 - PAD))     # 北侧由外向内
    add("S@%.2f" % x, (x, Y, Z0 - PAD), (x, Y, Z0 + PAD))     # 南侧由外向内
    x += STEP

z = Z0
while z <= Z1:
    add("W@%.2f" % z, (X0 - PAD, Y, z), (X0 + PAD, Y, z))     # 西侧由外向内
    add("E@%.2f" % z, (X1 + PAD, Y, z), (X1 - PAD, Y, z))     # 东侧由外向内
    z += STEP

with io.open(OUT, "w", encoding="utf-8") as g:
    g.writelines(lines)
print("射线 %d 条 -> %s" % (len(lines), OUT))
