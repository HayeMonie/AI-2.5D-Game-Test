# -*- coding: utf-8 -*-
import sys

STEP = 0.25
segs = []
z = -535.0
while z <= -518.5:                    # Shop_02 西墙：由外向内 +x
    segs.append((238.5, z, 244.5, z))
    z += STEP
x = 241.0
while x <= 257.0:                     # 南墙由外向内 -z、北墙由外向内 +z
    segs.append((x, -537.2, x, -532.0))
    segs.append((x, -516.8, x, -521.5))
    x += STEP
sys.stdout.write(";".join("%.2f,%.2f,%.2f,%.2f" % s for s in segs))
