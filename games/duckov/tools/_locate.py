# -*- coding: utf-8 -*-
"""从小地图反推玩家所在的世界坐标。

小地图画的是烘焙出来的正射贴图（map_level34.png，2.5 px/m），
窗口里被放大到 ~3.03 px/m（176 px 覆盖 58 m），中心就是玩家。
所以拿这一块去贴图里做一次多尺度模板匹配就能定位。
"""
import os
import numpy as np
from PIL import Image

TOOLS = r"D:\GodotProject\warducks\games\duckov\tools"
SRC = r"C:\Users\adrianxia\.magiclomix\runtime\images\s-bXAGRR\image-prepared\6dfab8a583752fb48d6a232bb20995cbba4b72f812fb08c417b7fedbd4c9a10d.webp"
MAP = r"D:\GodotProject\warducks\games\duckov\art\level\map_level34.png"

MAP_X0, MAP_Z0, MAP_W, MAP_H = 60.0, -720.0, 680.0, 900.0   # world_rect
MAP_PX, MAP_PZ = 1700, 2250
PX_PER_M = MAP_PX / MAP_W

shot = Image.open(SRC).convert("L")
W, H = shot.size
print("shot", W, H)

# 小地图：MINI_SIZE=176, MINI_LEFT=16, MINI_TOP=100（左上角 HUD 下方）
SIDE = 176
box = (16, 100, 16 + SIDE, 100 + SIDE)
mini = np.asarray(shot.crop(box), dtype=np.float32)
mini.tofile(os.path.join(TOOLS, "_mini_raw.bin"))
Image.fromarray(mini.astype(np.uint8)).save(os.path.join(TOOLS, "_u_mini_exact.png"))
print("minimap box", box, "mean", mini.mean())

mp = Image.open(MAP).convert("L")
big = np.asarray(mp, dtype=np.float32)
print("map", big.shape)


def ncc(patch, win):
    p = patch - patch.mean()
    w = win - win.mean()
    den = np.sqrt((p * p).sum() * (w * w).sum())
    if den <= 0:
        return -1.0
    return float((p * w).sum() / den)


# 粗搜索：把两边都缩到 1/4，先找大概位置，再回到原尺度细化
SC = 4
mini_s = np.asarray(Image.fromarray(mini.astype(np.uint8)).resize(
    (SIDE // SC, SIDE // SC)), dtype=np.float32)
mini_s = mini_s - mini_s.mean()
norm = float(np.sqrt((mini_s * mini_s).sum()))

best = None
for zoom in np.arange(1.0, 1.6, 0.02):
    tw = int(round(SIDE / zoom))
    if tw < 24 or tw > min(big.shape):
        continue
    for cz in range(0, big.shape[0] - tw, max(1, tw // 3)):
        for cx in range(0, big.shape[1] - tw, max(1, tw // 3)):
            win = big[cz:cz + tw, cx:cx + tw]
            win_s = np.asarray(Image.fromarray(win.astype(np.uint8)).resize(
                (SIDE // SC, SIDE // SC)), dtype=np.float32)
            win_s = win_s - win_s.mean()
            d = float(np.sqrt((win_s * win_s).sum()))
            if d <= 0 or norm <= 0:
                continue
            score = float((win_s * mini_s).sum() / (norm * d))
            if best is None or score > best[0]:
                best = (score, zoom, cx, cz, tw)
print("coarse", best)
