# -*- coding: utf-8 -*-
"""在粗匹配结果附近做精细搜索，输出玩家世界坐标。"""
import numpy as np
from PIL import Image

SRC = r"C:\Users\adrianxia\.magiclomix\runtime\images\s-bXAGRR\image-prepared\6dfab8a583752fb48d6a232bb20995cbba4b72f812fb08c417b7fedbd4c9a10d.webp"
MAP = r"D:\GodotProject\warducks\games\duckov\art\level\map_level34.png"
MAP_X0, MAP_Z0, MAP_W, MAP_H = 60.0, -720.0, 680.0, 900.0
MAP_PZ, MAP_PX = 2250, 1700

SIDE = 176
shot = Image.open(SRC).convert("L")
W, H = shot.size
mini = np.asarray(shot.crop((W - 18 - SIDE, 18, W - 18, 18 + SIDE)), dtype=np.float32)
big = np.asarray(Image.open(MAP).convert("L"), dtype=np.float32)

# 粗结果
czoom, ccx, ccz = 1.34, 129, 1290

best = None
for zoom in np.arange(1.20, 1.50, 0.01):
    tw = int(round(SIDE / zoom))
    half = tw // 2
    for center_z in range(ccz + 65 - 40, ccz + 65 + 40, 2):
        for center_x in range(ccx + 65 - 40, ccx + 65 + 40, 2):
            c0z, c0x = center_z - half, center_x - half
            if c0z < 0 or c0x < 0 or c0z + tw > big.shape[0] or c0x + tw > big.shape[1]:
                continue
            win = np.asarray(Image.fromarray(big[c0z:c0z + tw, c0x:c0x + tw].astype(np.uint8))
                             .resize((SIDE, SIDE)), dtype=np.float32)
            w = win - win.mean()
            m = mini - mini.mean()
            den = np.sqrt((w * w).sum() * (m * m).sum())
            if den <= 0:
                continue
            score = float((w * m).sum() / den)
            if best is None or score > best[0]:
                best = (score, zoom, center_x, center_z, tw)
score, zoom, cx, cz, tw = best
print("best score=%.3f zoom=%.2f mappx=(%d,%d) tile=%d" % (score, zoom, cx, cz, tw))
wx = MAP_X0 + cx / MAP_PX * MAP_W
wz = MAP_Z0 + cz / MAP_PZ * MAP_H
print("player approx: x=%.1f z=%.1f" % (wx, wz))

# 把匹配到的窗口放大保存，肉眼比对
Image.fromarray(big[cz - tw // 2:cz - tw // 2 + tw, cx - tw // 2:cx - tw // 2 + tw].astype(np.uint8)) \
    .resize((SIDE * 2, SIDE * 2), Image.NEAREST).save(r"D:\GodotProject\warducks\games\duckov\tools\_u_match_map.png")
Image.fromarray(mini.astype(np.uint8)).resize((SIDE * 2, SIDE * 2), Image.NEAREST) \
    .save(r"D:\GodotProject\warducks\games\duckov\tools\_u_match_mini.png")
