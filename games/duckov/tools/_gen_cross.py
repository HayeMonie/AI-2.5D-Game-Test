# -*- coding: utf-8 -*-
"""生成"沿墙面逐米向内穿墙"的测试线段，直接输出 CROSS_SEG 字符串。"""
import sys

mode = sys.argv[1] if len(sys.argv) > 1 else "shop02"
segs = []
if mode == "shop02":
    # SM_Shop_02_Wall 外框：x[241.2..257.0] z[-534.3..-518.7]
    x = 241.2
    z = -534.0
    while z <= -519.0:                      # 西侧由外向内（+x）
        segs.append((238.5, z, 244.0, z))
        z += 1.0
    x = 241.5
    while x <= 256.5:                       # 南侧由外向内（-z）
        segs.append((x, -537.0, x, -532.5))
        x += 1.0
    x = 242.0
    while x <= 256.5:                       # 北侧由外向内（+z）
        segs.append((x, -516.5, x, -521.0))
        x += 1.0
elif mode == "moulder":
    # SM_Wall_Moulder3 那六段：沿 x=274，z 从 -511 到 -537
    z = -511.0
    while z >= -537.5:
        segs.append((271.5, z, 276.5, z))
        z -= 0.5
elif mode == "shop01":
    # SM_Shop_01_Wall 外框：x[256.5..268.6] z[-534.2..-523.9]
    x = 257.0
    while x <= 268.5:
        segs.append((x, -516.5, x, -521.0))     # 北侧向内
        x += 0.5
    z = -534.0
    while z <= -524.0:
        segs.append((254.8, z, 257.8, z))       # 西侧向内
        z += 0.5
    z = -534.0
    while z <= -524.0:
        segs.append((270.2, z, 267.2, z))       # 东侧向内
        z += 0.5

print(";".join("%.1f,%.1f,%.1f,%.1f" % s for s in segs))
print(len(segs), "段", file=sys.stderr)
